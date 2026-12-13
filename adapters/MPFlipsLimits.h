#pragma once
#include <stddef.h>

// BPS and UPS materialize the output in memory. Use the same limits on both sides.
static const size_t MPFlipsMaxOutputBytes = 1ULL << 30;
static const size_t MPFlipsMaxPatchBytes = 256ULL << 20;
