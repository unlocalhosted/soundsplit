#import "AudioBridge.h"
#import <Foundation/Foundation.h>
#import <CoreAudio/CoreAudio.h>
#import <CoreAudio/AudioHardwareTapping.h>
#import <CoreAudio/CATapDescription.h>
#include <atomic>
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdio>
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
    double ratio = 1, fraction = 0;
    bool primed = false;
};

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
                    static_cast<float *>(buffer.mData)[frame * buffer.mNumberChannels + c] =
                        (a[sourceChannel] + (b[sourceChannel] - a[sourceChannel]) * route->fraction) * gain;
                }
            }
        }
        route->fraction += step;
        const uint64_t consumed = uint64_t(route->fraction);
        read += consumed;
        route->fraction -= consumed;
    }
    route->read.store(read, std::memory_order_release);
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

SSRoute *SSRouteCreate(const char *bundleID, uint32_t outputDevice, char *error, uint32_t errorCapacity) {
    auto *route = new SSRoute;
    route->output = outputDevice;
    const char *stage = "Create process tap";
    OSStatus status = noErr;
    @autoreleasepool {
        NSMutableArray<NSNumber *> *processes = [NSMutableArray array];
        AudioObjectPropertyAddress listAddress = {kAudioHardwarePropertyProcessObjectList, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
        UInt32 listSize = 0;
        if (AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &listAddress, 0, nullptr, &listSize) == noErr) {
            std::vector<AudioObjectID> ids(listSize / sizeof(AudioObjectID));
            if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &listAddress, 0, nullptr, &listSize, ids.data()) == noErr) {
                for (AudioObjectID id : ids) {
                    AudioObjectPropertyAddress address = {kAudioProcessPropertyBundleID, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
                    CFStringRef value = nullptr;
                    UInt32 size = sizeof(value);
                    if (AudioObjectGetPropertyData(id, &address, 0, nullptr, &size, &value) == noErr && value) {
                        if ([(__bridge NSString *)value isEqualToString:[NSString stringWithUTF8String:bundleID]]) [processes addObject:@(id)];
                        CFRelease(value);
                    }
                }
            }
        }
        CATapDescription *description = [[CATapDescription alloc] initStereoMixdownOfProcesses:processes];
        description.bundleIDs = @[[NSString stringWithUTF8String:bundleID]];
        description.processRestoreEnabled = YES;
        description.name = @"SplitSound application route";
        description.privateTap = YES;
        description.muteBehavior = CATapMutedWhenTapped;
        status = AudioHardwareCreateProcessTap(description, &route->tap);
        if (status == noErr) {
            stage = "Create private capture device";
            NSDictionary *aggregate = @{
                @kAudioAggregateDeviceNameKey: @"SplitSound private capture",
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
            stage = "Validate audio formats";
            AudioStreamBasicDescription input{}, output{};
            status = floatFormat(route->aggregate, kAudioObjectPropertyScopeInput, input);
            if (status == noErr) status = floatFormat(route->output, kAudioObjectPropertyScopeOutput, output);
            if (status == noErr) route->ratio = input.mSampleRate / output.mSampleRate;
        }
        if (status == noErr) {
            stage = "Connect speaker playback";
            status = AudioDeviceCreateIOProcID(route->output, playback, route, &route->outputCallback);
        }
        if (status == noErr) {
            stage = "Start speaker playback";
            status = AudioDeviceStart(route->output, route->outputCallback);
            route->outputStarted = status == noErr;
        }
        if (status == noErr) {
            stage = "Connect app capture";
            status = AudioDeviceCreateIOProcID(route->aggregate, capture, route, &route->captureCallback);
        }
        if (status == noErr) {
            stage = "Start app capture";
            status = AudioDeviceStart(route->aggregate, route->captureCallback);
            route->captureStarted = status == noErr;
        }
    }
    if (status != noErr) {
        snprintf(error, errorCapacity, "%s failed (%d). Check System Settings > Privacy & Security > Screen & System Audio Recording.", stage, int(status));
        SSRouteDestroy(route);
        return nullptr;
    }
    return route;
}

void SSRouteSetGain(SSRoute *route, float gain) { if (route) route->gain.store(std::clamp(gain, 0.0f, 1.0f)); }
uint64_t SSRouteFrames(SSRoute *route) { return route ? route->frames.load() : 0; }
float SSRoutePeak(SSRoute *route) { return route ? route->peak.exchange(0) : 0; }
