#include "carchive.h"
#include <zlib.h>

uint32_t carchive_crc32(const void *bytes, size_t length) {
    return (uint32_t)crc32_z(0, bytes, length);
}
