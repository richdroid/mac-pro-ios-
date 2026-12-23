#import <QuartzCore/QuartzCore.h>
#import <Metal/Metal.h>
#import <AppKit/AppKit.h>
#include <sys/resource.h>
// Off screen, no window: Core Animation's own renderer (CARenderer) asked what each way of sliding a chart makes it redraw.
static BOOL raster; static id<MTLDevice> dev; static id<MTLCommandQueue> q;
typedef enum { None, Linear, Linear30, Pixels } How; static const char *names[] = {"still", "linear (now)", "linear, 30 a second asked", "whole pixels"};
static CGColorRef G(CGFloat g, CGFloat a) { return CGColorCreateGenericGray(g, a); }
static CALayer *chart(CGRect r, int n, CALayer **strip) {
  CALayer *box = [CALayer layer]; box.frame = r; box.masksToBounds = YES; CALayer *s = [CALayer layer]; s.frame = box.bounds;
  CGMutablePathRef p = CGPathCreateMutable(); CGFloat step = r.size.width / (n - 1);
  for (int i = 0; i <= n; i++) { CGFloat x = (i - 1) * step, y = 4 + 30 * fabs(sin(i * 1.7)); if (!i) CGPathMoveToPoint(p, 0, x, y); else CGPathAddLineToPoint(p, 0, x, y); }
  CAShapeLayer *l = [CAShapeLayer layer]; l.path = p; l.strokeColor = NSColor.systemBlueColor.CGColor; l.fillColor = nil; l.lineWidth = 2; l.frame = s.bounds;
  CGMutablePathRef a = CGPathCreateMutableCopy(p); CGPathAddLineToPoint(a, 0, r.size.width, 42); CGPathAddLineToPoint(a, 0, -step, 42); CGPathCloseSubpath(a);
  CAShapeLayer *f = [CAShapeLayer layer]; f.path = a; f.fillColor = [NSColor.systemBlueColor colorWithAlphaComponent:0.18].CGColor; f.frame = s.bounds;
  [s addSublayer:f]; [s addSublayer:l]; [box addSublayer:s]; if (raster) { box.shouldRasterize = YES; box.rasterizationScale = 3; } *strip = s; return box;
}
static void slide(CALayer *s, How h, CGFloat dist, CGFloat scale) {
  if (h == None) return;
  if (h == Pixels) { int n = MAX(1, (int)ceil(dist * scale)); CAKeyframeAnimation *a = [CAKeyframeAnimation animationWithKeyPath:@"transform.translation.x"]; a.calculationMode = kCAAnimationDiscrete;
    NSMutableArray *v = [NSMutableArray array], *t = [NSMutableArray array]; for (int i = 0; i < n; i++) [v addObject:@(MIN(dist, (n - i) / scale))]; for (int i = 0; i <= n; i++) [t addObject:@((double)i / n)];
    a.values = v; a.keyTimes = t; a.duration = 1; [s addAnimation:a forKey:@"slide"]; return; }
  CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"transform.translation.x"]; a.fromValue = @(dist); a.toValue = @0; a.duration = 1;
  if (h == Linear30) a.preferredFrameRateRange = CAFrameRateRangeMake(10, 30, 30);
  [s addAnimation:a forKey:@"slide"];
}
static CALayer *block(CGFloat w, CGFloat y, CGFloat h) { CALayer *l = [CALayer layer]; l.frame = CGRectMake(0, y, w, h); l.backgroundColor = G(0, 1); return l; }
static CALayer *grad(CGFloat w, CGFloat y, CGFloat h, BOOL up) { CAGradientLayer *g = [CAGradientLayer layer]; g.frame = CGRectMake(0, y, w, h); id a = (__bridge id)G(0, 0), b = (__bridge id)G(0, 1); g.colors = up ? @[a, b] : @[b, a]; return g; }
static int dials; static BOOL dras;
static CALayer *dial(CGFloat x, CGFloat y, CGFloat d) { CALayer *box = [CALayer layer]; box.frame = CGRectMake(x, y, d, d); for (int k = 0; k < 3; k++) { CGMutablePathRef p = CGPathCreateMutable(); for (int i = k * 11; i < MIN(32, k * 11 + 11); i++) { double a = (135 + i / 31.0 * 270) * M_PI / 180, R = d / 2 - 1; CGPathMoveToPoint(p, 0, d/2 + cos(a) * (R - 7), d/2 + sin(a) * (R - 7)); CGPathAddLineToPoint(p, 0, d/2 + cos(a) * R, d/2 + sin(a) * R); }
  CAShapeLayer *l = [CAShapeLayer layer]; l.frame = box.bounds; l.path = CGPathCreateCopyByStrokingPath(p, 0, 2.2, kCGLineCapRound, kCGLineJoinMiter, 10); l.fillColor = G(0.93 - k * 0.2, 1); [box addSublayer:l]; } if (dras) { box.shouldRasterize = YES; box.rasterizationScale = 3; } return box; }
static CALayer *page(CGFloat w, CGFloat h, int fades, How how, int n, CGFloat scale, BOOL bar) {
  CALayer *root = [CALayer layer]; root.frame = CGRectMake(0, 0, w, h); root.backgroundColor = G(0, 1);
  CALayer *list = [CALayer layer]; list.frame = root.bounds; list.backgroundColor = G(0, 1);
  for (int i = 0; i < 14; i++) { CALayer *c = [CALayer layer]; c.frame = CGRectMake(20, 90 + i * 58, w - 40, 50); c.backgroundColor = G(0.11, 1); c.cornerRadius = 20; [list addSublayer:c]; }
  CGFloat tw = (w - 52) / 2;
  for (int i = 0; i < 4; i++) { CALayer *s; CALayer *b = chart(CGRectMake(34 + (i % 2) * (floor(tw) + 12), floor(h * 0.6) + (i / 2) * 120, floor(tw) - 28, 42), n, &s); [list addSublayer:b]; slide(s, how, (tw - 28) / (n - 1), scale); }
  for (int i = 0; i < dials; i++) [list addSublayer:dial(30 + (i % 4) * 150, 120 + (i / 4) * 160, 138)];
  if (fades == 0) {
    CALayer *m1 = [CALayer layer]; m1.frame = root.bounds; if (bar) { [m1 addSublayer:block(w, 0, h - 101)]; [m1 addSublayer:grad(w, h - 101, 18, NO)]; } else [m1 addSublayer:block(w, 0, h)];
    CALayer *g1 = [CALayer layer]; g1.frame = root.bounds; [g1 addSublayer:list]; g1.mask = m1;
    CALayer *m2 = [CALayer layer]; m2.frame = root.bounds; if (bar) { [m2 addSublayer:grad(w, 70, 14, YES)]; [m2 addSublayer:block(w, 84, h - 84)]; } else [m2 addSublayer:block(w, 0, h)];
    CALayer *g2 = [CALayer layer]; g2.frame = root.bounds; [g2 addSublayer:g1]; g2.mask = m2; [root addSublayer:g2];
  } else { [root addSublayer:list]; if (bar) { [root addSublayer:grad(w, h - 101, 18, YES)]; [root addSublayer:block(w, h - 83, 83)]; [root addSublayer:block(w, 0, 70)]; [root addSublayer:grad(w, 70, 14, NO)]; } }
  return root;
}
static int cmp(const void *a, const void *b) { double x = *(double *)a, y = *(double *)b; return x < y ? -1 : x > y; }
static NSData *last;
static void run(NSString *label, CGFloat w, CGFloat h, CGFloat scale, int fades, How how, int n, BOOL bar) { @autoreleasepool {
  MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:w * scale height:h * scale mipmapped:NO]; d.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead; d.storageMode = MTLStorageModeManaged;
  id<MTLTexture> t = [dev newTextureWithDescriptor:d];
  CALayer *host = [CALayer layer]; host.frame = CGRectMake(0, 0, w * scale, h * scale); CALayer *p = page(w, h, fades, how, n, scale, bar); p.anchorPoint = CGPointZero; p.position = CGPointZero; p.transform = CATransform3DMakeScale(scale, scale, 1); [host addSublayer:p];
  CARenderer *r = [CARenderer rendererWithMTLTexture:t options:@{ kCARendererMetalCommandQueue: q }]; r.layer = host; r.bounds = host.bounds; [CATransaction flush];
  double t0 = CACurrentMediaTime(), area = 0, cpu = 0; int drawn = 0;
  [r beginFrameAtTime:t0 timeStamp:NULL]; [r addUpdateRect:r.bounds]; [r render]; [r endFrame];
  double nx[120]; int nn = 0;
  for (int i = 1; i <= 118; i++) { double now = t0 + i / 120.0; [r beginFrameAtTime:now timeStamp:NULL]; CGRect u = [r updateBounds]; CFTimeInterval k = [r nextFrameTime]; if (isfinite(k)) nx[nn++] = (k - now) * 1000;
    if (!CGRectIsEmpty(u) && !CGRectIsNull(u)) { drawn++; area += u.size.width * u.size.height; double c = CACurrentMediaTime(); [r render]; cpu += CACurrentMediaTime() - c; } [r endFrame]; }
  double g[15]; for (int i = 0; i < 15; i++) { [r beginFrameAtTime:t0 + 2 + i / 120.0 timeStamp:NULL]; [r addUpdateRect:r.bounds]; double c = CACurrentMediaTime(); [r render]; [r endFrame]; id<MTLCommandBuffer> b = [q commandBuffer]; if (i == 14) { id<MTLBlitCommandEncoder> e = [b blitCommandEncoder]; [e synchronizeResource:t]; [e endEncoding]; } [b commit]; [b waitUntilCompleted]; g[i] = (CACurrentMediaTime() - c) * 1000; }
  qsort(g, 15, sizeof(double), cmp); qsort(nx, nn, sizeof(double), cmp);
  NSMutableData *px = [NSMutableData dataWithLength:t.width * t.height * 4]; [t getBytes:px.mutableBytes bytesPerRow:t.width * 4 fromRegion:MTLRegionMake2D(0, 0, t.width, t.height) mipmapLevel:0];
  int worst = -1; long diff = 0; if (fades == 1 && last.length == px.length) { worst = 0; const uint8_t *a = last.bytes, *b = px.bytes; for (NSUInteger i = 0; i < px.length; i++) { int e = abs(a[i] - b[i]); if (e) diff++; if (e > worst) worst = e; } }
  if (fades == 0) last = px;
  printf("%-8s %-8s %-26s %3d samples: drew %3d of 118 frames, %3.0f%% of the page each, next frame asked in %5.1f ms, %.2f ms cpu a frame; whole page %.2f ms%s\n", label.UTF8String, fades ? "overlay" : "mask", names[how], n, drawn, drawn ? 100 * area / drawn / (r.bounds.size.width * r.bounds.size.height) : 0, nn ? nx[nn / 2] : -1, drawn ? cpu * 1000 / drawn : 0, g[7], worst < 0 ? "" : [NSString stringWithFormat:@"; against the mask: %ld values differ, most by %d of 255", diff, worst].UTF8String);
} }

static NSData *scrollLast;
static void scroll(NSString *label, CGFloat w, CGFloat h, int fades, int n, BOOL bar, BOOL ras) { @autoreleasepool { raster = ras; CGFloat scale = 3;
  MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:w * scale height:h * scale mipmapped:NO]; d.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead; d.storageMode = MTLStorageModeManaged; id<MTLTexture> t = [dev newTextureWithDescriptor:d];
  CALayer *host = [CALayer layer]; host.frame = CGRectMake(0, 0, w * scale, h * scale); CALayer *p = page(w, h, fades, None, n, scale, bar); p.anchorPoint = CGPointZero; p.position = CGPointZero; p.transform = CATransform3DMakeScale(scale, scale, 1); [host addSublayer:p];
  CALayer *list = fades ? p.sublayers[0] : p.sublayers[0].sublayers[0].sublayers[0];
  CARenderer *r = [CARenderer rendererWithMTLTexture:t options:@{ kCARendererMetalCommandQueue: q }]; r.layer = host; r.bounds = host.bounds; [CATransaction flush]; double t0 = CACurrentMediaTime();
  double g[61], c1[61]; struct rusage a, b;
  for (int i = 0; i < 61; i++) { [CATransaction begin]; [CATransaction setDisableActions:YES]; list.position = CGPointMake(w / 2, h / 2 - (i == 60 ? 0 : i * 2)); [CATransaction commit]; [CATransaction flush];
    getrusage(RUSAGE_SELF, &a); double c = CACurrentMediaTime(); [r beginFrameAtTime:t0 + i / 60.0 timeStamp:NULL]; [r addUpdateRect:r.bounds]; [r render]; [r endFrame]; getrusage(RUSAGE_SELF, &b); id<MTLCommandBuffer> cb = [q commandBuffer]; if (i == 60) { id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder]; [e synchronizeResource:t]; [e endEncoding]; } [cb commit]; [cb waitUntilCompleted]; g[i] = (CACurrentMediaTime() - c) * 1000;
    c1[i] = (b.ru_utime.tv_sec - a.ru_utime.tv_sec + b.ru_stime.tv_sec - a.ru_stime.tv_sec) * 1e3 + (b.ru_utime.tv_usec - a.ru_utime.tv_usec + b.ru_stime.tv_usec - a.ru_stime.tv_usec) / 1e3; }
  NSMutableData *px = [NSMutableData dataWithLength:t.width * t.height * 4]; [t getBytes:px.mutableBytes bytesPerRow:t.width * 4 fromRegion:MTLRegionMake2D(0, 0, t.width, t.height) mipmapLevel:0];
  int worst = 0; long diff = 0; if (scrollLast.length == px.length) { const uint8_t *x = scrollLast.bytes, *y = px.bytes; for (NSUInteger i = 0; i < px.length; i++) { int e = abs(x[i] - y[i]); if (e) diff++; if (e > worst) worst = e; } } else worst = -1; if (!fades && !ras) scrollLast = px;
  qsort(g, 60, sizeof(double), cmp); qsort(c1, 60, sizeof(double), cmp);
  printf("scroll %-8s %-8s %3d samples %-10s: %.2f ms a frame, cpu %.2f ms (median of 60)", label.UTF8String, fades ? "overlay" : "mask", n, ras ? "kept" : "redrawn", g[30], c1[30]); if (worst >= 0 && (fades || ras)) printf("; at rest against now: %ld values differ, most by %d", diff, worst); printf("\n"); } }
int main() { @autoreleasepool { NSArray *all = MTLCopyAllDevices(); dev = all.firstObject; q = [dev newCommandQueue]; printf("gpu %s\n", dev.name.UTF8String);
  for (int k = 0; k < 2; k++) for (int d = 0; d < 3; d++) { dials = d ? 8 : 0; dras = d == 2; printf("%d dials%s: ", dials, dras ? " kept" : ""); scroll(@"flat", 951, 669, 1, 120, NO, YES); }
  dials = 8; dras = NO; scrollLast = nil; scroll(@"flat", 951, 669, 0, 120, NO, NO); scroll(@"flat", 951, 669, 1, 120, NO, YES); } }
