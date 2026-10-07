#pragma once
#include <stdint.h>
#include <CoreFoundation/CoreFoundation.h>
#ifdef __cplusplus
extern "C" {
#endif

// The setup step that failed. Swift maps (stage, status) to typed errors; the
// bridge itself makes no claims about *why* a step failed.
typedef CF_ENUM(int32_t, SSRouteStage) {
    SSRouteStageNone = 0,
    SSRouteStageCreateTap,
    SSRouteStageCreateCaptureDevice,
    SSRouteStageValidateCaptureFormat,
    SSRouteStageValidateOutputFormat,
    SSRouteStageConnectOutput,
    SSRouteStageStartOutput,
    SSRouteStageConnectCapture,
    SSRouteStageStartCapture,
};

typedef struct SSRouteFailure {
    SSRouteStage stage;
    int32_t status; // OSStatus returned by the failing Core Audio call.
} SSRouteFailure;

typedef struct SSRoute SSRoute;
// Returns nullptr on failure and fills `failure` (which may be null).
SSRoute *SSRouteCreate(const char *bundleID, const char *appBundlePath, uint32_t outputDevice, SSRouteFailure *failure);
void SSRouteRefreshSources(SSRoute *route);
void SSRouteDestroy(SSRoute *route);
void SSRouteSetGain(SSRoute *route, float gain);
uint64_t SSRouteFrames(SSRoute *route);
float SSRoutePeak(SSRoute *route);
uint64_t SSRouteRenderedFrames(SSRoute *route);
float SSRouteOutputPeak(SSRoute *route);
// UI meter: post-volume output since the previous call, then resets. Independent of
// SSRoutePeak/SSRouteOutputPeak (the 2 s metrics). `peak` is the max |sample|; `rms` is the
// loudest per-callback RMS (~5-10 ms blocks). Single reader only (LevelFeed). Either out may be null.
void SSRouteTakeMeter(SSRoute *route, float *peak, float *rms);

// Playback callbacks run so far, audible or not. A running device calls it every few ms, so a
// counter that stops moving means the output stalled (asleep, hogged, reconfigured).
uint64_t SSRouteOutputCallbacks(SSRoute *route);

typedef CF_ENUM(int32_t, SSRouteHealth) {
    SSRouteHealthOK = 0,
    SSRouteHealthOutputGone,     // output device no longer alive
    SSRouteHealthCaptureGone,    // private capture device no longer alive (e.g. coreaudiod restarted)
    SSRouteHealthFormatChanged,  // a sample rate the route was built for changed: rebuild it
};
// Cheap HAL reads (alive + stream format); call off the main thread, never from a callback.
SSRouteHealth SSRouteCheckHealth(SSRoute *route);

// Creates a private, unmuted process tap over zero processes and destroys it at
// once. No aggregate device and no IOProc are created, so no capture stream runs.
// Returns the OSStatus of AudioHardwareCreateProcessTap.
int32_t SSProbeProcessTap(void);

// Onboarding's permission request: starts a private global tap whose capture discards every
// buffer (the System Audio Recording check that raises the macOS prompt). Never routes audio.
// `status` receives the first failing OSStatus (noErr when capture started). May block while
// macOS asks; call off the main thread. Always pair with SSAccessRequestEnd.
typedef struct SSAccessRequest SSAccessRequest;
SSAccessRequest *SSAccessRequestBegin(int32_t *status);
void SSAccessRequestEnd(SSAccessRequest *request);

// Runs `block`, catching any Objective-C exception (AVFoundation raises them, e.g. play() on an
// engine that stopped a moment ago, which Swift cannot catch and would abort the app). Returns
// the exception's name and reason, or NULL when the block finished normally.
CFStringRef SSCatchObjCException(CF_NOESCAPE void (^block)(void)) CF_RETURNS_RETAINED;

#ifdef __cplusplus
}
#endif
