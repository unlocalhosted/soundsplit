#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct SSRoute SSRoute;
SSRoute *SSRouteCreate(const char *bundleID, const char *appBundlePath, uint32_t outputDevice, char *error, uint32_t errorCapacity);
void SSRouteRefreshSources(SSRoute *route);
void SSRouteDestroy(SSRoute *route);
void SSRouteSetGain(SSRoute *route, float gain);
uint64_t SSRouteFrames(SSRoute *route);
float SSRoutePeak(SSRoute *route);
uint64_t SSRouteRenderedFrames(SSRoute *route);
float SSRouteOutputPeak(SSRoute *route);
#ifdef __cplusplus
}
#endif
