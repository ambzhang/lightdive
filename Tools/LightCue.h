#include "../Vendor/Sherpa/c-api.h"
int lc_plan(const char *file,const char *input,char *out,int capacity);
void lc_cancel_plan(void);

// macOS 14 exports this CoreGraphics SPI, but it is not a documented API.
// It sets the window-relative point on a PID event. AXPress never needs it.
#include <CoreGraphics/CoreGraphics.h>
extern void CGEventSetWindowLocation(CGEventRef event, CGPoint location) __attribute__((weak_import));
static inline bool lc_set_window_point(CGEventRef event, CGPoint location) {
    if (CGEventSetWindowLocation == NULL) return false;
    CGEventSetWindowLocation(event, location);
    return true;
}
