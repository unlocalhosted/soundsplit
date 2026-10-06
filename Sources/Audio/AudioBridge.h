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

// Creates a private, unmuted process tap over zero processes and destroys it at
// once. No aggregate device and no IOProc are created, so no capture stream runs.
// Returns the OSStatus of AudioHardwareCreateProcessTap.
int32_t SSProbeProcessTap(void);

#ifdef __cplusplus
}
#endif
