#include "SlowprintCUPSBridge.h"

#include <cups/cups.h>

#define SP_STRINGIFY_INNER(value) #value
#define SP_STRINGIFY(value) SP_STRINGIFY_INNER(value)

const char *sp_cups_runtime_version(void) {
    return SP_STRINGIFY(CUPS_VERSION_MAJOR) "." SP_STRINGIFY(CUPS_VERSION_MINOR)
        "." SP_STRINGIFY(CUPS_VERSION_PATCH);
}
