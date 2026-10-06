#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct SSRoute SSRoute;
SSRoute *SSRouteCreate(const char *bundleID, uint32_t outputDevice, char *error, uint32_t errorCapacity);
void SSRouteDestroy(SSRoute *route);
void SSRouteSetGain(SSRoute *route, float gain);
uint64_t SSRouteFrames(SSRoute *route);
float SSRoutePeak(SSRoute *route);
#ifdef __cplusplus
}
#endif
