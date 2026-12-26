// Injected into the bench (DYLD_INSERT_LIBRARIES): three pixels a point and Reduce Motion off, as his phone has them, without
// touching this Mac's settings; and a count, every 4 s, of the pictures and animations the app makes.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
static CGFloat three(id s, SEL c) { return 3; }
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
static int n; static double ms; static int an; static double ams; static CFTimeInterval lastp;
static id (*o1)(id, SEL, id); static id img(id s, SEL c, id a) { double t = CACurrentMediaTime(); id r = o1(s, c, a); n++; ms += (CACurrentMediaTime() - t) * 1000; return r; }
static void (*o2)(id, SEL, id, id); static void add(id s, SEL c, id a, id k) { double t = CACurrentMediaTime(); o2(s, c, a, k); an++; ams += (CACurrentMediaTime() - t) * 1000; }
static BOOL no(void) { return NO; }
__attribute__((used, section("__DATA,__interpose"))) static struct { const void *r, *o; } ip[] = { { (void *)no, (void *)UIAccessibilityIsReduceMotionEnabled } };
__attribute__((constructor)) static void go5(void) {
 for (Class c in @[UIScreen.class, UITraitCollection.class]) for (NSString *k in @[@"scale", @"displayScale", @"nativeScale"]) { Method m = class_getInstanceMethod(c, NSSelectorFromString(k)); if (m) method_setImplementation(m, (IMP)three); }
 Method m = class_getInstanceMethod(UIGraphicsImageRenderer.class, @selector(imageWithActions:)); o1 = (void *)method_setImplementation(m, (IMP)img); m = class_getInstanceMethod(CALayer.class, @selector(addAnimation:forKey:)); o2 = (void *)method_setImplementation(m, (IMP)add);
 fprintf(stderr, "low power %d\n", NSProcessInfo.processInfo.isLowPowerModeEnabled);
 dispatch_source_t t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(0, 0)); static dispatch_source_t keep; keep = t; dispatch_source_set_timer(t, 0, 4e9, 0); dispatch_source_set_event_handler(t, ^{ fprintf(stderr, "images %d %.1f ms, animations %d %.1f ms\n", n, ms, an, ams); n = 0; ms = 0; an = 0; ams = 0; }); dispatch_resume(t); }
