#import <AppKit/AppKit.h>

typedef int (*ArttyGesture)(void *, float, float, float, float, float);

// Intercept only canvas gestures before Windy combines precise scrolling
// with wheel notches. Other views and windows retain normal AppKit delivery.
void *arttyMonitorGestures(void *window, void *studio, ArttyGesture apply) {
  __weak NSWindow *target = (__bridge NSWindow *)window;
  id monitor = [NSEvent addLocalMonitorForEventsMatchingMask:
    NSEventMaskMagnify | NSEventMaskScrollWheel handler:^NSEvent *(NSEvent *event) {
      NSWindow *owner = target;
      if (!owner.isKeyWindow || event.window != owner) return event;
      CGFloat dx = 0, dy = 0, magnification = 0;
      if (event.type == NSEventTypeMagnify) {
        magnification = event.magnification;
      } else {
        if (!event.hasPreciseScrollingDeltas) return event;
        dx = event.scrollingDeltaX;
        dy = event.scrollingDeltaY;
      }
      NSView *view = owner.contentView;
      NSPoint point = [view convertPoint:event.locationInWindow fromView:nil];
      if (!view.isFlipped) point.y = NSMaxY(view.bounds) - point.y;
      return apply(studio, point.x, point.y, dx, dy, magnification) ? nil : event;
    }];
  return (__bridge_retained void *)monitor;
}

void arttyStopGestures(void *token) {
  [NSEvent removeMonitor:(__bridge_transfer id)token];
}
