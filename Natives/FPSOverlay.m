#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <os/lock.h>
#include <mach/mach_time.h>
#import "FPSOverlay.h"

// Every frame the game's renderer (ANGLE/Metal, used by all renderers here) asks its CAMetalLayer for a
// drawable exactly once, so the time between those calls is the game's real frame time.
#define kRing 2048
static double sTimes[kRing];          // seconds
static unsigned long sCount;
static os_unfair_lock sLock = OS_UNFAIR_LOCK_INIT;
static BOOL sInstalled;

static double nowSeconds(void) {
    static mach_timebase_info_data_t tb;
    if (!tb.denom) mach_timebase_info(&tb);
    return (double)mach_absolute_time() * tb.numer / tb.denom / 1e9;
}

static id (*orig_nextDrawable)(id, SEL);
static id fps_nextDrawable(id self, SEL _cmd) {
    double t = nowSeconds();
    os_unfair_lock_lock(&sLock);
    sTimes[sCount++ % kRing] = t;
    os_unfair_lock_unlock(&sLock);
    return orig_nextDrawable(self, _cmd);
}

static int cmpDouble(const void *a, const void *b) {
    double x = *(const double *)a, y = *(const double *)b;
    return x < y ? -1 : x > y;
}

@implementation FPSOverlay

static UILabel *sLabel;
static NSTimer *sTimer;

+ (void)install {
    if (sInstalled) return;
    sInstalled = YES;
    Method m = class_getInstanceMethod(CAMetalLayer.class, @selector(nextDrawable));
    if (!m) return;
    orig_nextDrawable = (id (*)(id, SEL))method_getImplementation(m);
    method_setImplementation(m, (IMP)fps_nextDrawable);
}

+ (void)startInView:(UIView *)parent {
    [self install];
    [self stop];
    UILabel *label = [[UILabel alloc] init];
    label.numberOfLines = 0;
    label.font = [UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightSemibold];
    label.textColor = UIColor.whiteColor;
    label.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];
    label.layer.cornerRadius = 6;
    label.clipsToBounds = YES;
    label.userInteractionEnabled = NO;
    label.text = @"FPS …";
    sLabel = label;
    [parent addSubview:label];
    sTimer = [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *t) {
        [self refreshInView:parent];
    }];
}

+ (void)stop {
    [sTimer invalidate]; sTimer = nil;
    [sLabel removeFromSuperview]; sLabel = nil;
}

+ (void)refreshInView:(UIView *)parent {
    if (!sLabel) return;
    double now = nowSeconds();
    // Copy the last 10 s of frame timestamps.
    double stamps[kRing]; int n = 0;
    os_unfair_lock_lock(&sLock);
    unsigned long total = sCount;
    unsigned long avail = total < kRing ? total : kRing;
    for (unsigned long i = 0; i < avail; i++) {
        double t = sTimes[(total - avail + i) % kRing];
        if (now - t <= 10.0) stamps[n++] = t;
    }
    os_unfair_lock_unlock(&sLock);

    NSString *text;
    if (n < 3) {
        text = (now - 0) > 0 && total == 0 ? @"FPS --\n(waiting for frames)" : @"FPS 0";
    } else {
        int fpsCount = 0;
        for (int i = 0; i < n; i++) if (now - stamps[i] <= 1.0) fpsCount++;
        double deltas[kRing]; int dn = 0;
        for (int i = 1; i < n; i++) deltas[dn++] = stamps[i] - stamps[i - 1];
        double sum = 0; for (int i = 0; i < dn; i++) sum += deltas[i];
        double avgFps = sum > 0 ? dn / sum : 0;
        qsort(deltas, dn, sizeof(double), cmpDouble);       // ascending frame times
        double p99  = deltas[MIN(dn - 1, (int)ceil(dn * 0.99)  - 1)];
        double p999 = deltas[MIN(dn - 1, (int)ceil(dn * 0.999) - 1)];
        text = [NSString stringWithFormat:@"FPS %d\navg %.0f\n1%% low %.0f\n0.1%% low %.0f\n%.1f ms",
                fpsCount, avgFps, p99 > 0 ? 1.0 / p99 : 0, p999 > 0 ? 1.0 / p999 : 0, dn ? deltas[dn / 2] * 1000.0 : 0];
    }
    sLabel.text = text;
    CGSize size = [sLabel sizeThatFits:CGSizeMake(200, CGFLOAT_MAX)];
    UIEdgeInsets safe = parent.safeAreaInsets;
    sLabel.frame = CGRectMake(MAX(safe.left, 8) + 4, MAX(safe.top, 8) + 4, size.width + 12, size.height + 8);
    // text inset via padding: shift by drawing in a slightly larger box
    [parent bringSubviewToFront:sLabel];
}

@end
