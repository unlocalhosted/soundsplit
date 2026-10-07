#import "AudioBridge.h"
#import <Foundation/Foundation.h>
#import <CoreAudio/CoreAudio.h>
#import <CoreAudio/AudioHardwareTapping.h>
#import <CoreAudio/CATapDescription.h>
#include <libproc.h>
#include <dlfcn.h>
#include <atomic>
#include <algorithm>
#include <array>
#include <cmath>
#include <cstring>
#include <vector>

// Each route owns two independent HAL clients. A bounded single-producer,
// single-consumer ring crosses device clocks; callbacks never allocate or lock.
struct SSRoute {
    static constexpr uint64_t capacity = 16384;
    AudioObjectID tap = 0, aggregate = 0, output = 0;
    AudioDeviceIOProcID captureCallback = nullptr, outputCallback = nullptr;
    bool captureStarted = false, outputStarted = false;
    std::array<std::array<float, 2>, capacity> samples{};
    std::atomic<uint64_t> written{0}, read{0}, frames{0};
    std::atomic<float> gain{1}, peak{0};
    std::atomic<uint64_t> renderedFrames{0};
    std::atomic<float> outputPeak{0};
    // UI meter window, separate from the 2 s metrics above so reading it never disturbs
    // "heard" detection or status.json. Written by the playback callback, taken (reset) by
    // exactly one reader, the LevelFeed sampler: max sample peak, and max per-callback RMS.
    std::atomic<float> meterPeak{0}, meterRMS{0};
    // Liveness: every playback callback counts, audible or not, so a stalled device (asleep,
    // hogged, reconfigured under us) shows as a counter that stops moving.
    std::atomic<uint64_t> outputCallbacks{0};
    // Rates the resampling ratio was built from; a change means the route must be rebuilt.
    double inputRate = 0, outputRate = 0;
    double ratio = 1, fraction = 0;
    bool primed = false;
    NSString *__strong bundleID = nil;
    NSString *__strong appBundlePath = nil;
    CATapDescription *__strong description = nil;
    NSArray<NSNumber *> *__strong processIDs = nil;
    NSMutableSet<NSString *> *__strong bundleIDs = nil;
    std::vector<AudioObjectID> lastAudioProcessIDs;
};

static_assert(std::atomic<float>::is_always_lock_free && std::atomic<uint64_t>::is_always_lock_free,
              "audio callbacks rely on lock-free atomics");

// libsystem SPI, looked up at runtime: without it only the responsible-process rule is lost.
static pid_t responsiblePID(pid_t pid) {
    using Lookup = pid_t (*)(pid_t);
    static Lookup lookup = reinterpret_cast<Lookup>(dlsym(RTLD_DEFAULT, "responsibility_get_pid_responsible_for_pid"));
    return lookup ? lookup(pid) : 0;
}

static bool executableHasPrefix(pid_t pid, NSString *prefix) {
    char path[PROC_PIDPATHINFO_MAXSIZE]{};
    if (pid <= 0 || proc_pidpath(pid, path, sizeof(path)) <= 0) return false;
    return [[[NSString stringWithUTF8String:path] stringByResolvingSymlinksInPath] hasPrefix:prefix];
}

// Audio helpers belong to the application whose bundle contains their executable,
// or that macOS holds responsible for them (Safari's WebKit GPU process lives in /System).
// PID/path lookup stays off audio callbacks. Refresh handles lazily launched browser
// audio services and helper restarts without separate user-visible routes.
void SSRouteRefreshSources(SSRoute *route) {
    if (!route) return;
    @autoreleasepool {
        NSMutableArray<NSNumber *> *processes = [NSMutableArray array];
        AudioObjectPropertyAddress listAddress = {kAudioHardwarePropertyProcessObjectList, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
        UInt32 listSize = 0;
        if (AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &listAddress, 0, nullptr, &listSize) != noErr) return;
        std::vector<AudioObjectID> ids(listSize / sizeof(AudioObjectID));
        if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &listAddress, 0, nullptr, &listSize, ids.data()) != noErr) return;
        if (ids == route->lastAudioProcessIDs && route->processIDs) return;
        NSString *prefix = route->appBundlePath.length ? [route->appBundlePath stringByAppendingString:@"/Contents/"] : nil;
        for (AudioObjectID id : ids) {
            AudioObjectPropertyAddress address = {kAudioProcessPropertyBundleID, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
            CFStringRef value = nullptr;
            UInt32 size = sizeof(value);
            if (AudioObjectGetPropertyData(id, &address, 0, nullptr, &size, &value) != noErr || !value) continue;
            NSString *name = (__bridge NSString *)value;
            bool belongs = [name isEqualToString:route->bundleID];
            if (!belongs && prefix) {
                pid_t pid = 0;
                size = sizeof(pid);
                address.mSelector = kAudioProcessPropertyPID;
                if (AudioObjectGetPropertyData(id, &address, 0, nullptr, &size, &pid) == noErr) {
                    belongs = executableHasPrefix(pid, prefix);
                    if (!belongs) {
                        pid_t owner = responsiblePID(pid);
                        belongs = owner > 0 && owner != pid && executableHasPrefix(owner, prefix);
                    }
                }
            }
            if (belongs) { [processes addObject:@(id)]; [route->bundleIDs addObject:name]; }
            CFRelease(value);
        }
        [processes sortUsingSelector:@selector(compare:)];
        if (route->processIDs && [route->processIDs isEqualToArray:processes]) {
            route->lastAudioProcessIDs = std::move(ids);
            return;
        }
        route->description.processes = processes;
        route->description.bundleIDs = [route->bundleIDs.allObjects sortedArrayUsingSelector:@selector(compare:)];
        if (route->tap) {
            AudioObjectPropertyAddress address = {kAudioTapPropertyDescription, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
            CATapDescription *description = route->description;
            if (AudioObjectSetPropertyData(route->tap, &address, 0, nullptr, sizeof(description), &description) != noErr) return;
        }
        route->processIDs = [processes copy];
        route->lastAudioProcessIDs = std::move(ids);
    }
}

static float channelSample(const AudioBufferList *list, UInt32 frame, UInt32 channel) {
    UInt32 offset = 0;
    for (UInt32 b = 0; b < list->mNumberBuffers; ++b) {
        const auto &buffer = list->mBuffers[b];
        if (channel < offset + buffer.mNumberChannels) {
            UInt32 index = frame * buffer.mNumberChannels + channel - offset;
            if (buffer.mData && (index + 1) * sizeof(float) <= buffer.mDataByteSize)
                return static_cast<const float *>(buffer.mData)[index];
            return 0;
        }
        offset += buffer.mNumberChannels;
    }
    return 0;
}

// Lock-free max: a relaxed CAS loop on a plain float atomic (no allocation, no syscalls).
static inline void raiseTo(std::atomic<float> &slot, float value) {
    float previous = slot.load(std::memory_order_relaxed);
    while (value > previous && !slot.compare_exchange_weak(previous, value, std::memory_order_relaxed)) {}
}

static OSStatus capture(AudioObjectID, const AudioTimeStamp *, const AudioBufferList *input,
                        const AudioTimeStamp *, AudioBufferList *, const AudioTimeStamp *, void *context) {
    auto *route = static_cast<SSRoute *>(context);
    if (!input || !input->mNumberBuffers) return noErr;
    const auto &first = input->mBuffers[0];
    if (!first.mData || !first.mNumberChannels) return noErr;
    const UInt32 count = first.mDataByteSize / (UInt32(sizeof(float)) * first.mNumberChannels);
    const uint64_t read = route->read.load(std::memory_order_acquire);
    uint64_t write = route->written.load(std::memory_order_relaxed);
    float peak = 0;
    for (UInt32 frame = 0; frame < count && write - read < SSRoute::capacity; ++frame, ++write) {
        float left = channelSample(input, frame, 0), right = channelSample(input, frame, 1);
        route->samples[write % SSRoute::capacity] = {left, right};
        peak = std::max(peak, std::max(std::abs(left), std::abs(right)));
    }
    route->written.store(write, std::memory_order_release);
    route->frames.fetch_add(count, std::memory_order_relaxed);
    float previous = route->peak.load(std::memory_order_relaxed);
    while (peak > previous && !route->peak.compare_exchange_weak(previous, peak, std::memory_order_relaxed)) {}
    return noErr;
}

static OSStatus playback(AudioObjectID, const AudioTimeStamp *, const AudioBufferList *,
                         const AudioTimeStamp *, AudioBufferList *output, const AudioTimeStamp *, void *context) {
    auto *route = static_cast<SSRoute *>(context);
    route->outputCallbacks.fetch_add(1, std::memory_order_relaxed);
    if (!output || !output->mNumberBuffers) return noErr;
    UInt32 count = UINT32_MAX;
    for (UInt32 b = 0; b < output->mNumberBuffers; ++b) {
        auto &buffer = output->mBuffers[b];
        if (buffer.mData) memset(buffer.mData, 0, buffer.mDataByteSize);
        if (buffer.mNumberChannels) count = std::min(count, buffer.mDataByteSize / (UInt32(sizeof(float)) * buffer.mNumberChannels));
    }
    if (count == UINT32_MAX) return noErr;
    uint64_t read = route->read.load(std::memory_order_relaxed);
    const uint64_t write = route->written.load(std::memory_order_acquire);
    // Bound accumulated latency after a device stall; never touch unread producer slots.
    const uint64_t target = std::max(uint64_t(128), uint64_t(count * route->ratio * 2));
    if (write - read > target * 4) { read = write - target; route->fraction = 0; }
    if (!route->primed) {
        if (write - read < std::max(uint64_t(64), uint64_t(count * route->ratio))) return noErr;
        route->primed = true;
    }
    const double drift = write - read > target * 2 ? 1.001 : (write - read < target / 2 ? 0.999 : 1.0);
    const double step = route->ratio * drift;
    const float gain = route->gain.load(std::memory_order_relaxed);
    float outputPeak = 0, sumSquares = 0;
    UInt32 rendered = 0, squared = 0;
    for (UInt32 frame = 0; frame < count; ++frame) {
        if (write - read < std::max(uint64_t(2), uint64_t(std::ceil(step)) + 1)) {
            route->primed = false;
            break;
        }
        const auto &a = route->samples[read % SSRoute::capacity];
        const auto &b = route->samples[(read + 1) % SSRoute::capacity];
        UInt32 destinationChannel = 0;
        for (UInt32 index = 0; index < output->mNumberBuffers; ++index) {
            auto &buffer = output->mBuffers[index];
            for (UInt32 c = 0; c < buffer.mNumberChannels; ++c, ++destinationChannel) {
                if (buffer.mData) {
                    UInt32 sourceChannel = destinationChannel % 2;
                    float sample = (a[sourceChannel] + (b[sourceChannel] - a[sourceChannel]) * route->fraction) * gain;
                    static_cast<float *>(buffer.mData)[frame * buffer.mNumberChannels + c] = sample;
                    outputPeak = std::max(outputPeak, std::abs(sample));
                    sumSquares += sample * sample;
                    ++squared;
                }
            }
        }
        route->fraction += step;
        const uint64_t consumed = uint64_t(route->fraction);
        read += consumed;
        route->fraction -= consumed;
        ++rendered;
    }
    route->read.store(read, std::memory_order_release);
    route->renderedFrames.fetch_add(rendered, std::memory_order_relaxed);
    float previous = route->outputPeak.load(std::memory_order_relaxed);
    while (outputPeak > previous && !route->outputPeak.compare_exchange_weak(previous, outputPeak, std::memory_order_relaxed)) {}
    raiseTo(route->meterPeak, outputPeak);
    if (squared) raiseTo(route->meterRMS, std::sqrt(sumSquares / float(squared)));
    return noErr;
}

void SSRouteDestroy(SSRoute *route) {
    if (!route) return;
    if (route->captureStarted) AudioDeviceStop(route->aggregate, route->captureCallback);
    if (route->outputStarted) AudioDeviceStop(route->output, route->outputCallback);
    if (route->captureCallback) AudioDeviceDestroyIOProcID(route->aggregate, route->captureCallback);
    if (route->outputCallback) AudioDeviceDestroyIOProcID(route->output, route->outputCallback);
    if (route->aggregate) AudioHardwareDestroyAggregateDevice(route->aggregate);
    if (route->tap) AudioHardwareDestroyProcessTap(route->tap);
    delete route;
}

static OSStatus floatFormat(AudioObjectID device, AudioObjectPropertyScope scope, AudioStreamBasicDescription &format) {
    AudioObjectPropertyAddress address = {kAudioDevicePropertyStreamFormat, scope, kAudioObjectPropertyElementMain};
    UInt32 size = sizeof(format);
    OSStatus status = AudioObjectGetPropertyData(device, &address, 0, nullptr, &size, &format);
    if (status == noErr && (format.mFormatID != kAudioFormatLinearPCM || !(format.mFormatFlags & kAudioFormatFlagIsFloat)
        || format.mBitsPerChannel != 32 || format.mSampleRate <= 0)) return kAudioDeviceUnsupportedFormatError;
    return status;
}

SSRoute *SSRouteCreate(const char *bundleID, const char *appBundlePath, uint32_t outputDevice, SSRouteFailure *failure) {
    auto *route = new SSRoute;
    route->output = outputDevice;
    SSRouteStage stage = SSRouteStageCreateTap;
    OSStatus status = noErr;
    @autoreleasepool {
        route->bundleID = [NSString stringWithUTF8String:bundleID];
        route->appBundlePath = [[NSString stringWithUTF8String:appBundlePath] stringByResolvingSymlinksInPath];
        route->bundleIDs = [NSMutableSet setWithObject:route->bundleID];
        CATapDescription *description = [[CATapDescription alloc] initStereoMixdownOfProcesses:@[]];
        description.bundleIDs = @[route->bundleID];
        route->description = description;
        SSRouteRefreshSources(route);
        description.processRestoreEnabled = YES;
        description.name = @"SoundSplit application route";
        description.privateTap = YES;
        description.muteBehavior = CATapMutedWhenTapped;
        status = AudioHardwareCreateProcessTap(description, &route->tap);
        if (status == noErr) {
            stage = SSRouteStageCreateCaptureDevice;
            NSDictionary *aggregate = @{
                @kAudioAggregateDeviceNameKey: @"SoundSplit private capture",
                @kAudioAggregateDeviceUIDKey: NSUUID.UUID.UUIDString,
                @kAudioAggregateDeviceIsPrivateKey: @YES,
                @kAudioAggregateDeviceTapAutoStartKey: @YES,
                @kAudioAggregateDeviceTapListKey: @[@{
                    @kAudioSubTapUIDKey: description.UUID.UUIDString,
                    @kAudioSubTapDriftCompensationKey: @YES
                }]
            };
            status = AudioHardwareCreateAggregateDevice((__bridge CFDictionaryRef)aggregate, &route->aggregate);
        }
        if (status == noErr) {
            stage = SSRouteStageValidateCaptureFormat;
            AudioStreamBasicDescription input{}, output{};
            status = floatFormat(route->aggregate, kAudioObjectPropertyScopeInput, input);
            if (status == noErr) {
                stage = SSRouteStageValidateOutputFormat;
                status = floatFormat(route->output, kAudioObjectPropertyScopeOutput, output);
            }
            if (status == noErr) {
                route->inputRate = input.mSampleRate;
                route->outputRate = output.mSampleRate;
                route->ratio = input.mSampleRate / output.mSampleRate; // both > 0 (floatFormat)
            }
        }
        if (status == noErr) {
            stage = SSRouteStageConnectOutput;
            status = AudioDeviceCreateIOProcID(route->output, playback, route, &route->outputCallback);
        }
        if (status == noErr) {
            stage = SSRouteStageStartOutput;
            status = AudioDeviceStart(route->output, route->outputCallback);
            route->outputStarted = status == noErr;
        }
        if (status == noErr) {
            stage = SSRouteStageConnectCapture;
            status = AudioDeviceCreateIOProcID(route->aggregate, capture, route, &route->captureCallback);
        }
        if (status == noErr) {
            stage = SSRouteStageStartCapture;
            status = AudioDeviceStart(route->aggregate, route->captureCallback);
            route->captureStarted = status == noErr;
        }
    }
    if (status != noErr) {
        if (failure) *failure = {stage, int32_t(status)};
        SSRouteDestroy(route);
        return nullptr;
    }
    return route;
}

// std::clamp passes NaN through; a NaN gain would turn every rendered sample into NaN.
void SSRouteSetGain(SSRoute *route, float gain) { if (route) route->gain.store(std::isfinite(gain) ? std::clamp(gain, 0.0f, 1.0f) : 1.0f); }
uint64_t SSRouteFrames(SSRoute *route) { return route ? route->frames.load() : 0; }
float SSRoutePeak(SSRoute *route) { return route ? route->peak.exchange(0) : 0; }
uint64_t SSRouteRenderedFrames(SSRoute *route) { return route ? route->renderedFrames.load() : 0; }
float SSRouteOutputPeak(SSRoute *route) { return route ? route->outputPeak.exchange(0) : 0; }
uint64_t SSRouteOutputCallbacks(SSRoute *route) { return route ? route->outputCallbacks.load(std::memory_order_relaxed) : 0; }

static bool deviceAlive(AudioObjectID device) {
    AudioObjectPropertyAddress address = {kAudioDevicePropertyDeviceIsAlive, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
    UInt32 alive = 0, size = sizeof(alive);
    return AudioObjectGetPropertyData(device, &address, 0, nullptr, &size, &alive) == noErr && alive;
}

static bool sameRate(AudioObjectID device, AudioObjectPropertyScope scope, double expected) {
    AudioStreamBasicDescription format{};
    // A failed read (device mid-change) is not proof of a change; the next check decides.
    if (floatFormat(device, scope, format) != noErr) return true;
    return std::abs(format.mSampleRate - expected) < 0.5;
}

SSRouteHealth SSRouteCheckHealth(SSRoute *route) {
    if (!route) return SSRouteHealthOK;
    if (!deviceAlive(route->output)) return SSRouteHealthOutputGone;
    if (!deviceAlive(route->aggregate)) return SSRouteHealthCaptureGone;
    if (!sameRate(route->output, kAudioObjectPropertyScopeOutput, route->outputRate)
        || !sameRate(route->aggregate, kAudioObjectPropertyScopeInput, route->inputRate)) return SSRouteHealthFormatChanged;
    return SSRouteHealthOK;
}

void SSRouteTakeMeter(SSRoute *route, float *peak, float *rms) {
    const float p = route ? route->meterPeak.exchange(0, std::memory_order_relaxed) : 0;
    const float r = route ? route->meterRMS.exchange(0, std::memory_order_relaxed) : 0;
    if (peak) *peak = p;
    if (rms) *rms = r;
}


CFStringRef SSCatchObjCException(CF_NOESCAPE void (^block)(void)) {
    @try {
        block();
        return nullptr;
    } @catch (NSException *exception) {
        NSString *text = [NSString stringWithFormat:@"%@: %@", exception.name, exception.reason ?: @""];
        return (CFStringRef)CFBridgingRetain(text);
    }
}

// Onboarding's one permission request (no route, no app): a private, unmuted global tap that
// excludes nothing, inside a private aggregate device whose capture IOProc discards every buffer.
// Starting that IOProc is the System Audio Recording access check that makes macOS ask.
struct SSAccessRequest {
    AudioObjectID tap = kAudioObjectUnknown;
    AudioObjectID aggregate = kAudioObjectUnknown;
    AudioDeviceIOProcID proc = nullptr;
    bool started = false;
};

static OSStatus discardCapture(AudioObjectID, const AudioTimeStamp *, const AudioBufferList *, const AudioTimeStamp *,
                               AudioBufferList *, const AudioTimeStamp *, void *) { return noErr; }

SSAccessRequest *SSAccessRequestBegin(int32_t *status) {
    auto *request = new SSAccessRequest;
    OSStatus result = noErr;
    @autoreleasepool {
        CATapDescription *description = [[CATapDescription alloc] initStereoGlobalTapButExcludeProcesses:@[]];
        description.name = @"SoundSplit permission request";
        description.privateTap = YES;
        description.muteBehavior = CATapUnmuted;
        result = AudioHardwareCreateProcessTap(description, &request->tap);
        if (result == noErr) {
            NSDictionary *aggregate = @{
                @kAudioAggregateDeviceNameKey: @"SoundSplit permission request",
                @kAudioAggregateDeviceUIDKey: NSUUID.UUID.UUIDString,
                @kAudioAggregateDeviceIsPrivateKey: @YES,
                @kAudioAggregateDeviceTapAutoStartKey: @YES,
                @kAudioAggregateDeviceTapListKey: @[@{ @kAudioSubTapUIDKey: description.UUID.UUIDString }]
            };
            result = AudioHardwareCreateAggregateDevice((__bridge CFDictionaryRef)aggregate, &request->aggregate);
        }
        if (result == noErr) result = AudioDeviceCreateIOProcID(request->aggregate, discardCapture, nullptr, &request->proc);
        if (result == noErr) {
            result = AudioDeviceStart(request->aggregate, request->proc);
            request->started = result == noErr;
        }
    }
    if (status) *status = int32_t(result);
    return request;
}

void SSAccessRequestEnd(SSAccessRequest *request) {
    if (!request) return;
    if (request->started) AudioDeviceStop(request->aggregate, request->proc);
    if (request->proc) AudioDeviceDestroyIOProcID(request->aggregate, request->proc);
    if (request->aggregate != kAudioObjectUnknown) AudioHardwareDestroyAggregateDevice(request->aggregate);
    if (request->tap != kAudioObjectUnknown) AudioHardwareDestroyProcessTap(request->tap);
    delete request;
}

int32_t SSProbeProcessTap(void) {
    @autoreleasepool {
        CATapDescription *description = [[CATapDescription alloc] initStereoMixdownOfProcesses:@[]];
        description.name = @"SoundSplit permission probe";
        description.privateTap = YES;
        description.muteBehavior = CATapUnmuted;
        AudioObjectID tap = kAudioObjectUnknown;
        OSStatus status = AudioHardwareCreateProcessTap(description, &tap);
        if (status == noErr && tap != kAudioObjectUnknown) AudioHardwareDestroyProcessTap(tap);
        return int32_t(status);
    }
}
