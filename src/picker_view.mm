// Plugin Picker overlay: a transparent window over REAPER in which Core Animation layers show the plugins.
// Pictures, shadows and movement are composited by the GPU at the display's own refresh rate.
// The view knows nothing about REAPER: it reads a list written by the script and reports what the user did.
#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#import <ImageIO/ImageIO.h>
#include <deque>
#include <string>
#include "picker_view.h"
#pragma clang diagnostic error "-Wunguarded-availability-new"

static std::deque<std::string> g_events;
static void emit(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);
static void emit(NSString *fmt, ...)
{
  va_list a; va_start(a, fmt);
  NSString *s = [[NSString alloc] initWithFormat:fmt arguments:a];
  va_end(a);
  g_events.push_back(s.UTF8String);
}

// ------------------------------------------------------------------ data
@interface PPItem : NSObject
@property NSString *uid, *name, *vendor, *small, *big, *lname, *search;
@property NSArray<NSString *> *cats;
@property BOOL inst, has, fav, hidden, on;       // on: part of the current layout
@property int ver, uses;
@property double w, h, last;                     // captured window size in points, time of last use
@property CALayer *tile, *pic, *star;
@property CATextLayer *text;
@property CGRect frame;
@property BOOL loaded;
@end
@implementation PPItem
- (double)aspect:(double)crop
{
  if (!_has || _w <= 0 || _h <= 0) return 1.45;
  double h = _h - crop;
  if (h < _h * .5) h = _h;
  return MAX(.4, MIN(4.5, _w / h));
}
@end

@interface PPData : NSObject
@property NSMutableArray<PPItem *> *items;
@property NSMutableDictionary<NSString *, NSString *> *opt;
@property NSArray<NSString *> *instCats, *fxCats, *allInst, *allFx, *dirs;
- (double)num:(NSString *)k;
- (BOOL)offers:(NSString *)k;                    // there is such a name below the plugins
- (NSColor *)color:(NSString *)k lit:(BOOL)lit;
- (NSString *)home;                              // the category the picker opens with, and Esc goes back to
@end
@implementation PPData
- (double)num:(NSString *)k { return _opt[k].doubleValue; }
- (BOOL)offers:(NSString *)k
{
  if ([k isEqual:@"all"]) return ![self num:@"noall"];
  const BOOL fav = [k isEqual:@"fav"], hid = [k isEqual:@"hidden"];
  if (fav || hid || [k isEqual:@"recent"]) { for (PPItem *p in _items) if (hid ? p.hidden : !p.hidden && (fav ? p.fav : p.last > 0)) return YES; return NO; }
  return [_instCats containsObject:k] || [_fxCats containsObject:k];
}
- (NSString *)home
{
  NSString *h = _opt[@"home"];
  if (h.length && [self offers:h]) return h;
  if ([self offers:@"all"]) return @"all";
  return _instCats.firstObject ?: _fxCats.firstObject ?: [self offers:@"fav"] ? @"fav" : [self offers:@"recent"] ? @"recent" : @"all";
}
- (NSColor *)color:(NSString *)k lit:(BOOL)lit               // folders can have their own, which is darker than white
{
  unsigned c = 0xFFFFFF; NSString *s = _opt[@"dircolor"];
  if (s.length && [_dirs containsObject:k]) [[NSScanner scannerWithString:s] scanHexInt:&c];
  return [NSColor colorWithSRGBRed:(c >> 16 & 255) / 255. green:(c >> 8 & 255) / 255. blue:(c & 255) / 255. alpha:lit ? 1 : c == 0xFFFFFF ? .62 : .85];
}
+ (PPData *)read:(NSString *)path
{
  NSString *s = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
  if (!s) return nil;
  PPData *d = [PPData new];
  d.items = [NSMutableArray array]; d.opt = [NSMutableDictionary dictionary];
  for (NSString *line in [s componentsSeparatedByString:@"\n"]) {
    NSArray<NSString *> *f = [line componentsSeparatedByString:@"\t"];
    if (f.count < 3) continue;
    if ([f[0] isEqual:@"O"]) d.opt[f[1]] = f[2];
    else if ([f[0] isEqual:@"C"]) {
      NSArray *c = f[2].length ? [f[2] componentsSeparatedByString:@"|"] : @[];
      if ([f[1] isEqual:@"inst"]) d.instCats = c; else if ([f[1] isEqual:@"fx"]) d.fxCats = c;
      else if ([f[1] isEqual:@"allinst"]) d.allInst = c; else d.allFx = c;
    }
    else if ([f[0] isEqual:@"P"] && f.count >= 16) {
      PPItem *p = [PPItem new];
      p.uid = f[1]; p.name = f[2]; p.vendor = f[3]; p.cats = [f[4] componentsSeparatedByString:@"|"];
      p.inst = f[5].intValue; p.has = f[6].intValue; p.w = f[7].doubleValue; p.h = f[8].doubleValue;
      p.ver = f[9].intValue; p.fav = f[10].intValue; p.hidden = f[11].intValue; p.uses = f[12].intValue; p.last = f[13].doubleValue;
      p.small = f[14]; p.big = f[15];
      p.lname = p.name.lowercaseString;
      p.search = [NSString stringWithFormat:@"%@ %@ %@", p.name, p.vendor, [[p.cats componentsJoinedByString:@" "] stringByAppendingFormat:@" %@", f.count > 16 ? f[16] : @""]].lowercaseString;
      [d.items addObject:p];
    }
  }
  d.dirs = [d.opt[@"dirs"] length] ? [d.opt[@"dirs"] componentsSeparatedByString:@"|"] : @[];
  return d;
}
@end

// ------------------------------------------------------------------ pictures
static NSMutableDictionary<NSString *, id> *g_images;       // main thread only
static NSMutableSet<NSString *> *g_loading;
static NSOperationQueue *g_queue;
static NSCache<NSString *, id> *g_large;

static CGImageRef decode(NSString *path, int px, double cropFraction) CF_RETURNS_RETAINED
{
  NSDictionary *none = @{ (id)kCGImageSourceShouldCache: @NO };
  CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], (__bridge CFDictionaryRef)none);
  if (!src) return NULL;
  NSDictionary *o = @{ (id)kCGImageSourceCreateThumbnailFromImageAlways: @YES, (id)kCGImageSourceShouldCacheImmediately: @YES,
                       (id)kCGImageSourceThumbnailMaxPixelSize: @(px) };
  CGImageRef img = CGImageSourceCreateThumbnailAtIndex(src, 0, (__bridge CFDictionaryRef)o);
  CFRelease(src);
  if (!img) return NULL;
  // leave out REAPER's own strip at the top and redraw into a plain bitmap, which the GPU can take as it is
  const size_t w = CGImageGetWidth(img), h = CGImageGetHeight(img), top = (size_t)(h * cropFraction);
  CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGContextRef c = CGBitmapContextCreate(NULL, w, h - top, 8, 0, cs, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
  CGColorSpaceRelease(cs);
  if (!c) return img;
  CGContextDrawImage(c, CGRectMake(0, 0, w, h), img);      // origin at the bottom: the top strip falls outside
  CGImageRef out = CGBitmapContextCreateImage(c);
  CGContextRelease(c); CGImageRelease(img);
  return out;
}
static double cropOf(PPItem *p, double crop) { return p.h > 0 && crop < p.h * .5 ? crop / p.h : 0; }
static NSString *keyOf(PPItem *p, double crop) { return [NSString stringWithFormat:@"%@#%d#%.0f", p.uid, p.ver, crop]; }

static void loadSmall(PPItem *p, double crop, BOOL urgent, void (^done)(id))
{
  if (!g_images) {
    g_images = [NSMutableDictionary dictionary]; g_loading = [NSMutableSet set];
    g_queue = [NSOperationQueue new]; g_queue.maxConcurrentOperationCount = 4;
    g_large = [NSCache new]; g_large.countLimit = 24;
  }
  NSString *key = keyOf(p, crop);
  id have = g_images[key];
  if (have) { if (done) done(have); return; }
  if (!done && [g_loading containsObject:key]) return;
  [g_loading addObject:key];
  NSString *path = p.big, *alt = p.small; const double cf = cropOf(p, crop);
  NSBlockOperation *op = [NSBlockOperation blockOperationWithBlock:^{
    CGImageRef img = decode(path, 460, cf);
    if (!img) img = decode(alt, 460, cf);
    id obj = CFBridgingRelease(img);
    dispatch_async(dispatch_get_main_queue(), ^{
      [g_loading removeObject:key];
      if (obj) g_images[key] = obj;
      if (done) done(obj);
    });
  }];
  op.queuePriority = urgent ? NSOperationQueuePriorityHigh : NSOperationQueuePriorityLow;
  op.qualityOfService = urgent ? NSQualityOfServiceUserInteractive : NSQualityOfServiceUtility;
  [g_queue addOperation:op];
}

// ------------------------------------------------------------------ animation helpers
static CAMediaTimingFunction *easeOut() { return [CAMediaTimingFunction functionWithControlPoints:.22 :1 :.36 :1]; }
static void quiet(void (^b)(void)) { [CATransaction begin]; [CATransaction setDisableActions:YES]; b(); [CATransaction commit]; }
static void smooth(double t, void (^b)(void))
{
  [CATransaction begin]; [CATransaction setAnimationDuration:t]; [CATransaction setAnimationTimingFunction:easeOut()]; b(); [CATransaction commit];
}
// A spring without overshoot: the way windows move in Mission Control. Continues from where the layer is now.
static void spring(CALayer *l, NSString *key, id to, double stiffness)
{
  CASpringAnimation *a = [CASpringAnimation animationWithKeyPath:key];
  CALayer *now = l.presentationLayer ?: l;
  a.fromValue = [now valueForKeyPath:key]; a.toValue = to;
  a.mass = 1; a.stiffness = stiffness; a.damping = 2 * sqrt(stiffness);
  a.duration = a.settlingDuration;
  quiet(^{ [l setValue:to forKeyPath:key]; });
  [l addAnimation:a forKey:key];
}
static NSColor *gray(double v, double a) { return [NSColor colorWithSRGBRed:v green:v blue:v alpha:a]; }
// The font chosen in Settings, or that of the system
static NSString *g_face;
static NSFont *uiFont(double size, NSFontWeight weight)
{
  if (g_face.length) {
    const int w = weight >= NSFontWeightSemibold ? 9 : weight >= NSFontWeightMedium ? 6 : 5;
    NSFont *f = [NSFontManager.sharedFontManager fontWithFamily:g_face traits:0 weight:w size:size];
    if (!f) f = [NSFontManager.sharedFontManager fontWithFamily:g_face traits:0 weight:5 size:size];
    if (f) return f;
  }
  return [NSFont systemFontOfSize:size weight:weight];
}
// Places a line of text. The frames are made for the font of the system, another one can be taller: it gets the room it needs, around the same middle.
static void seat(CATextLayer *t, CGRect r, int lines = 1)
{
  if (g_face.length) {
    NSFont *f = (__bridge NSFont *)t.font;
    const double h = ceil((f.ascender - f.descender + f.leading) * lines) + 1;
    r = CGRectMake(r.origin.x, round(CGRectGetMidY(r) - h / 2), r.size.width, h);
  }
  t.frame = r;
}
static CATextLayer *makeText(NSString *s, NSFont *f, NSColor *c, double scale)
{
  CATextLayer *t = [CATextLayer layer];
  t.font = (__bridge CFTypeRef)f; t.fontSize = f.pointSize; t.foregroundColor = c.CGColor; t.string = s; t.contentsScale = scale;
  t.truncationMode = kCATruncationEnd;
  return t;
}
static NSSize sizeOf(NSString *s, NSFont *f) { NSSize z = [s sizeWithAttributes:@{ NSFontAttributeName: f }]; return NSMakeSize(ceil(z.width) + 1, ceil(z.height)); }

// ------------------------------------------------------------------ views
@class PPRoot;
@interface PPWindow : NSWindow @end
@implementation PPWindow
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return NO; }
@end

@interface PPDoc : NSView
@property (weak) PPRoot *root;
@property CALayer *stage;
@end
@interface PPScroll : NSScrollView                 // trackpad gestures, momentum, soft edges, animated jumps
@property (weak) PPRoot *root;
@property int axis;                               // 0 undecided, 1 sideways gesture, 2 up/down gesture
@property double cur, pos, target, vel, lastTime; // cur: exact position while springing (AppKit rounds bounds to pixels)
                                                  // pos: where the fingers are, also beyond the edges
@property BOOL springing, ignoreMomentum;
@property id link;                                // CADisplayLink, a plain timer before macOS 14
- (void)glideTo:(double)x;
- (void)stop;
@end
@interface PPStrip : NSView                       // category names
@property (weak) PPRoot *root;
@property NSMutableDictionary<NSString *, CATextLayer *> *labels;
@property NSMutableDictionary<NSString *, NSValue *> *rects;
@property NSString *hot;
@end
@interface PPGlass : NSView @property CALayer *stage; @end   // things that float above the plugins, never clicked

@interface PPRoot : NSView <NSMenuDelegate>
@property PPData *data;
@property PPScroll *scroll;
@property PPDoc *doc;
@property PPStrip *strip;
@property PPGlass *glass;
@property NSString *filter, *query, *latin;
@property PPItem *hover, *sel, *pressed, *dragged;
@property CATextLayer *search, *target, *tagName, *tagInfo, *gear, *scan, *swap;
@property CALayer *plate, *caret, *lens;
@property double thumb, stripH, pinch;
@property BOOL closing, busy, scrolling;
@property NSString *targetText;
@property NSPoint downAt;
@property NSWindow *ghost;
@property CATextLayer *ghostText;
@property NSMenu *popup;
@property PPItem *menuItem;
- (void)layoutAll:(BOOL)animated keep:(BOOL)keep;
@property double born;
- (void)hoverAt:(NSPoint)p;
- (void)endHover;
- (void)scrollBegan; - (void)scrollEnded;
- (void)choose:(NSString *)cat;
- (void)tileDown:(NSEvent *)e; - (void)tileDrag:(NSEvent *)e; - (void)tileUp:(NSEvent *)e; - (void)tileMenu:(NSEvent *)e;
@end

static PPWindow *g_win;
static PPRoot *g_root;
static NSWindow *g_main;

@implementation PPGlass
- (instancetype)initWithFrame:(NSRect)f
{
  if ((self = [super initWithFrame:f])) { _stage = [CALayer layer]; _stage.geometryFlipped = YES; self.layer = _stage; self.wantsLayer = YES; }
  return self;
}
- (BOOL)isFlipped { return YES; }
- (NSView *)hitTest:(NSPoint)p { return nil; }
@end

@implementation PPDoc
- (instancetype)initWithFrame:(NSRect)f
{
  if ((self = [super initWithFrame:f])) {
    CALayer *host = [CALayer layer]; host.geometryFlipped = YES;
    self.layer = host; self.wantsLayer = YES;
    _stage = [CALayer layer]; [host addSublayer:_stage];
  }
  return self;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }
- (void)mouseDown:(NSEvent *)e { [_root tileDown:e]; }
- (void)mouseDragged:(NSEvent *)e { [_root tileDrag:e]; }
- (void)mouseUp:(NSEvent *)e { [_root tileUp:e]; }
- (void)rightMouseDown:(NSEvent *)e { [_root tileMenu:e]; }
@end

@interface PPClip : NSClipView @end
@implementation PPClip
- (NSRect)constrainBoundsRect:(NSRect)r { r.origin.y = 0; return r; }     // allows the soft pull beyond the edges
@end

@implementation PPScroll
+ (BOOL)isCompatibleWithResponsiveScrolling { return NO; }
- (double)maxX { return MAX(0, self.documentView.frame.size.width - self.contentView.bounds.size.width); }
- (double)x { return self.contentView.bounds.origin.x; }
- (void)show:(double)x { [self.contentView setBoundsOrigin:NSMakePoint(x, 0)]; }
// Beyond an edge the content follows the fingers less and less, like everywhere in macOS.
- (double)soft:(double)p
{
  const double m = self.maxX, W = self.contentView.bounds.size.width;
  const double over = p < 0 ? -p : p > m ? p - m : 0;
  const double shown = (1 - 1 / (over * .55 / W + 1)) * W;
  return p < 0 ? -shown : p > m ? m + shown : p;
}
- (void)stop { [_link invalidate]; _link = nil; _springing = NO; }
- (void)springTo:(double)x velocity:(double)v
{
  if (!_springing) _cur = self.x;
  _target = x; _vel = v; _springing = YES;
  if (_link) return;
  _lastTime = 0;
  if (@available(macOS 14.0, *)) {
    CADisplayLink *l = [self displayLinkWithTarget:self selector:@selector(tick:)];
    [l addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes]; _link = l;
  } else {
    NSTimer *t = [NSTimer timerWithTimeInterval:1. / 60 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
    [NSRunLoop.mainRunLoop addTimer:t forMode:NSRunLoopCommonModes]; _link = t;
  }
}
- (void)glideTo:(double)x { [self springTo:MAX(0, MIN(self.maxX, x)) velocity:_springing ? _vel : 0]; }
- (void)tick:(id)l
{
  double now = CACurrentMediaTime();
  if (@available(macOS 14.0, *)) if ([l isKindOfClass:CADisplayLink.class]) now = ((CADisplayLink *)l).targetTimestamp;
  const double dt = _lastTime > 0 ? MIN(.05, now - _lastTime) : 1. / 120;
  _lastTime = now;
  // critically damped spring, exact solution for the step
  const double w = 13, d = _cur - _target, b = _vel + w * d, e = exp(-w * dt);
  const double nd = (d + b * dt) * e;
  _vel = (b - w * (d + b * dt)) * e;
  if (fabs(nd) < .3 && fabs(_vel) < 8) { [self show:_target]; [self stop]; [_root scrollEnded]; return; }
  _cur = _target + nd;
  [self show:_cur];
}
- (void)settle                                    // the gesture is over
{
  const double p = self.x, m = self.maxX;
  if (p < 0 || p > m) [self springTo:p < 0 ? 0 : m velocity:0]; else [_root scrollEnded];
}
- (void)scrollWheel:(NSEvent *)e
{
  const double dx = e.scrollingDeltaX, dy = e.scrollingDeltaY;
  if (!e.hasPreciseScrollingDeltas) {             // a mouse wheel: every notch moves the goal, the spring follows
    const double d = fabs(dx) > fabs(dy) ? dx : dy;
    if (d != 0) { [_root scrollBegan]; [self glideTo:(_springing ? _target : self.x) - d * 90]; }
    return;
  }
  if (e.phase & (NSEventPhaseMayBegin | NSEventPhaseBegan)) {   // fingers down: whatever was moving stops under them
    [self stop];
    _axis = 0; _ignoreMomentum = NO; _pos = self.x;
    if (e.phase & NSEventPhaseBegan) [_root scrollBegan];
  }
  if (e.momentumPhase != NSEventPhaseNone && _ignoreMomentum) return;
  if (_axis == 0 && (dx != 0 || dy != 0)) _axis = fabs(dy) > fabs(dx) * 1.2 ? 2 : 1;     // up/down swipes move sideways too
  const double d = _axis == 2 ? dy : dx;
  if (d != 0) {
    if (_springing) { [self stop]; _pos = self.x; }
    _pos -= d;
    const double m = self.maxX;
    if (e.momentumPhase != NSEventPhaseNone && (_pos < 0 || _pos > m)) {     // thrown against an edge: bounce with the speed it had
      _ignoreMomentum = YES;
      [self show:_pos < 0 ? 0 : m];
      [self springTo:_pos < 0 ? 0 : m velocity:MAX(-4000, MIN(4000, -d * 60))];
      return;
    }
    [self show:[self soft:_pos]];
  }
  if (e.momentumPhase & (NSEventPhaseEnded | NSEventPhaseCancelled)) [self settle];
  else if (e.phase & (NSEventPhaseEnded | NSEventPhaseCancelled)) {
    const double p = self.x;
    if (p < 0 || p > self.maxX) { _ignoreMomentum = YES; [self settle]; }
    else {                                        // momentum follows at once, or not at all
      [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(maybeSettle) object:nil];
      [self performSelector:@selector(maybeSettle) withObject:nil afterDelay:.08];
    }
  }
  if (e.momentumPhase & NSEventPhaseBegan) [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(maybeSettle) object:nil];
}
- (void)maybeSettle { if (!_springing) [self settle]; }
@end

@implementation PPStrip
- (instancetype)initWithFrame:(NSRect)f
{
  if ((self = [super initWithFrame:f])) {
    CALayer *l = [CALayer layer]; l.geometryFlipped = YES; self.layer = l; self.wantsLayer = YES;
    _labels = [NSMutableDictionary dictionary]; _rects = [NSMutableDictionary dictionary];
  }
  return self;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }
- (NSString *)at:(NSPoint)p { for (NSString *k in _rects) if (NSPointInRect(p, NSInsetRect(_rects[k].rectValue, -13, -3))) return k; return nil; }
- (NSView *)hitTest:(NSPoint)p { return [self at:[self convertPoint:p fromView:self.superview]] ? self : nil; }
- (void)mouseDown:(NSEvent *)e { NSString *k = [self at:[self convertPoint:e.locationInWindow fromView:nil]]; if (k) [_root choose:k]; }
- (void)scrollWheel:(NSEvent *)e { [_root.scroll scrollWheel:e]; }
- (void)paint
{
  PPItem *h = _root.hover;
  smooth(.2, ^{
    for (NSString *k in self.labels) {
      const BOOL on = [k isEqual:self.root.filter] && !self.root.query.length;
      const BOOL lit = on || [k isEqual:self.hot] || (h && !self.root.query.length && [h.cats containsObject:k]);
      self.labels[k].foregroundColor = [self.root.data color:k lit:lit].CGColor;
    }
  });
}
- (double)build:(double)W animated:(BOOL)anim                // returns the height
{
  PPData *d = _root.data;
  const double scale = self.window.backingScaleFactor ?: 2;
  NSDictionary *title = @{ @"all": @"All", @"fav": @"Favorites", @"recent": @"Recent", @"hidden": @"Hidden" };
  int fav = 0, rec = 0, hid = 0;
  for (PPItem *p in d.items) { if (p.hidden) hid++; else { fav += p.fav; rec += p.last > 0; } }
  NSMutableArray *every = [NSMutableArray array];       // All, Instruments, the effects, then the personal lists
  if ([d offers:@"all"]) [every addObject:@"all"];
  [every addObjectsFromArray:d.instCats ?: @[]]; [every addObjectsFromArray:d.fxCats ?: @[]];
  if (fav) [every addObject:@"fav"]; if (rec) [every addObject:@"recent"]; if (hid) [every addObject:@"hidden"];
  NSFont *nf = uiFont(16, NSFontWeightRegular), *bf = uiFont(25, NSFontWeightMedium);
  NSSize (^sz)(NSString *) = ^NSSize(NSString *k) {
    const BOOL on = [k isEqual:self.root.filter] && !self.root.query.length;
    return sizeOf(title[k] ?: k, on ? bf : nf);
  };
  const double gap = 28;
  double sum = 0;
  double (^room)(NSString *) = ^double(NSString *k) { return sizeOf(title[k] ?: k, nf).width + gap; };     // the same line breaks whatever is selected
  for (NSString *c in every) sum += room(c);
  const int n = MAX(1, (int)ceil(sum / (W - ([d.opt[@"switch"] length] ? 300 : 220))));
  NSMutableArray<NSMutableArray *> *lines = [NSMutableArray array];
  NSMutableArray *line = [NSMutableArray array]; double lw = 0;
  for (NSString *c in every) {
    if (line.count && lw + room(c) / 2 > sum / n && (int)lines.count < n - 1) { [lines addObject:line]; line = [NSMutableArray array]; lw = 0; }
    [line addObject:c]; lw += room(c);
  }
  if (line.count) [lines addObject:line];
  NSMutableSet *gone = [NSMutableSet setWithArray:_labels.allKeys];
  [_rects removeAllObjects];
  double y = 4;
  NSMutableArray *moves = [NSMutableArray array];
  for (NSUInteger i = 0; i < lines.count; i++) {
    const double lh = 31;
    double w = -gap;
    for (NSString *k in lines[i]) w += sz(k).width + gap;
    double x = (W - w) / 2;
    for (NSString *k in lines[i]) {
      const BOOL on = [k isEqual:_root.filter] && !_root.query.length;
      const NSSize s = sz(k), base = sizeOf(title[k] ?: k, nf);
      CATextLayer *t = _labels[k];
      const NSPoint c = NSMakePoint(x + s.width / 2, y + lh / 2);
      const double z = on ? 25. / 16 : 1;
      if (!t) {
        t = makeText(title[k] ?: k, nf, [d color:k lit:NO], scale * 1.6);
        t.shadowOpacity = .8; t.shadowRadius = 3; t.shadowOffset = CGSizeMake(0, 1);
        CATextLayer *nt = t;
        quiet(^{ nt.bounds = CGRectMake(0, 0, base.width, base.height); nt.position = c; nt.transform = CATransform3DMakeScale(z, z, 1); [self.layer addSublayer:nt]; });
        _labels[k] = t;
      } else [moves addObject:@[ t, [NSValue valueWithPoint:c], @(z) ]];
      [gone removeObject:k];
      _rects[k] = [NSValue valueWithRect:NSMakeRect(x, y, s.width, lh)];
      x += s.width + gap;
    }
    y += lh;
  }
  for (NSString *k in gone) { [_labels[k] removeFromSuperlayer]; [_labels removeObjectForKey:k]; }
  for (NSArray *m in moves) {
    CATextLayer *t = m[0];
    NSValue *to = [NSValue valueWithCATransform3D:CATransform3DMakeScale([m[2] doubleValue], [m[2] doubleValue], 1)];
    if (anim) { spring(t, @"position", m[1], 260); spring(t, @"transform", to, 260); }
    else quiet(^{ t.position = [m[1] pointValue]; t.transform = to.CATransform3DValue; });
  }
  [self paint];
  return y + 12;
}
@end

// letters typed on a Ukrainian layout are also tried as the Latin keys in the same place
static NSString *latinKeys(NSString *s)
{
  static NSDictionary *m;
  if (!m) {
    NSString *a = @"йцукенгшщзхїфівапролджєячсмитьбюыэъ", *b = @"qwertyuiop[]asdfghjkl;'zxcvbnm,.s']";
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < a.length; i++) d[[a substringWithRange:NSMakeRange(i, 1)]] = [b substringWithRange:NSMakeRange(i, 1)];
    m = d;
  }
  NSMutableString *o = [NSMutableString string];
  for (NSUInteger i = 0; i < s.length; i++) { NSString *c = [s substringWithRange:NSMakeRange(i, 1)]; [o appendString:m[c] ?: c]; }
  return o;
}
static int score(PPItem *p, NSString *q)
{
  int total = 0; BOOL any = NO;
  for (NSString *w in [q componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet]) {
    if (!w.length) continue;
    any = YES;
    const NSRange r = [p.lname rangeOfString:w];
    if (r.location == 0) total += 100;
    else if (r.location != NSNotFound) total += [NSCharacterSet.alphanumericCharacterSet characterIsMember:[p.lname characterAtIndex:r.location - 1]] ? 30 : 60;
    else if ([p.search containsString:w]) total += 10;
    else return -1;
  }
  return any ? total + MIN(p.uses, 9) : -1;
}

@implementation PPRoot
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }
- (double)crop { return [_data num:@"crop"]; }
- (double)px { return self.window.backingScaleFactor ?: 2; }

- (void)setUp
{
  self.wantsLayer = YES;
  _filter = _data.opt[@"filter"]; if (!_filter || ![_data offers:_filter]) _filter = _data.home;
  _query = _data.opt[@"query"] ?: @""; _latin = latinKeys(_query.lowercaseString);
  _thumb = MAX(60, MIN(240, [_data num:@"thumb"])); _pinch = 1;
  const NSRect b = self.bounds;
  _scroll = [[PPScroll alloc] initWithFrame:b];
  _scroll.drawsBackground = NO; _scroll.borderType = NSNoBorder;
  _scroll.hasHorizontalScroller = NO; _scroll.hasVerticalScroller = NO;
  _scroll.wantsLayer = YES;
  _scroll.contentView = [[PPClip alloc] initWithFrame:b];
  _scroll.contentView.drawsBackground = NO; _scroll.automaticallyAdjustsContentInsets = NO;
  _doc = [[PPDoc alloc] initWithFrame:b]; _doc.root = self;
  _scroll.documentView = _doc; _scroll.root = self;
  [self addSubview:_scroll];
  _strip = [[PPStrip alloc] initWithFrame:NSMakeRect(0, b.size.height - 100, b.size.width, 100)]; _strip.root = self;
  [self addSubview:_strip];
  _glass = [[PPGlass alloc] initWithFrame:b];
  [self addSubview:_glass];

  CALayer *g = _glass.stage;
  const double s = self.px, W = b.size.width;
  _search = makeText(@"", uiFont(22, NSFontWeightSemibold), gray(1, 1), s);
  _search.alignmentMode = kCAAlignmentCenter;
  _target = makeText(@"", uiFont(14, NSFontWeightRegular), gray(1, .72), s); _target.alignmentMode = kCAAlignmentCenter;
  _gear = makeText(@"Settings", uiFont(13, NSFontWeightRegular), gray(1, .65), s); _gear.alignmentMode = kCAAlignmentRight;
  _scan = makeText(@"", uiFont(13, NSFontWeightRegular), gray(1, .65), s); _scan.alignmentMode = kCAAlignmentRight;
  _swap = makeText(@"", uiFont(13, NSFontWeightRegular), gray(1, .65), s); _swap.alignmentMode = kCAAlignmentRight;
  seat(_swap, CGRectMake(W - 138, b.size.height - 36, 120, 18));      // Settings in the top corner, this one in the bottom corner
  _caret = [CALayer layer]; _caret.backgroundColor = NSColor.controlAccentColor.CGColor; _caret.cornerRadius = 1; _caret.opacity = 0;
  _lens = [CALayer layer];
  NSImage *icon = nil;
  if (@available(macOS 12.0, *)) icon = [[NSImage imageWithSystemSymbolName:@"magnifyingglass" accessibilityDescription:nil]
    imageWithSymbolConfiguration:[[NSImageSymbolConfiguration configurationWithPointSize:19 weight:NSFontWeightMedium]
      configurationByApplyingConfiguration:[NSImageSymbolConfiguration configurationWithPaletteColors:@[ gray(1, .9) ]]]];
  if (icon) { _lens.contents = [icon layerContentsForContentsScale:s]; _lens.contentsScale = s; _lens.frame = CGRectMake((W - icon.size.width) / 2, 18, icon.size.width, icon.size.height); }
  seat(_search, CGRectMake(0, 15, W, 30)); seat(_target, CGRectMake(W * .2, 47, W * .6, 20));
  seat(_gear, CGRectMake(W - 96, 18, 78, 18)); seat(_scan, CGRectMake(W - 300, 18, 190, 18));
  _plate = [CALayer layer]; _plate.backgroundColor = gray(.03, .94).CGColor; _plate.cornerRadius = 9; _plate.opacity = 0;
  _plate.shadowOpacity = .5; _plate.shadowRadius = 10; _plate.shadowOffset = CGSizeMake(0, 4);
  _tagName = makeText(@"", uiFont(15, NSFontWeightSemibold), gray(1, 1), s);
  _tagInfo = makeText(@"", uiFont(12, NSFontWeightRegular), gray(1, .65), s);
  [_plate addSublayer:_tagName]; [_plate addSublayer:_tagInfo];
  for (CALayer *l in @[ _lens, _search, _caret, _target, _gear, _scan, _swap ]) { l.shadowOpacity = l == _caret ? 0 : .7; l.shadowRadius = 3; l.shadowOffset = CGSizeMake(0, 1); [g addSublayer:l]; }
  [g addSublayer:_plate];

  [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect owner:self userInfo:nil]];
  NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
  _scroll.contentView.postsBoundsChangedNotifications = YES;
  [nc addObserver:self selector:@selector(moved) name:NSViewBoundsDidChangeNotification object:_scroll.contentView];
  [nc addObserver:self selector:@selector(lostKey) name:NSWindowDidResignKeyNotification object:self.window];
  [self texts];
}
- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }

- (void)texts
{
  int missing = 0;
  for (PPItem *p in _data.items) if (!p.hidden && !p.has) missing++;
  missing = MIN(missing, (int)[_data num:@"missing"]);
  const double W = self.bounds.size.width;
  const BOOL typing = _query.length > 0;
  quiet(^{ self.search.string = self.query; self.swap.string = self.data.opt[@"switch"] ?: @""; self.scan.string = missing ? [NSString stringWithFormat:@"Capture previews: %d", missing] : @""; });
  const double qw = sizeOf(_query, uiFont(22, NSFontWeightSemibold)).width;
  quiet(^{ self.caret.frame = CGRectMake((W + qw) / 2 + 3, 18, 2, 24); });
  smooth(.2, ^{ self.lens.opacity = typing ? 0 : 1; self.caret.opacity = typing ? 1 : 0; });
  if (typing && ![_caret animationForKey:@"blink"]) {
    CAKeyframeAnimation *k = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
    k.values = @[ @1, @1, @0, @0, @1 ]; k.keyTimes = @[ @0, @.45, @.55, @.9, @1 ]; k.duration = 1.1; k.repeatCount = HUGE_VALF;
    [_caret addAnimation:k forKey:@"blink"];
  } else if (!typing) [_caret removeAnimationForKey:@"blink"];
}
- (void)say:(NSString *)s for:(double)t
{
  quiet(^{ self.target.string = s; self.target.foregroundColor = gray(1, 1).CGColor; });
  [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(quietTarget) object:nil];
  [self performSelector:@selector(quietTarget) withObject:nil afterDelay:t];
}
- (void)quietTarget { quiet(^{ self.target.string = self.targetText ?: @""; self.target.foregroundColor = gray(1, .72).CGColor; }); }

// ---------------------------------------------------------------- layout
- (NSArray<PPItem *> *)chosen:(BOOL)inst
{
  NSMutableArray *t = [NSMutableArray array];
  NSString *f = _filter;
  if (_query.length) {
    NSMutableArray *k = [NSMutableArray array];
    NSString *q = _query.lowercaseString;
    for (PPItem *p in _data.items) if (p.inst == inst && !p.hidden) {
      int s = score(p, q); if (s < 0) s = score(p, _latin);
      if (s >= 0) [k addObject:@[ p, @(s) ]];
    }
    [k sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSArray *a, NSArray *b) { return [b[1] compare:a[1]]; }];
    for (NSArray *e in k) [t addObject:e[0]];
    return t;
  }
  for (PPItem *p in _data.items) {
    if (p.inst != inst || p.hidden != [f isEqual:@"hidden"]) continue;
    if ([f isEqual:@"all"] || [f isEqual:@"hidden"] || ([f isEqual:@"fav"] && p.fav) || ([f isEqual:@"recent"] && p.last > 0) || [p.cats containsObject:f]) [t addObject:p];
  }
  if ([f isEqual:@"recent"]) [t sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(PPItem *a, PPItem *b) { return a.last > b.last ? NSOrderedAscending : a.last < b.last ? NSOrderedDescending : NSOrderedSame; }];
  else if (![f isEqual:@"all"]) [t sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(PPItem *a, PPItem *b) { return [a.lname compare:b.lname]; }];
  return t;
}
- (NSSize)size:(PPItem *)p unit:(double)u
{
  const double h = u * .76, w = h * [p aspect:self.crop], k = MIN(1, u * 1.95 / w);
  return NSMakeSize(round(w * k), round(h * k));
}
- (double)rowHeight:(double)u { return u * .97 + ([_data num:@"names"] ? 17 : 0); }
- (void)place:(NSArray<PPItem *> *)row x:(double)x0 width:(double)W y:(double)y unit:(double)u spread:(BOOL)spread
{
  double sum = 0;
  for (PPItem *p in row) sum += [self size:p unit:u].width;
  double gap = u * .2, x = x0;
  if (spread && row.count > 1) gap = (W - sum) / (row.count - 1); else x = x0 + (W - sum - gap * (row.count - 1)) / 2;
  for (PPItem *p in row) {
    const NSSize s = [self size:p unit:u];
    p.frame = CGRectMake(round(x), round(y + (u * .76 - s.height) / 2), s.width, s.height);
    p.on = YES;
    x += s.width + gap;
  }
}
// A fixed number of lines of equal length; each plugin goes to the shortest one, so categories follow each other left to right.
- (double)lanes:(NSArray<PPItem *> *)items x:(double)x0 y:(double)y0 rows:(int)n unit:(double)u
{
  if (!items.count) return 0;
  n = MIN(n, (int)items.count);
  NSMutableArray<NSMutableArray *> *rows = [NSMutableArray array];
  double w[64] = { 0 };
  n = MIN(n, 64);
  for (int i = 0; i < n; i++) { [rows addObject:[NSMutableArray array]]; w[i] = -u * .2; }
  for (PPItem *p in items) {
    int b = 0;
    for (int i = 1; i < n; i++) if (w[i] < w[b] - 1) b = i;
    [rows[b] addObject:p]; w[b] += u * .2 + [self size:p unit:u].width;
  }
  double W = 0;
  for (int i = 0; i < n; i++) W = MAX(W, w[i]);
  for (int i = 0; i < n; i++) [self place:rows[i] x:x0 width:W y:y0 + i * [self rowHeight:u] unit:u spread:YES];
  return W;
}
- (double)arrange                                 // sets item frames, returns the content width
{
  const double W = self.bounds.size.width, H = self.bounds.size.height, top = 78, side = 44;
  const double avail = H - _stripH - top - 10, base = _thumb;
  for (PPItem *p in _data.items) p.on = NO;
  NSArray *a = [self chosen:YES], *b = [self chosen:NO];
  _sel = nil;
  if (_query.length) {
    PPItem *pa = a.firstObject, *pb = b.firstObject;
    int (^best)(PPItem *) = ^int(PPItem *p) { return p ? MAX(score(p, self.query.lowercaseString), score(p, self.latin)) : -1; };
    _sel = best(pb) > best(pa) ? pb : (pa ?: pb);
  }
  const int n = MAX(1, (int)floor((avail + base * .21) / [self rowHeight:base]));
  if ([_filter isEqual:@"all"] && !_query.length) {
    const double u = MIN(base * 1.25, base * (avail + base * .21) / (n * [self rowHeight:base])), rh = [self rowHeight:u];
    const double y0 = top + (avail - n * rh + u * .21) / 2;
    double x = side;
    const double wa = [self lanes:a x:x y:y0 rows:n unit:u];
    if (wa > 0) x += wa + 64;
    x += [self lanes:b x:x y:y0 rows:n unit:u];
    return x + side;
  }
  NSArray<PPItem *> *all = [a arrayByAddingObjectsFromArray:b];
  const double lineW = W * .9;
  for (double k = 1.7; k >= .999; k -= .05) {
    const double u = base * k, rh = [self rowHeight:u];
    NSMutableArray<NSMutableArray *> *rows = [NSMutableArray array]; double w = 0;
    for (PPItem *p in all) {
      const double pw = [self size:p unit:u].width;
      if (!rows.count || w + u * .2 + pw > lineW) { [rows addObject:[NSMutableArray array]]; w = -u * .2; }
      [rows.lastObject addObject:p]; w += u * .2 + pw;
    }
    if (rows.count * rh - u * .21 > avail) continue;
    const double y0 = top + (avail - rows.count * rh + u * .21) / 2;
    for (NSUInteger i = 0; i < rows.count; i++) [self place:rows[i] x:W * .05 width:lineW y:y0 + i * rh unit:u spread:i + 1 < rows.count];
    return W;
  }
  return side * 2 + [self lanes:all x:side y:top + (avail - n * [self rowHeight:base] + base * .21) / 2 rows:n unit:base];
}

- (void)build:(PPItem *)p                         // layers for one plugin
{
  if (p.tile) return;
  CALayer *t = [CALayer layer], *c = [CALayer layer];
  t.shadowOpacity = .55; t.shadowRadius = 9; t.shadowOffset = CGSizeMake(0, 5);
  c.masksToBounds = YES; c.cornerRadius = 6; c.cornerCurve = kCACornerCurveContinuous; c.borderWidth = .5; c.borderColor = gray(1, .16).CGColor;
  c.backgroundColor = [NSColor colorWithSRGBRed:.19 green:.205 blue:.235 alpha:1].CGColor;
  c.contentsGravity = kCAGravityResize; c.minificationFilter = kCAFilterTrilinear;
  [t addSublayer:c];
  p.tile = t; p.pic = c;
  CATextLayer *x = makeText(p.name, uiFont(13, NSFontWeightMedium), gray(1, .88), self.px);
  x.alignmentMode = kCAAlignmentCenter; x.wrapped = YES;
  p.text = x; [t addSublayer:x];
  if (p.fav) { p.star = [CALayer layer]; p.star.backgroundColor = NSColor.systemYellowColor.CGColor; p.star.cornerRadius = 4; [t addSublayer:p.star]; }
}
- (void)fit:(PPItem *)p size:(CGSize)s
{
  const CGRect b = CGRectMake(0, 0, s.width, s.height);
  p.tile.bounds = b; p.pic.frame = b;
  CGPathRef path = CGPathCreateWithRoundedRect(b, 6, 6, NULL);
  p.tile.shadowPath = path; CGPathRelease(path);
  const BOOL named = p.has && [_data num:@"names"];
  p.text.hidden = p.has && !named;
  if (named) { p.text.wrapped = NO; seat(p.text, CGRectMake(-10, s.height + 5, s.width + 20, 17)); }
  else {
    const BOOL two = sizeOf(p.name, uiFont(13, NSFontWeightMedium)).width > s.width - 16;
    const double h = MIN(s.height - 8, two ? 34 : 17);
    seat(p.text, CGRectMake(8, (s.height - h) / 2, s.width - 16, h), two && h > 24 ? 2 : 1);
  }
  p.star.frame = CGRectMake(s.width - 14, 6, 8, 8);
}
- (void)load:(PPItem *)p urgent:(BOOL)urgent
{
  if (!p.has || p.loaded) return;
  p.loaded = YES;
  __block BOOL later = NO;
  loadSmall(p, self.crop, urgent, ^(id img) {
    if (!img) { p.has = NO; p.text.hidden = NO; return; }
    if (later) smooth(.25, ^{ p.pic.contents = img; }); else quiet(^{ p.pic.contents = img; });
  });
  later = YES;
}
- (void)loadVisible
{
  const NSRect v = NSInsetRect(_scroll.contentView.bounds, -900, 0);
  for (PPItem *p in _data.items) if (p.on && !p.loaded && CGRectIntersectsRect(p.frame, v)) [self load:p urgent:YES];
}
- (void)layoutAll:(BOOL)animated keep:(BOOL)keep
{
  [_scroll stop]; _scrolling = NO;
  [self endHover];
  const NSRect b = self.bounds;
  const double before = _scroll.contentView.bounds.origin.x;
  _stripH = [_strip build:b.size.width animated:animated];
  _strip.frame = NSMakeRect(0, b.size.height - _stripH, b.size.width, _stripH);
  const double width = MAX(b.size.width, [self arrange]);
  const double x = keep ? MAX(0, MIN(width - b.size.width, before)) : 0;
  _busy = YES;
  quiet(^{
    [self.doc setFrameSize:NSMakeSize(width, b.size.height)];
    self.doc.stage.frame = CGRectMake(0, 0, width, b.size.height);
    [self.scroll.contentView setBoundsOrigin:NSMakePoint(x, 0)];
    [self.scroll reflectScrolledClipView:self.scroll.contentView];
  });
  const double shift = x - before;                // keeps moving tiles where the eye last saw them
  const CGRect near = CGRectInset(CGRectMake(x, 0, b.size.width, b.size.height), -500, -50);
  for (PPItem *p in _data.items) {
    if (p.on) {
      const BOOL fresh = !p.tile || !p.tile.superlayer;
      [self build:p];
      const CGPoint c = CGPointMake(CGRectGetMidX(p.frame), CGRectGetMidY(p.frame));
      const CGRect from = CGRectMake(p.tile.position.x + shift - 200, p.tile.position.y, 1, 1);
      const BOOL seen = CGRectIntersectsRect(p.frame, near) || (!fresh && CGRectIntersectsRect(from, near));
      if (animated && seen && !fresh) {
        const CGSize old = p.tile.bounds.size;
        CALayer *now = p.tile.presentationLayer ?: p.tile;
        const CGPoint at = CGPointMake(now.position.x + shift, now.position.y);
        quiet(^{
          [p.tile removeAllAnimations];
          [self fit:p size:p.frame.size];
          p.tile.position = at; p.tile.opacity = 1;
          p.tile.transform = CATransform3DMakeScale(old.width / p.frame.size.width, old.height / p.frame.size.height, 1);
        });
        spring(p.tile, @"position", [NSValue valueWithPoint:c], 190);
        spring(p.tile, @"transform", [NSValue valueWithCATransform3D:CATransform3DIdentity], 190);
      } else {
        quiet(^{
          [p.tile removeAllAnimations];
          [self fit:p size:p.frame.size];
          p.tile.position = c; p.tile.transform = CATransform3DIdentity; p.tile.opacity = 1; p.tile.zPosition = 0;
          if (fresh) [self.doc.stage addSublayer:p.tile];
        });
        if (animated && seen) {
          CABasicAnimation *f = [CABasicAnimation animationWithKeyPath:@"opacity"]; f.fromValue = @0; f.duration = .3; [p.tile addAnimation:f forKey:@"in"];
          CASpringAnimation *g = [CASpringAnimation animationWithKeyPath:@"transform.scale"]; g.fromValue = @.8; g.toValue = @1; g.stiffness = 190; g.damping = 27.6; g.duration = g.settlingDuration; [p.tile addAnimation:g forKey:@"grow"];
        }
      }
    } else if (p.tile.superlayer) {
      CALayer *t = p.tile;
      if (animated) {
        quiet(^{ CALayer *now = t.presentationLayer ?: t; const CGPoint at = CGPointMake(now.position.x + shift, now.position.y); [t removeAllAnimations]; t.position = at; });
        [CATransaction begin]; [CATransaction setAnimationDuration:.2]; [CATransaction setAnimationTimingFunction:easeOut()];
        [CATransaction setCompletionBlock:^{ if (!p.on) [t removeFromSuperlayer]; }];
        t.opacity = 0; t.transform = CATransform3DMakeScale(.85, .85, 1);
        [CATransaction commit];
      } else quiet(^{ [t removeFromSuperlayer]; });
    }
  }
  _busy = NO;
  [self loadVisible];
  for (PPItem *p in _data.items) if (p.on) [self load:p urgent:NO];
  if (_sel) [self lift:_sel big:NO];
  [self texts];
}

// ---------------------------------------------------------------- hover
- (void)lift:(PPItem *)p big:(BOOL)big
{
  _hover = p;
  const CGRect f = p.frame; CGRect v = _scroll.contentView.bounds;
  if (_scroll.springing) v.origin.x = _scroll.target;
  double z = 1.08;
  if (big && p.has) z = MIN(MAX(1.5, MIN(3.2, _thumb * 3.2 / f.size.width)), MIN(.6 * v.size.height, v.size.height - _stripH - 80) / f.size.height);
  z = MAX(1.04, z);
  const double w = f.size.width * z, h = f.size.height * z;
  double cx = CGRectGetMidX(f), cy = CGRectGetMidY(f);
  cx = MAX(v.origin.x + w / 2 + 12, MIN(v.origin.x + v.size.width - w / 2 - 12, cx));
  cy = MAX(h / 2 + 12, MIN(v.size.height - _stripH - h / 2 - (big ? 56 : -20), cy));
  quiet(^{ p.tile.zPosition = 100; });
  spring(p.tile, @"position", [NSValue valueWithPoint:NSMakePoint(cx, cy)], 420);
  spring(p.tile, @"transform", [NSValue valueWithCATransform3D:CATransform3DMakeScale(z, z, 1)], 420);
  smooth(.18, ^{
    p.pic.borderColor = NSColor.controlAccentColor.CGColor; p.pic.borderWidth = 3 / z;
    p.tile.shadowOpacity = .8; p.tile.shadowRadius = 14;
  });
  if (big && p.has) {                             // full resolution while enlarged
    NSString *key = [keyOf(p, self.crop) stringByAppendingString:@"#L"];
    id have = [g_large objectForKey:key];
    if (have) quiet(^{ p.pic.contents = have; });
    else {
      NSString *path = p.big; const double cf = cropOf(p, self.crop);
      __weak PPRoot *me = self;
      dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
        id img = CFBridgingRelease(decode(path, 1000, cf));
        dispatch_async(dispatch_get_main_queue(), ^{
          if (!img) return;
          [g_large setObject:img forKey:key];
          if (me.hover == p) quiet(^{ p.pic.contents = img; });
        });
      });
    }
  }
  // name tag
  NSString *cats = [p.cats componentsJoinedByString:@", "];
  NSString *info = p.vendor.length ? [NSString stringWithFormat:@"%@  ·  %@", p.vendor, cats] : cats;
  const double tw = MIN(v.size.width * .6, MAX(sizeOf(p.name, uiFont(15, NSFontWeightSemibold)).width, sizeOf(info, uiFont(12, NSFontWeightRegular)).width) + 28);
  const double tx = MAX(8, MIN(v.size.width - tw - 8, cx - v.origin.x - tw / 2)), ty = cy + h / 2 + 12;
  const BOOL shown = _plate.opacity > 0;
  quiet(^{
    self.tagName.string = p.name; self.tagInfo.string = info;
    seat(self.tagName, CGRectMake(14, 6, tw - 26, 19)); seat(self.tagInfo, CGRectMake(14, 26, tw - 26, 16));
    self.plate.frame = CGRectMake(tx, shown ? ty : ty - 8, tw, 49);
  });
  smooth(.22, ^{ self.plate.frame = CGRectMake(tx, ty, tw, 49); self.plate.opacity = 1; });
  [_strip paint];
}
- (void)endHover
{
  PPItem *p = _hover;
  if (!p) return;
  _hover = nil;
  if (p.on) {
    spring(p.tile, @"position", [NSValue valueWithPoint:NSMakePoint(CGRectGetMidX(p.frame), CGRectGetMidY(p.frame))], 380);
    spring(p.tile, @"transform", [NSValue valueWithCATransform3D:CATransform3DIdentity], 380);
  }
  quiet(^{ p.tile.zPosition = 50; });
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (self.hover != p) quiet(^{ p.tile.zPosition = 0; }); });
  id small = g_images[keyOf(p, self.crop)];
  smooth(.2, ^{
    if (small && p.has) p.pic.contents = small;
    p.pic.borderColor = gray(1, .16).CGColor; p.pic.borderWidth = .5; p.tile.shadowOpacity = .55; p.tile.shadowRadius = 9; self.plate.opacity = 0;
  });
  [_strip paint];
}
- (PPItem *)itemAt:(NSPoint)p                     // in document coordinates
{
  for (PPItem *i in _data.items) if (i.on && CGRectContainsPoint(CGRectInset(i.frame, -5, -5), p)) return i;
  return nil;
}
- (BOOL)overSwap:(NSPoint)r
{
  if (![_swap.string length]) return NO;
  const double w = sizeOf(_swap.string, uiFont(13, NSFontWeightRegular)).width;
  return CGRectContainsPoint(CGRectMake(CGRectGetMaxX(_swap.frame) - w - 8, _swap.frame.origin.y - 8, w + 16, 34), r);
}
- (void)hoverAt:(NSPoint)w
{
  if (_scrolling || _pressed || _dragged || _closing || _popup) return;
  const NSPoint r = [self convertPoint:w fromView:nil];
  NSString *hot = [_strip at:[_strip convertPoint:w fromView:nil]];
  if (hot != _strip.hot && ![hot isEqual:_strip.hot]) { _strip.hot = hot; [_strip paint]; }
  const BOOL g = CGRectContainsPoint(CGRectInset(_gear.frame, -8, -8), r), c = CGRectContainsPoint(CGRectInset(_scan.frame, -8, -8), r), o = [self overSwap:r];
  smooth(.15, ^{ self.swap.foregroundColor = gray(1, o ? 1 : .65).CGColor; self.gear.foregroundColor = gray(1, g ? 1 : .65).CGColor; self.scan.foregroundColor = gray(1, c ? 1 : .65).CGColor; });
  PPItem *p = hot || r.y < 70 ? nil : [self itemAt:[_doc convertPoint:w fromView:nil]];
  if (p == _hover) return;
  if (!p && _hover == _sel && _sel) return;       // the best match stays marked until another plugin is pointed at
  [self endHover];
  if (p) [self lift:p big:YES]; else if (_sel) [self lift:_sel big:NO];
}
- (void)mouseMoved:(NSEvent *)e { [self hoverAt:e.locationInWindow]; }
- (void)mouseExited:(NSEvent *)e { if (!_pressed && !_dragged) [self endHover]; }
- (void)scrollBegan { _scrolling = YES; [self endHover]; }
- (void)scrollEnded { _scrolling = NO; [self loadVisible]; if (_hover) return; [self hoverAt:self.window.mouseLocationOutsideOfEventStream]; }
- (void)moved
{
  if (_busy) return;
  if (_hover && _hover != _sel) [self endHover];
  [self loadVisible];
}

// ---------------------------------------------------------------- mouse
- (void)scrollWheel:(NSEvent *)e { [_scroll scrollWheel:e]; }
- (void)magnifyWithEvent:(NSEvent *)e             // pinch: larger or smaller thumbnails
{
  if (e.phase == NSEventPhaseBegan) _pinch = 1;
  _pinch *= 1 + e.magnification;
  const double t = MAX(60, MIN(240, _thumb * _pinch));
  if (fabs(t - _thumb) > _thumb * .06) { _thumb = t; _pinch = 1; [self layoutAll:YES keep:YES]; }
  if (e.phase == NSEventPhaseEnded) emit(@"thumb\t%.0f", _thumb);
}
- (void)tileDown:(NSEvent *)e
{
  const NSPoint r = [self convertPoint:e.locationInWindow fromView:nil];
  if (CGRectContainsPoint(CGRectInset(_gear.frame, -8, -8), r)) { emit(@"settings"); return; }
  if ([self overSwap:r]) { emit(@"switch"); return; }
  if ([_scan.string length] && CGRectContainsPoint(CGRectInset(_scan.frame, -8, -8), r)) { emit(@"scan"); return; }
  _downAt = e.locationInWindow;
  _pressed = [self itemAt:[_doc convertPoint:e.locationInWindow fromView:nil]];
  if (!_pressed) return;
  if (_hover != _pressed) { [self endHover]; [self lift:_pressed big:YES]; }
  smooth(.12, ^{ self.pressed.pic.opacity = .8; });
}
- (void)tileUp:(NSEvent *)e
{
  PPItem *p = _pressed; _pressed = nil;
  if (_dragged) { [self dropped]; return; }
  if (p) {
    smooth(.15, ^{ p.pic.opacity = 1; });
    if (hypot(e.locationInWindow.x - _downAt.x, e.locationInWindow.y - _downAt.y) < 6) emit(@"add\t%@\t%d", p.uid, (e.modifierFlags & NSEventModifierFlagShift) != 0);
  } else if (hypot(e.locationInWindow.x - _downAt.x, e.locationInWindow.y - _downAt.y) < 6 && ![self itemAt:[_doc convertPoint:e.locationInWindow fromView:nil]]) emit(@"close");
}
- (void)tileDrag:(NSEvent *)e
{
  if (_dragged) { [self moveGhost]; return; }
  if (!_pressed || hypot(e.locationInWindow.x - _downAt.x, e.locationInWindow.y - _downAt.y) < 6) return;
  _dragged = _pressed;
  const NSSize s = NSMakeSize(150, round(MIN(150, 150 / [_dragged aspect:self.crop])));
  _ghost = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, s.width + 40, s.height + 60) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
  _ghost.releasedWhenClosed = NO; _ghost.opaque = NO; _ghost.backgroundColor = NSColor.clearColor; _ghost.ignoresMouseEvents = YES; _ghost.level = NSPopUpMenuWindowLevel; _ghost.hasShadow = NO;
  PPGlass *v = [[PPGlass alloc] initWithFrame:_ghost.contentView.bounds]; _ghost.contentView = v;
  CALayer *t = [CALayer layer], *c = [CALayer layer];
  t.frame = CGRectMake(20, 10, s.width, s.height); t.shadowOpacity = .6; t.shadowRadius = 10; t.shadowOffset = CGSizeMake(0, 6);
  c.frame = t.bounds; c.cornerRadius = 6; c.masksToBounds = YES; c.contents = g_images[keyOf(_dragged, self.crop)]; c.backgroundColor = gray(.2, 1).CGColor;
  [t addSublayer:c]; [v.stage addSublayer:t];
  _ghostText = makeText(_dragged.name, uiFont(13, NSFontWeightSemibold), gray(1, 1), self.px);
  _ghostText.alignmentMode = kCAAlignmentCenter; seat(_ghostText, CGRectMake(0, s.height + 20, s.width + 40, 18));
  _ghostText.shadowOpacity = 1; _ghostText.shadowRadius = 3; _ghostText.shadowOffset = CGSizeZero;
  [v.stage addSublayer:_ghostText];
  [self moveGhost];
  [_ghost orderFront:nil];
  NSWindow *w = self.window;
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext *k) { k.duration = .16; w.animator.alphaValue = 0; }
    completionHandler:^{ if (self.dragged) [w setFrame:NSMakeRect(w.frame.origin.x, w.frame.origin.y, 1, 1) display:NO]; }];  // out of the way, still receiving the drag
  emit(@"drag\t%@", _dragged.uid);
}
- (void)moveGhost { const NSPoint m = NSEvent.mouseLocation; [_ghost setFrameOrigin:NSMakePoint(m.x - _ghost.frame.size.width / 2, m.y - _ghost.frame.size.height - 6)]; }
- (void)dropped
{
  const NSPoint m = NSEvent.mouseLocation;
  emit(@"drop\t%@\t%d\t%d", _dragged.uid, (int)m.x, (int)m.y);
  _dragged = nil;
  NSWindow *g = _ghost; _ghost = nil;
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext *k) { k.duration = .15; g.animator.alphaValue = 0; } completionHandler:^{ [g orderOut:nil]; }];
}
- (void)tileMenu:(NSEvent *)e
{
  PPItem *p = [self itemAt:[_doc convertPoint:e.locationInWindow fromView:nil]];
  if (!p) return;
  if (_hover != p) { [self endHover]; [self lift:p big:YES]; }
  _menuItem = p;
  NSMenu *m = [[NSMenu alloc] initWithTitle:@""]; m.autoenablesItems = NO; m.delegate = self;
  NSMenuItem *(^put)(NSMenu *, NSString *, NSString *) = ^NSMenuItem *(NSMenu *to, NSString *title, NSString *ev) {
    NSMenuItem *i = [[NSMenuItem alloc] initWithTitle:title action:@selector(menuPick:) keyEquivalent:@""];
    i.target = self; i.representedObject = ev; [to addItem:i]; return i;
  };
  put(m, @"Add to Selected Track", @"add"); put(m, @"Add on a New Track", @"addnew");
  [m addItem:NSMenuItem.separatorItem];
  put(m, @"Favorite", @"fav").state = p.fav ? NSControlStateValueOn : NSControlStateValueOff;
  NSMenuItem *ci = [[NSMenuItem alloc] initWithTitle:@"Category" action:nil keyEquivalent:@""];
  NSMenu *cm = [[NSMenu alloc] initWithTitle:@""]; cm.autoenablesItems = NO; ci.submenu = cm; [m addItem:ci];
  for (NSString *c in (p.inst ? _data.allInst : _data.allFx)) put(cm, c, [@"cat\t" stringByAppendingString:c]).state = [p.cats containsObject:c] ? NSControlStateValueOn : NSControlStateValueOff;
  [cm addItem:NSMenuItem.separatorItem];
  put(cm, @"Custom…", @"custom"); put(cm, @"Detect Automatically", @"auto");
  [m addItem:NSMenuItem.separatorItem];
  put(m, @"Update Preview…", @"retake"); put(m, @"Choose Picture…", @"picture");
  if (p.has) put(m, @"Delete Preview", @"delprev");
  put(m, p.hidden ? @"Unhide" : @"Hide", @"hide");
  _popup = m;
  [NSMenu popUpContextMenu:m withEvent:e forView:_doc];
  _popup = nil;
}
- (void)menuPick:(NSMenuItem *)i
{
  NSString *ev = i.representedObject; NSArray *f = [ev componentsSeparatedByString:@"\t"];
  if ([f[0] isEqual:@"add"]) emit(@"add\t%@\t0", _menuItem.uid);
  else if ([f[0] isEqual:@"retake"] || [f[0] isEqual:@"custom"] || [f[0] isEqual:@"picture"]) emit(@"%@\t%@\t%@\t%.0f\t%@", f[0], _menuItem.uid, _filter, _scroll.contentView.bounds.origin.x, _query);
  else if (f.count > 1) emit(@"%@\t%@\t%@", f[0], _menuItem.uid, f[1]);
  else emit(@"%@\t%@", f[0], _menuItem.uid);
}
- (void)choose:(NSString *)cat
{
  if ([cat isEqual:_filter] && !_query.length && ![cat isEqual:@"all"]) cat = _data.home;
  _filter = cat; _query = @""; _latin = @"";
  [self layoutAll:YES keep:NO];
}
- (void)lostKey
{
  if (_closing || _dragged || _popup) return;
  if (CACurrentMediaTime() - _born < .5 && NSApp.isActive) {   // an FX window took the keyboard back while the overlay was opening
    dispatch_async(dispatch_get_main_queue(), ^{ if (!self.closing) [self.window makeKeyWindow]; });
    return;
  }
  if (![_data num:@"blur"]) return;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (!self.closing && !self.window.isKeyWindow && !self.popup && !self.dragged) emit(@"close"); });
}

// ---------------------------------------------------------------- keyboard
- (void)type:(NSString *)q { _query = q; _latin = latinKeys(q.lowercaseString); [self layoutAll:YES keep:NO]; }
- (void)step:(int)dx :(int)dy
{
  PPItem *cur = _hover ?: _sel, *best = nil; double bd = 0;
  const NSRect v = _scroll.contentView.bounds;
  if (!cur) { for (PPItem *p in _data.items) if (p.on && CGRectIntersectsRect(p.frame, v) && (!best || p.frame.origin.x + p.frame.origin.y * 2 < best.frame.origin.x + best.frame.origin.y * 2)) best = p; }
  else for (PPItem *p in _data.items) if (p.on && p != cur) {
    const double ox = CGRectGetMidX(p.frame) - CGRectGetMidX(cur.frame), oy = CGRectGetMidY(p.frame) - CGRectGetMidY(cur.frame);
    const double along = ox * dx + oy * dy, across = fabs(ox * dy) + fabs(oy * dx);
    if (along <= 2 || (dx && across > cur.frame.size.height * .6 + 10)) continue;
    const double d = along + across * 2.5;
    if (!best || d < bd) { best = p; bd = d; }
  }
  if (!best) return;
  [self endHover];
  const double m = 160, x0 = v.origin.x, x = MAX(0, MIN(_doc.frame.size.width - v.size.width, CGRectGetMinX(best.frame) < x0 + m ? CGRectGetMinX(best.frame) - m : CGRectGetMaxX(best.frame) > x0 + v.size.width - m ? CGRectGetMaxX(best.frame) + m - v.size.width : x0));
  // keeps the highlighted plugin raised while the view follows it
  if (x != x0) [_scroll glideTo:x];
  _sel = best; [self lift:best big:YES];
}
- (void)keyDown:(NSEvent *)e
{
  NSString *c = e.characters;
  const NSEventModifierFlags f = e.modifierFlags;
  const unichar k = c.length ? [c characterAtIndex:0] : 0;
  const double page = _scroll.contentView.bounds.size.width * .85, x = _scroll.contentView.bounds.origin.x, maxX = MAX(0, _doc.frame.size.width - _scroll.contentView.bounds.size.width);
  switch (k) {
    case 27: if (_query.length) [self type:@""]; else if (![_filter isEqual:_data.home]) [self choose:_data.home]; else emit(@"close"); return;
    case 13: case 3: { PPItem *p = _hover ?: _sel; if (p) emit(@"add\t%@\t%d", p.uid, (f & NSEventModifierFlagShift) != 0); return; }
    case 127: if (_query.length) [self type:f & (NSEventModifierFlagCommand | NSEventModifierFlagOption) ? @"" : [_query substringToIndex:[_query rangeOfComposedCharacterSequenceAtIndex:_query.length - 1].location]]; return;
    case NSLeftArrowFunctionKey: [self step:-1 :0]; return;
    case NSRightArrowFunctionKey: [self step:1 :0]; return;
    case NSUpArrowFunctionKey: [self step:0 :-1]; return;
    case NSDownArrowFunctionKey: [self step:0 :1]; return;
    case NSPageUpFunctionKey: [_scroll glideTo:MAX(0, x - page)]; return;
    case NSPageDownFunctionKey: [_scroll glideTo:MIN(maxX, x + page)]; return;
    case NSHomeFunctionKey: [_scroll glideTo:0]; return;
    case NSEndFunctionKey: [_scroll glideTo:maxX]; return;
  }
  if (f & (NSEventModifierFlagCommand | NSEventModifierFlagControl)) { emit(@"key\t%d", (int)k); return; }
  if (k >= 32 && k < 0xF700) [self type:[_query stringByAppendingString:c]];
}
- (BOOL)performKeyEquivalent:(NSEvent *)e
{
  if ((e.modifierFlags & NSEventModifierFlagCommand) && [e.charactersIgnoringModifiers isEqual:@"w"]) { emit(@"close"); return YES; }
  return NO;
}
@end

// ------------------------------------------------------------------ the C interface
static NSString *str(const char *s) { return [NSString stringWithUTF8String:s ?: ""] ?: @""; }

// Height of a line as REAPER's script windows count it (SWELL): from the table for Windows, when the font has one
static double lineOf(NSFont *f)
{
  double h = 0;
  CFDataRef t = CTFontCopyTable((__bridge CTFontRef)f, kCTFontTableOS2, kCTFontTableOptionNoOptions);
  if (t) {
    const UInt8 *b = CFDataGetBytePtr(t); const double em = CTFontGetUnitsPerEm((__bridge CTFontRef)f);
    if (CFDataGetLength(t) >= 78 && em > 0) h = ((b[74] << 8 | b[75]) + (b[76] << 8 | b[77])) / em;
    CFRelease(t);
  }
  return h > 1 ? h : (f.ascender - f.descender) / f.pointSize;
}
const char *PPFonts(const char *family)
{
  static std::string out; out.clear();
  NSFontManager *m = NSFontManager.sharedFontManager;
  if (family && *family) {
    NSFont *f = [m fontWithFamily:str(family) traits:0 weight:5 size:100], *b = f ? [m fontWithFamily:str(family) traits:NSBoldFontMask weight:9 size:100] ?: f : nil;
    if (f) out = [NSString stringWithFormat:@"%.3f\t%@\t%@", lineOf(f), f.fontName, b.fontName].UTF8String;
    return out.c_str();
  }
  for (NSString *n in [m.availableFontFamilies sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)]) {
    if (!n.length || [n hasPrefix:@"."]) continue;
    NSCharacterSet *c = [m fontWithFamily:n traits:0 weight:5 size:12].coveredCharacterSet;      // not the ones with symbols only
    if (c && ![c characterIsMember:'a']) continue;
    if (!out.empty()) out += "\n";
    out += n.UTF8String;
  }
  return out.c_str();
}

void PPViewInit(void *main)
{
  id o = (__bridge id)main;
  if ([o isKindOfClass:NSWindow.class]) g_main = o; else if ([o isKindOfClass:NSView.class]) g_main = [(NSView *)o window];
}
void PPViewPreload(const char *file)
{
  PPData *d = [PPData read:str(file)];
  for (PPItem *p in d.items) if (p.has && !p.hidden) loadSmall(p, [d num:@"crop"], NO, nil);
}
bool PPViewOpen(const char *file)
{
  if (g_win && !g_root.closing) return true;
  PPData *d = [PPData read:str(file)];
  NSWindow *host = g_main ?: NSApp.mainWindow;
  if (!d || !host) return false;
  g_face = d.opt[@"font"];
  g_events.clear();
  if (g_win) { [g_win orderOut:nil]; g_win = nil; g_root = nil; }
  PPWindow *w = [[PPWindow alloc] initWithContentRect:host.frame styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
  w.releasedWhenClosed = NO; w.opaque = NO; w.backgroundColor = NSColor.clearColor; w.hasShadow = NO; w.title = @"Plugin Picker";
  w.animationBehavior = NSWindowAnimationBehaviorNone; w.acceptsMouseMovedEvents = YES;
  NSInteger top = MAX(host.level, NSFloatingWindowLevel);
  for (NSWindow *o in NSApp.windows) if (o.isVisible && o.level < NSPopUpMenuWindowLevel - 1) top = MAX(top, o.level);      // also above pinned FX windows
  w.level = top + 1;
  w.collectionBehavior = NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorMoveToActiveSpace;
  PPRoot *r = [[PPRoot alloc] initWithFrame:NSMakeRect(0, 0, host.frame.size.width, host.frame.size.height)];
  r.data = d; w.contentView = r;
  r.wantsLayer = YES;
  r.layer.backgroundColor = [NSColor colorWithSRGBRed:.06 green:.072 blue:.09 alpha:[d num:@"dim"] / 100].CGColor;
  r.layer.cornerRadius = 12; r.layer.masksToBounds = YES;        // follows the rounded corners of REAPER's window
  g_win = w; g_root = r; r.born = CACurrentMediaTime();
  [r setUp];
  r.targetText = d.opt[@"target"] ?: @""; [r quietTarget];
  [r layoutAll:NO keep:NO];
  const double off = [d num:@"offset"];
  if (off > 0) [r.scroll.contentView setBoundsOrigin:NSMakePoint(MIN(off, MAX(0, r.doc.frame.size.width - r.bounds.size.width)), 0)];
  w.alphaValue = 0;
  [w makeKeyAndOrderFront:nil];
  [w makeFirstResponder:r];
  // the plugins glide into place while the editor darkens
  const CGRect v = r.scroll.contentView.bounds;
  CATransform3D t = CATransform3DMakeTranslation(CGRectGetMidX(v), CGRectGetMidY(v), 0);
  const CGSize ds = r.doc.stage.bounds.size;
  t = CATransform3DMakeTranslation((CGRectGetMidX(v) - ds.width / 2) * (1 - 1.14), (CGRectGetMidY(v) - ds.height / 2) * (1 - 1.14), 0);
  t = CATransform3DConcat(CATransform3DMakeScale(1.14, 1.14, 1), t);
  CASpringAnimation *a = [CASpringAnimation animationWithKeyPath:@"transform"];
  a.fromValue = [NSValue valueWithCATransform3D:t]; a.toValue = [NSValue valueWithCATransform3D:CATransform3DIdentity];
  a.stiffness = 170; a.damping = 26; a.duration = a.settlingDuration;
  [r.doc.stage addAnimation:a forKey:@"open"];
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext *k) { k.duration = .22; k.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut]; w.animator.alphaValue = 1; } completionHandler:nil];
  return true;
}
void PPViewClose(bool animated)
{
  if (!g_win || g_root.closing) return;
  PPWindow *w = g_win; PPRoot *r = g_root;
  r.closing = YES;
  [w setIgnoresMouseEvents:YES];
  if (w.isKeyWindow) [g_main makeKeyWindow];
  void (^end)(void) = ^{ [w orderOut:nil]; if (g_win == w) { g_win = nil; g_root = nil; } };
  if (!animated) { end(); return; }
  const CGRect v = r.scroll.contentView.bounds; const CGSize ds = r.doc.stage.bounds.size;
  CATransform3D t = CATransform3DMakeTranslation((CGRectGetMidX(v) - ds.width / 2) * -.08, (CGRectGetMidY(v) - ds.height / 2) * -.08, 0);
  t = CATransform3DConcat(CATransform3DMakeScale(1.08, 1.08, 1), t);
  smooth(.2, ^{ r.doc.stage.transform = t; });
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext *k) { k.duration = .17; w.animator.alphaValue = 0; } completionHandler:end];
}
bool PPViewRefresh(const char *file)
{
  if (!g_root || g_root.closing) return false;
  PPData *d = [PPData read:str(file)];
  if (!d) return false;
  PPRoot *r = g_root;
  [r endHover];
  NSMutableDictionary<NSString *, PPItem *> *old = [NSMutableDictionary dictionary];
  for (PPItem *p in r.data.items) old[p.uid] = p;
  const double crop = r.crop;
  for (PPItem *p in d.items) {                    // unchanged plugins keep their layers and glide to the new place
    PPItem *o = old[p.uid];
    if (o && o.tile && o.has == p.has && o.fav == p.fav && [keyOf(o, crop) isEqual:keyOf(p, [d num:@"crop"])]) { p.tile = o.tile; p.pic = o.pic; p.text = o.text; p.star = o.star; p.loaded = o.loaded; o.tile = nil; }
  }
  for (PPItem *o in r.data.items) if (o.tile) quiet(^{ [o.tile removeFromSuperlayer]; });
  r.data = d;
  if (![d offers:r.filter]) r.filter = d.home;      // the category is gone
  [r texts];
  [r layoutAll:YES keep:YES];
  return true;
}
const char *PPViewEvent()
{
  static std::string s;
  if (g_events.empty()) return "";
  s = g_events.front(); g_events.pop_front();
  return s.c_str();
}
void PPViewSay(const char *t) { [g_root say:str(t) for:3.5]; }
void PPViewTarget(const char *t)
{
  if (!g_root || [g_root.targetText isEqual:str(t)]) return;
  g_root.targetText = str(t); [g_root quietTarget];
}
void PPViewDragLabel(const char *t) { NSString *s = str(t); if (g_root.ghostText && ![g_root.ghostText.string isEqual:s]) quiet(^{ g_root.ghostText.string = s; }); }

// ------------------------------------------------------------------ test support: drives the view and draws it into a file
@interface PPBench : NSObject @property int n; @property double last, worst, start, sum; @property NSString *result; @property id link; @end
@implementation PPBench
- (void)tick:(id)l
{
  const double now = CACurrentMediaTime();
  if (_n == 0) _start = now; else _worst = MAX(_worst, now - _last);
  _last = now;
  NSClipView *c = g_root.scroll.contentView;
  [c setBoundsOrigin:NSMakePoint(c.bounds.origin.x + 40, 0)];
  [g_root.scroll reflectScrolledClipView:c];
  if (++_n == 120) { [l invalidate]; _link = nil; _result = [NSString stringWithFormat:@"%.1f fps, worst %.1f ms", 119 / (now - _start), _worst * 1000]; }
}
@end
static PPBench *g_bench;
// ---------------------------------------------------------------- FX chain windows
#import <objc/runtime.h>
enum { kAdd = 1075, kRemove = 1058, kList = 1076 };             // REAPER's own control numbers in an FX chain
static PPHost g_host;
static int g_caught;
static bool g_alt;                                              // tests: as if Option was held

@interface PPChainButton : NSButton
@property (weak) NSView *remove, *list;
- (void)place;
@end
@implementation PPChainButton
- (NSInteger)tag { return 58211; }                              // nothing in REAPER uses this number
- (void)place
{
  const NSRect f = _remove.frame;
  const NSRect n = NSMakeRect(NSMaxX(f) + 4, f.origin.y, self.frame.size.width, f.size.height);
  if (!NSEqualRects(n, self.frame)) self.frame = n;
  const BOOL hide = _remove.hidden || (_list && NSMaxX(n) > NSMaxX(_list.frame) + 2);      // no room: the list was made very narrow
  if (hide != self.hidden) self.hidden = hide;
}
- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }
@end

// What REAPER's Add button did before it was given to the picker.
@interface PPAdd : NSObject
@property (weak) id target; @property SEL action; @property (copy) NSString *tip;
@end
@implementation PPAdd @end
static char kNative;

static BOOL isSwell(id o, const char *kind) { const char *n = object_getClassName(o), *p = strstr(n, "Swell_"); return p && (!kind || !strcmp(p + 6, kind)); }

// Calls f for every FX chain below v. Only REAPER's own containers are entered, never the views of a plugin.
static void eachChain(NSView *v, int depth, void (^f)(NSView *chain, NSButton *add, NSButton *remove))
{
  if (!v || v.hidden || depth > 8) return;
  NSButton *add = nil, *rem = nil;
  for (NSView *c in v.subviews) if (isSwell(c, "button")) { if (c.tag == kAdd) add = (NSButton *)c; else if (c.tag == kRemove) rem = (NSButton *)c; }
  if (add && rem) { f(v, add, rem); return; }
  for (NSView *c in v.subviews.copy) if (isSwell(c, "hwnd")) eachChain(c, depth + 1, f);
}
// The FX browser: search field, its menu, a tree and a list. Also found while hidden or docked.
static NSView *browserIn(NSView *v, int depth)
{
  if (!v || depth > 6 || !isSwell(v, "hwnd")) return nil;
  int parts = 0, lists = 0;
  for (NSView *c in v.subviews) { if ([c respondsToSelector:@selector(tag)] && (c.tag == 1138 || c.tag == 1139)) parts++; if ([c isKindOfClass:NSScrollView.class]) lists++; }
  if (parts == 2 && lists >= 2) return v;
  for (NSView *c in v.subviews) { NSView *b = browserIn(c, depth + 1); if (b) return b; }
  return nil;
}
void *PPFindBrowser()
{
  for (NSWindow *w in NSApp.windows) { NSView *b = browserIn(w.contentView, 0); if (b) return (__bridge void *)b; }
  return 0;
}
static NSString *chainTitle(NSView *chain)
{
  char t[1024] = "";
  if (chain.window.contentView == chain) return chain.window.title ?: @"";
  if (g_host.title) g_host.title((__bridge void *)chain, t, sizeof(t));
  return str(t);
}

// A press of the mouse on an FX button or an empty slot is remembered. When REAPER answers it with its FX browser, that is closed and the picker opens.
static std::string g_spot; static double g_spotAt;
static NSWindow *floatingBrowser() { NSView *b = (__bridge NSView *)PPFindBrowser(); return b && b.window.contentView == b && b.window.isVisible ? b.window : nil; }

@interface PPChains : NSObject @end
@implementation PPChains
- (void)press:(NSEvent *)e
{
  if (e.type == NSEventTypeLeftMouseUp) { g_spotAt = CACurrentMediaTime(); return; }
  g_spot = "";
  if (e.type != NSEventTypeLeftMouseDown || !e.window || e.window == g_win || !g_host.slots || !g_host.slots() || floatingBrowser()) return;
  if (e.modifierFlags & (NSEventModifierFlagOption | NSEventModifierFlagCommand | NSEventModifierFlagControl)) return;
  const NSPoint p = [e.window convertPointToScreen:e.locationInWindow];
  g_spot = g_host.spot((int)floor(p.x), (int)floor(p.y)); g_spotAt = CACurrentMediaTime();
}
- (void)front:(NSNotification *)n                               // a window has come to the front, nothing of it is on the screen yet
{
  if (g_spot.empty() || CACurrentMediaTime() - g_spotAt > .7) return;
  NSWindow *w = floatingBrowser(); if (!w) return;
  const std::string spot = g_spot; g_spot = "";
  w.alphaValue = 0;
  dispatch_async(dispatch_get_main_queue(), ^{
    if (g_host.cancel) g_host.cancel((__bridge void *)w.contentView);
    const bool gone = !w.isVisible;
    w.alphaValue = 1;
    if (gone) g_host.open(spot.c_str());                        // otherwise it stays, and is there to be used
  });
}
- (void)click:(PPChainButton *)b { if (g_host.open) g_host.open(chainTitle(b.superview).UTF8String); }
- (void)add:(NSButton *)b                                       // a click on Add in the "Replace Add" setting
{
  if (g_host.mode() == PP_REPLACE && !g_alt && !(NSApp.currentEvent.modifierFlags & NSEventModifierFlagOption)) { g_host.open(chainTitle(b.superview).UTF8String); return; }
  PPAdd *n = objc_getAssociatedObject(b, &kNative);
  if (n.target && n.action) [NSApp sendAction:n.action to:n.target from:b];
}
- (void)take:(NSButton *)b on:(BOOL)on
{
  PPAdd *n = objc_getAssociatedObject(b, &kNative);
  if (on && b.target != self) {
    if (!b.target || !b.action) return;                         // not the button we know: leave it alone
    n = [PPAdd new]; n.target = b.target; n.action = b.action; n.tip = b.toolTip;
    objc_setAssociatedObject(b, &kNative, n, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    b.target = self; b.action = @selector(add:); b.toolTip = @"Add a plugin with Plugin Picker. Option-click: REAPER's own browser";
  }
  else if (!on && n) {
    if (b.target == self) { b.target = n.target; b.action = n.action; b.toolTip = n.tip; }
    objc_setAssociatedObject(b, &kNative, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  }
}
- (void)soon { dispatch_async(dispatch_get_main_queue(), ^{ [self scan]; }); }
- (void)scan
{
  [self front:nil];                                             // the browser came without becoming the key window
  const int mode = g_host.mode ? g_host.mode() : PP_AFTER;
  for (NSWindow *w in NSApp.windows) {
    if (!w.isVisible || w == g_win) continue;
    eachChain(w.contentView, 0, ^(NSView *chain, NSButton *add, NSButton *rem) {
      [self take:add on:mode == PP_REPLACE];
      for (NSView *c in chain.subviews.copy) if ([c isKindOfClass:PPChainButton.class]) { if (mode == PP_AFTER) [(PPChainButton *)c place]; else [c removeFromSuperview]; return; }
      if (mode != PP_AFTER) return;
      PPChainButton *b = [[PPChainButton alloc] initWithFrame:rem.frame];
      b.title = @"Picker"; b.toolTip = @"Add a plugin with Plugin Picker";
      b.buttonType = NSButtonTypeMomentaryPushIn; b.bezelStyle = rem.bezelStyle; b.controlSize = rem.controlSize; b.font = rem.font; b.bordered = rem.bordered;
      b.refusesFirstResponder = YES;
      b.target = self; b.action = @selector(click:);
      b.remove = rem; for (NSView *c in chain.subviews) if ([c isKindOfClass:NSScrollView.class] && ((NSScrollView *)c).documentView.tag == kList) b.list = c;
      const double pad = rem.frame.size.width - [rem.title sizeWithAttributes:@{ NSFontAttributeName: rem.font }].width;
      [b setFrameSize:NSMakeSize(ceil([b.title sizeWithAttributes:@{ NSFontAttributeName: b.font }].width + MAX(12, pad)), rem.frame.size.height)];
      [chain addSubview:b];
      rem.postsFrameChangedNotifications = YES;
      [NSNotificationCenter.defaultCenter addObserver:b selector:@selector(place) name:NSViewFrameDidChangeNotification object:rem];
      [b place];
    });
  }
}
// REAPER handles the shortcut itself unless a plugin's own view has the keyboard.
- (NSEvent *)key:(NSEvent *)e
{
  NSWindow *w = e.window ?: NSApp.keyWindow;
  id r = w.firstResponder;
  if (e.isARepeat || !w || w == g_win || !r || isSwell(r, NULL) || [r isKindOfClass:NSText.class] || w.attachedSheet || NSApp.modalWindow) return e;
  const unichar c = e.charactersIgnoringModifiers.length ? [e.charactersIgnoringModifiers characterAtIndex:0] : 0;
  const BOOL typing = !(e.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption)) && !(c >= NSF1FunctionKey && c <= NSF35FunctionKey);
  if (typing || !g_host.isShortcut || !g_host.isShortcut((__bridge void *)e)) return e;
  g_host.open(NULL); g_caught++;
  return nil;
}
@end
static PPChains *g_chains;

void PPChainInit(const PPHost *host)
{
  g_host = *host;
  if (g_chains) return;
  g_chains = [PPChains new];
  NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
  for (NSNotificationName n in @[ NSWindowDidBecomeKeyNotification, NSWindowDidBecomeMainNotification, NSWindowDidExposeNotification ]) { [nc addObserver:g_chains selector:@selector(front:) name:n object:nil]; [nc addObserver:g_chains selector:@selector(soon) name:n object:nil]; }
  [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown | NSEventMaskLeftMouseUp | NSEventMaskRightMouseDown handler:^NSEvent *(NSEvent *e) { [g_chains press:e]; return e; }];
  NSTimer *t = [NSTimer timerWithTimeInterval:.4 target:g_chains selector:@selector(scan) userInfo:nil repeats:YES];
  t.tolerance = .1;
  [NSRunLoop.mainRunLoop addTimer:t forMode:NSRunLoopCommonModes];
  [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *e) { return [g_chains key:e]; }];
}
int PPLatinKey(void *event)
{
  static const char us[] = "ASDFHGZXCV\0BQWERYT123465\0" "97\0" "80\0OU\0IP\0LJ\0K\0\0\0\0NM";
  const unsigned short k = ((__bridge NSEvent *)event).keyCode;
  return k < sizeof(us) - 1 ? us[k] : 0;
}
const char *PPChainFocused()
{
  static std::string out;
  out = "";
  NSWindow *w = NSApp.keyWindow;
  if (!w || w == g_win) return out.c_str();
  id r = w.firstResponder;
  eachChain(w.contentView, 0, ^(NSView *chain, NSButton *, NSButton *) {
    // docked chains share REAPER's main window: there the keyboard has to be inside the chain
    if (w.contentView == chain || ([r isKindOfClass:NSView.class] && [r isDescendantOf:chain])) out = chainTitle(chain).UTF8String;
  });
  return out.c_str();
}

const char *PPViewDebug(const char *cmd)
{
  static std::string out;
  out = "";
  NSArray<NSString *> *f = [str(cmd) componentsSeparatedByString:@"\t"];
  if ([f[0] isEqual:@"images"]) out = [NSString stringWithFormat:@"%d loaded, %d waiting", (int)g_images.count, (int)g_loading.count].UTF8String;
  else if ([f[0] isEqual:@"views"]) {             // the buttons and containers of every visible window
    NSMutableString *o = [NSMutableString string];
    __block void (^dump)(NSView *, int);
    void (^walk)(NSView *, int) = ^(NSView *v, int depth) {
      if (v.hidden || depth > 7) return;
      NSString *t = [v isKindOfClass:NSButton.class] ? ((NSButton *)v).title : [v isKindOfClass:NSTextField.class] ? ((NSTextField *)v).stringValue : @"";
      [o appendFormat:@"%*s%s tag=%ld '%@' %@ flipped=%d mask=%lu\n", depth * 2, "", object_getClassName(v), (long)v.tag, t, NSStringFromRect(v.frame), v.isFlipped, (unsigned long)v.autoresizingMask];
      if (v.subviews.count < 80) for (NSView *c in v.subviews) dump(c, depth + 1);
    };
    dump = walk;
    for (NSWindow *w in NSApp.orderedWindows) if (w.isVisible) { [o appendFormat:@"WINDOW %s '%@' id=%ld level=%ld key=%d first=%s %@\n", object_getClassName(w), w.title, (long)w.windowNumber, (long)w.level, w.isKeyWindow, object_getClassName(w.firstResponder), NSStringFromRect(w.frame)]; if (![w.title containsString:@"REAPER v"]) walk(w.contentView, 1); }
    dump = nil;
    out = o.UTF8String;
  }
  else if ([f[0] isEqual:@"chain"]) {             // chain<TAB>part of the title<TAB>click | focus | id: the button, the keyboard inside the plugin, the window number
    for (NSWindow *w in NSApp.windows) if (w.isVisible) eachChain(w.contentView, 0, ^(NSView *chain, NSButton *add, NSButton *rem) {
      if (![chainTitle(chain) containsString:f[1]]) return;
      PPChainButton *b = nil; for (NSView *c in chain.subviews) if ([c isKindOfClass:PPChainButton.class]) b = (PPChainButton *)c;
      out = [NSString stringWithFormat:@"'%@' button=%@ hidden=%d caught=%d remove=%@ level=%ld id=%ld", chainTitle(chain), b ? NSStringFromRect(b.frame) : @"none", b.hidden, g_caught, NSStringFromRect(rem.frame), (long)w.level, (long)w.windowNumber].UTF8String;
      out += [NSString stringWithFormat:@" add=%@/%@", object_getClass(add.target), NSStringFromSelector(add.action)].UTF8String;
      if ([f[2] isEqual:@"click"]) [b performClick:nil];
      if ([f[2] isEqual:@"add"]) [add performClick:nil];
      if ([f[2] isEqual:@"altadd"]) { g_alt = true; [add performClick:nil]; g_alt = false; }
      if ([f[2] isEqual:@"pin"]) w.level = NSFloatingWindowLevel + 5;
      if ([f[2] isEqual:@"focus"]) {
        NSMutableArray *q = [NSMutableArray arrayWithObject:chain];
        while (q.count) { NSView *v = q.firstObject; [q removeObjectAtIndex:0]; if ([NSStringFromClass(v.class) hasPrefix:@"JUCE"]) { [NSApp activateIgnoringOtherApps:YES]; [w makeKeyAndOrderFront:nil]; out += [w makeFirstResponder:v] ? " focused" : " refused"; break; } [q addObjectsFromArray:v.subviews]; }
      }
    });
  }
  else if ([f[0] isEqual:@"press"]) {             // press<TAB>character<TAB>key code<TAB>modifier flags: as if typed
    for (NSEventType t : { NSEventTypeKeyDown, NSEventTypeKeyUp })
      [NSApp postEvent:[NSEvent keyEventWithType:t location:NSZeroPoint modifierFlags:(NSEventModifierFlags)f[3].integerValue timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:NSApp.keyWindow.windowNumber context:nil characters:f[1] charactersIgnoringModifiers:f[1] isARepeat:NO keyCode:(unsigned short)f[2].intValue] atStart:NO];
    out = NSApp.keyWindow.title.UTF8String ?: "-";
  }
  if (!g_root) return out.c_str();
  if ([f[0] isEqual:@"key"]) [g_root step:f[1].intValue :f[2].intValue];
  else if ([f[0] isEqual:@"mouse"]) {             // real events: move | click | shiftclick | drag, on a plugin or a category
    NSPoint p = NSMakePoint(NAN, 0);
    for (PPItem *i in g_root.data.items) if (i.on && [i.name isEqual:f[2]]) { p = [g_root.doc convertPoint:NSMakePoint(CGRectGetMidX(i.frame), CGRectGetMidY(i.frame)) toView:nil]; break; }
    NSValue *v = g_root.strip.rects[f[2]];
    if (v) p = [g_root.strip convertPoint:NSMakePoint(NSMidX(v.rectValue), NSMidY(v.rectValue)) toView:nil];
    if ([f[2] isEqual:@"-"]) p = NSMakePoint(200, g_root.bounds.size.height - 50);
    if (isnan(p.x)) return "not found";
    void (^send)(NSEventType, NSPoint) = ^(NSEventType t, NSPoint q) {
      [g_win sendEvent:[NSEvent mouseEventWithType:t location:q modifierFlags:[f[1] isEqual:@"shiftclick"] ? NSEventModifierFlagShift : 0
        timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:g_win.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1]];
    };
    if ([f[1] isEqual:@"move"]) [g_root hoverAt:p];
    else if ([f[1] isEqual:@"up"]) send(NSEventTypeLeftMouseUp, p);
    else {
      send(NSEventTypeLeftMouseDown, p);
      if ([f[1] isEqual:@"drag"]) for (int i = 1; i < 6; i++) send(NSEventTypeLeftMouseDragged, NSMakePoint(p.x + i * 8, p.y));
      else send(NSEventTypeLeftMouseUp, p);
    }
    out = g_root.hover ? g_root.hover.name.UTF8String : "-";
  }
  else if ([f[0] isEqual:@"glide"]) [g_root.scroll glideTo:f[1].doubleValue];
  else if ([f[0] isEqual:@"filter"]) [g_root choose:f[1]];
  else if ([f[0] isEqual:@"search"]) [g_root type:f[1]];
  else if ([f[0] isEqual:@"hover"]) { for (PPItem *p in g_root.data.items) if ([p.name isEqual:f[1]]) { [g_root endHover]; [g_root lift:p big:YES]; } }
  else if ([f[0] isEqual:@"state"]) out = [NSString stringWithFormat:@"key=%d doc=%.0f x=%.0f win=%@ layers=%d first=%@ id=%d", g_win.isKeyWindow, g_root.doc.frame.size.width, g_root.scroll.contentView.bounds.origin.x, NSStringFromRect(g_win.frame), (int)g_root.doc.stage.sublayers.count, NSStringFromClass(g_win.firstResponder.class), (int)g_win.windowNumber].UTF8String;
  else if ([f[0] isEqual:@"scroll"]) { // a synthetic trackpad gesture, sideways or up/down
    const double dx = f[1].doubleValue, dy = f[2].doubleValue; const int momentum = f.count > 3 ? f[3].intValue : 0;
    for (int i = 0; i < 12 + momentum; i++) {
      const double k = i < 12 ? 1 : 1. - (double)(i - 11) / momentum;
      CGEventRef e = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitPixel, 2, (int32_t)(dy * k), (int32_t)(dx * k));
      CGEventSetIntegerValueField(e, kCGScrollWheelEventIsContinuous, 1);
      if (i < 12) CGEventSetIntegerValueField(e, (CGEventField)99, i == 0 ? 1 : i == 11 ? 4 : 2);              // fingers: began, changed, ended
      else CGEventSetIntegerValueField(e, (CGEventField)123, i == 12 ? 1 : i == 11 + momentum ? 3 : 2);       // momentum
      [g_root.scroll scrollWheel:[NSEvent eventWithCGEvent:e]]; CFRelease(e);
    }
    out = [NSString stringWithFormat:@"x=%.0f", g_root.scroll.contentView.bounds.origin.x].UTF8String;
  }
  else if ([f[0] isEqual:@"bench"]) {
    if (@available(macOS 14.0, *)) if (!g_bench) { g_bench = [PPBench new]; CADisplayLink *l = [g_root displayLinkWithTarget:g_bench selector:@selector(tick:)]; g_bench.link = l; [l addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes]; }
    if (g_bench.result) { out = g_bench.result.UTF8String; g_bench = nil; }
  }
  else if ([f[0] isEqual:@"draw"]) {              // our own layers only, nothing from the screen
    const NSSize s = g_root.bounds.size;
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef c = CGBitmapContextCreate(NULL, s.width, s.height, 8, 0, cs, kCGImageAlphaPremultipliedLast); CGColorSpaceRelease(cs);
    CGContextSetRGBFillColor(c, .2, .2, .2, 1); CGContextFillRect(c, CGRectMake(0, 0, s.width, s.height));
    [g_root.layer.presentationLayer ?: g_root.layer renderInContext:c];
    CGImageRef img = CGBitmapContextCreateImage(c); CGContextRelease(c);
    CGImageDestinationRef d = CGImageDestinationCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:f[1]], CFSTR("public.png"), 1, NULL);
    if (d) { CGImageDestinationAddImage(d, img, NULL); CGImageDestinationFinalize(d); CFRelease(d); }
    CGImageRelease(img);
  }
  return out.c_str();
}

// Previews are taken by capture.sh on macOS.
const char *PPCapture(void *, const char *, const char *) { return "fail"; }
const char *PPCaptureBridged(const char *, int, const char *, const char *) { return "nowindow"; }
const char *PPSetPicture(const char *file, const char *big, const char *small)
{
  static char out[64];
  @autoreleasepool {
    CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:@(file)], NULL);
    if (!src) return "fail";
    NSDictionary *info = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(src, 0, NULL));
    CFRelease(src);
    const double w = [info[(id)kCGImagePropertyPixelWidth] doubleValue], h = [info[(id)kCGImagePropertyPixelHeight] doubleValue];
    if (w < 8 || h < 8) return "fail";
    int iw = 0, ih = 0;
    const char *path[] = { small, big };
    for (int i = 0; i < 2; i++) {
      const double k = MIN(1, (i ? 1000 : 380) / w);
      CGImageRef img = decode(@(file), (int)ceil(MAX(w, h) * k), 0);
      if (!img) return "fail";
      iw = (int)CGImageGetWidth(img); ih = (int)CGImageGetHeight(img);
      // on dark grey, for pictures with transparent parts
      CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
      CGContextRef c = CGBitmapContextCreate(NULL, iw, ih, 8, 0, cs, kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little);
      CGColorSpaceRelease(cs);
      if (!c) { CGImageRelease(img); return "fail"; }
      CGContextSetRGBFillColor(c, .16, .16, .16, 1); CGContextFillRect(c, CGRectMake(0, 0, iw, ih));
      CGContextDrawImage(c, CGRectMake(0, 0, iw, ih), img); CGImageRelease(img);
      CGImageRef flat = CGBitmapContextCreateImage(c); CGContextRelease(c);
      CGImageDestinationRef d = CGImageDestinationCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:@(path[i])], CFSTR("public.png"), 1, NULL);
      bool ok = false;
      if (d) { CGImageDestinationAddImage(d, flat, NULL); ok = CGImageDestinationFinalize(d); CFRelease(d); }
      CGImageRelease(flat);
      if (!ok) return "fail";
    }
    snprintf(out, sizeof(out), "ok %d %d", iw, ih);
  }
  return out;
}
double PPViewScale() { return 1; }
void PPViewQuit() {}
