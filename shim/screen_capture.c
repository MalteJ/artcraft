/* CGPreflightScreenCaptureAccess and CGRequestScreenCaptureAccess exist only from macOS 11.
 * Forward to the system where they exist. On 10.15 report "allowed"; macOS then shows its own
 * Screen Recording prompt when the capture happens. */
#include <dlfcn.h>
#include <stdbool.h>

typedef bool (*access_fn)(void);

static bool forward(const char *name) {
  access_fn fn = (access_fn)dlsym(RTLD_NEXT, name);
  return fn ? fn() : true;
}

bool CGPreflightScreenCaptureAccess(void) { return forward("CGPreflightScreenCaptureAccess"); }
bool CGRequestScreenCaptureAccess(void) { return forward("CGRequestScreenCaptureAccess"); }
