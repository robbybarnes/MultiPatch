#pragma once
#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif
// Called by synchronous codecs on the worker thread. False requests a clean exit.
bool MPReportProgress(uint64_t done, uint64_t total);
#ifdef __cplusplus
}
#endif
