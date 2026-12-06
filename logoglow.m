// logoglow: a small daemon that slowly "breathes" the glowing Apple logo on the
// back of a MacBook Pro (PROLED XDR display models).
//
// Copyright (c) 2026 HiroakiWest — Original: https://github.com/HiroakiWest/logoglow
// MIT License (see LICENSE). Modified or redistributed copies must retain this
// copyright notice and the reference to the original repository.
//
// How it works (same approach as Backglow):
//   Sending corebrightnessd the "display did sleep / did wake" events
//   (DisplayPowerStateEvent 4 / 2) together with a fade duration
//   (LEPWMFactorFadeDuration) makes macOS itself fade the logo Factor smoothly
//   1->0 / 0->1. The display does not react to these two events.
//   NOTE: never send 3 (WillSleep) -- it dims the display as well.
//   Nothing is written to preference files (setProperty only sends transient events).
//
//   The lit brightness is determined by macOS's logo brightness mapping
//   (LEPWMBrightnessNitsMapping). --setup pins it to a constant value
//   (default 100 nits, roughly 10%).
//
// One cycle: fade in over `rise` s -> stay full for `on` s -> fade out over `fall` s
//            -> stay dark for `off` s  (holds are just waits: nothing is written)
// Usage:
//   logoglow [rise_s (8)] [fall_s (8)] [off_s (3)] [k c v (0.1 0 0)] [down k c v (2.6 1 5.75)] [on_s (0)]
//                                                    breathe (run as a daemon)
//   logoglow --curve [rise_s] [fall_s] [k c v] [down k c v] [on_s] [off_s]   print the cycle and fade curves
//   (k = spring stiffness, c = damping, v = initial velocity; see fadeTo)
//   logoglow --setup [nits (100)]                    pin the lit brightness (run once; persisted by macOS)
//   logoglow --on [fade_s (1)]                       turn the logo on now (steady, no daemon needed)
//   logoglow --off [fade_s (1)]                      turn the logo off now
//   logoglow --status                                show the current logo state
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <objc/message.h>
#include <string.h>
#import <dlfcn.h>
#include <signal.h>

enum { kDidWake = 2, kDidSleep = 4 };   // 3 (WillSleep) also dims the display -- never use it
static id gClient;
static volatile sig_atomic_t gStop = 0;
static void onSignal(int s) { (void)s; gStop = 1; }

static void setProp(NSString *key, NSNumber *value) {
  ((BOOL (*)(id, SEL, id, id))objc_msgSend)(gClient, @selector(setProperty:forKey:), value, key);
}
// The ramp-spring profile shapes the fade curve. Measured behaviour of
// corebrightnessd: it integrates  x'' = k (1 - x) - c x',  x(0) = 0, x'(0) = v
// (mass 1) over tau = 0..1 (tau = elapsed / fade duration), with c capped at
// critical damping 2*sqrt(k), and normalises by x(1) so the fade ends exactly
// on time. A fade-out with the same profile is the mirror image, 1 - x.
// Fade-in and fade-out get separate profiles:
//   up   k 0.1, c 0, v 0 -> ease-in, ~t^2: starts slowly, speeds up near full
//   down k 2.6, c 1, v 5.75 -> ease-out, the time-mirror of the fade-in (fitted
//                           on a gamma-2.2 scale to within 0.5%): leaves
//                           full quickly, then sinks slowly into dark
//   k 10, c 6.33, v 0 is macOS's own default (nearly linear).
// Negative damping (or stiffness 0) makes corebrightnessd's factor NaN until it
// is restarted, so values are range-checked (negative velocity is untested).
typedef struct { double k, c, v; } Spring;
static Spring gUp = { 0.1, 0, 0 }, gDown = { 2.6, 1, 5.75 };
static BOOL springOK(Spring s) {
  return s.k >= 0.01 && s.k <= 1000 && s.c >= 0 && s.c <= 1000 && s.v >= 0 && s.v <= 100;
}
static const char *kSpringRange = "stiffness must be 0.01-1000, damping 0-1000, velocity 0-100\n";

static void fadeTo(BOOL on, double seconds) {
  Spring s = on ? gUp : gDown;
  setProp(@"RampSpringProfileMass", @1.0);
  setProp(@"RampSpringProfileStiffness", @(s.k));
  setProp(@"RampSpringProfileDamping", @(s.c));
  setProp(@"RampSpringProfileVelocity", @(s.v));
  setProp(@"LEPWMFactorFadeDuration", @(seconds));
  setProp(@"DisplayPowerStateEvent", @(on ? kDidWake : kDidSleep));
}

// Run only while the built-in display is on and the session is unlocked
static BOOL shouldRun(void) {
  CGDirectDisplayID ids[16]; uint32_t n = 0; BOOL on = NO;
  CGGetOnlineDisplayList(16, ids, &n);
  for (uint32_t i = 0; i < n; i++)
    if (CGDisplayIsBuiltin(ids[i]) && CGDisplayIsActive(ids[i]) && !CGDisplayIsAsleep(ids[i])) on = YES;
  if (!on) return NO;
  NSDictionary *d = CFBridgingRelease(CGSessionCopyCurrentDictionary());
  return d != nil && ![d[@"CGSSessionScreenIsLocked"] boolValue];
}

// Wait for `sec` seconds; return NO as soon as we should stop
// (measured against the real clock: shouldRun() itself takes time, so counting
// sleep steps would stretch every phase and add an unintended hold at full brightness)
static BOOL waitFor(double sec) {
  NSDate *end = [NSDate dateWithTimeIntervalSinceNow:sec];
  while (end.timeIntervalSinceNow > 0) {
    if (gStop || !shouldRun()) return NO;
    double left = end.timeIntervalSinceNow;
    usleep((useconds_t)(fmin(fmax(left, 0), 0.25) * 1e6));
  }
  return YES;
}

static id copyProp(NSString *key) {
  return ((id (*)(id, SEL, id))objc_msgSend)(gClient, @selector(copyPropertyForKey:), key);
}

static NSArray *flatMap(double v) { return @[ @[ @0, @(v) ], @[ @3.4e38, @(v) ] ]; }

// Pin the lit brightness to `nits` (and disable the ambient-light minimum floor).
// corebrightnessd persists these to its preference file, so run this only once.
static int setup(double nits) {
  if (!(nits > 0 && nits <= 1000)) { fprintf(stderr, "nits must be 1-1000\n"); return 2; }
  setProp(@"LEPWMBrightnessNitsMapping", (id)flatMap(nits));
  setProp(@"LEPWMLuxToMinNitsRestrictionMapping", (id)flatMap(1));
  setProp(@"LEBacklightMode", @2);
  // Re-apply the current display brightness to force a recompute (no visible change)
  void *ds = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW);
  int (*getB)(CGDirectDisplayID, float *) = ds ? dlsym(ds, "DisplayServicesGetBrightness") : NULL;
  int (*setB)(CGDirectDisplayID, float) = ds ? dlsym(ds, "DisplayServicesSetBrightness") : NULL;
  float b = 0;
  if (getB && setB && getB(CGMainDisplayID(), &b) == 0) setB(CGMainDisplayID(), b);
  printf("logo brightness fixed at %.0f nits. If the logo is still brighter, run: sudo killall corebrightnessd\n", nits);
  return 0;
}

// One-shot fade to on/off. The lit level is whatever --setup pinned; once on,
// macOS keeps it there (and turns it on again after sleep), so no daemon is needed.
static int turn(BOOL on, double seconds) {
  if (!(seconds >= 0 && seconds <= 60)) { fprintf(stderr, "fade seconds must be 0-60\n"); return 2; }
  if (!shouldRun()) { fprintf(stderr, "built-in display is off or the session is locked; nothing sent\n"); return 1; }
  fadeTo(on, seconds > 0 ? seconds : 0.01);
  return 0;
}

static int status(void) {
  NSDictionary *s = copyProp(@"LEPWMState");
  if (!s) { fprintf(stderr, "no glowing logo found\n"); return 1; }
  printf("mode=%s lux=%s applied=%s nits factor=%s output=%s nits\n",
         [[copyProp(@"LEBacklightMode") description] UTF8String], [[s[@"Lux"] description] UTF8String],
         [[s[@"AppliedNits"] description] UTF8String], [[s[@"Factor"] description] UTF8String],
         [[s[@"FinalNits"] description] UTF8String]);
  return 0;
}

// Model of the fade curve (see fadeTo); matches measurements within ~1%
static double springX(Spring s, double tau) {
  double c = fmin(s.c, 2 * sqrt(s.k)), x = 0, v = s.v, dt = 1e-5;
  for (double t = 0; t < tau; t += dt) { v += (s.k * (1 - x) - c * v) * dt; x += v * dt; }
  return x;
}
// Print the settings (named as the make variables) and one whole cycle as a
// vertical timeline with the computed brightness and a bar.
static void printCycle(double rise, double on, double fall, double off) {
  double total = rise + on + fall + off, step = total <= 30 ? 1 : total / 30;
  double upEnd = springX(gUp, 1), downEnd = springX(gDown, 1);
  printf("Settings (make variables)\n");
  printf("  fade in : RISE=%g s   STIFFNESS=%g (spring strength)  DAMPING=%g (braking)  VELOCITY=%g (initial speed)\n",
         rise, gUp.k, gUp.c, gUp.v);
  printf("  full on : ON=%g s\n", on);
  printf("  fade out: FALL=%g s   DOWN_STIFFNESS=%g (spring strength)  DOWN_DAMPING=%g (braking)  DOWN_VELOCITY=%g (initial speed)\n",
         fall, gDown.k, gDown.c, gDown.v);
  printf("  dark    : OFF=%g s\n", off);
  printf("  one cycle = %g s\n\n", total);
  printf("   time  phase     level (1 = full)\n");
  for (int i = 0; i * step <= total + 1e-9; i++) {
    double t = i * step, x; const char *phase;
    if (t < rise)                     { phase = "fade in";  x = springX(gUp, t / rise) / upEnd; }
    else if (t < rise + on)           { phase = "full on";  x = 1; }
    else if (t <= rise + on + fall)   { phase = "fade out"; x = 1 - springX(gDown, (t - rise - on) / fall) / downEnd; }
    else                              { phase = "dark";     x = 0; }
    if (t >= total - 1e-9) phase = "(repeat)";
    if (x < 0) x = 0;
    printf("  %5.1fs %-9s %5.3f ", t, phase, x);
    for (int j = 0; j < (int)(x * 40 + 0.5); j++) printf("\u2588");
    printf("\n");
  }
}

// Parse "[rise] [fall] [k c v] [down k c v]" starting at argv[i] (rise/fall optional for --curve)
static void parseSprings(int argc, char **argv, int i) {
  double *f[] = { &gUp.k, &gUp.c, &gUp.v, &gDown.k, &gDown.c, &gDown.v };
  for (int j = 0; j < 6 && i + j < argc; j++) *f[j] = atof(argv[i + j]);
}

int main(int argc, char **argv) { @autoreleasepool {
  if (argc > 1 && !strcmp(argv[1], "--curve")) {
    double rise = argc > 2 ? atof(argv[2]) : 8, fall = argc > 3 ? atof(argv[3]) : 8;
    double on = argc > 10 ? atof(argv[10]) : 0, off = argc > 11 ? atof(argv[11]) : 3;
    parseSprings(argc, argv, 4);
    if (!springOK(gUp) || !springOK(gDown) || !(rise > 0 && fall > 0 && on >= 0 && off >= 0)) { fprintf(stderr, "%s", kSpringRange); return 2; }
    printCycle(rise, on, fall, off);
    return 0;
  }
  if (!dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_NOW)) return 1;
  gClient = [NSClassFromString(@"BrightnessSystemClient") new];
  if (!gClient) return 1;
  if (argc > 1 && !strcmp(argv[1], "--setup")) return setup(argc > 2 ? atof(argv[2]) : 100);
  if (argc > 1 && !strcmp(argv[1], "--status")) return status();
  if (argc > 1 && !strcmp(argv[1], "--on")) return turn(YES, argc > 2 ? atof(argv[2]) : 1.0);
  if (argc > 1 && !strcmp(argv[1], "--off")) return turn(NO, argc > 2 ? atof(argv[2]) : 1.0);
  if (argc > 1 && argv[1][0] == '-') {
    fprintf(stderr, "usage: logoglow [rise_s] [fall_s] [off_s] [k c v] [down k c v] [on_s] | --curve [rise_s] [fall_s] [k c v] [down k c v] [on_s] [off_s] | --setup [nits] | --on [fade_s] | --off [fade_s] | --status\n"); return 2; }

  double rise = argc > 1 ? atof(argv[1]) : 8, fall = argc > 2 ? atof(argv[2]) : 8, off = argc > 3 ? atof(argv[3]) : 3;
  double on = argc > 10 ? atof(argv[10]) : 0;
  parseSprings(argc, argv, 4);
  if (!(rise > 0 && fall > 0 && off >= 0 && on >= 0)) { fprintf(stderr, "usage: logoglow [rise_s] [fall_s] [off_s] [k c v] [down k c v] [on_s]\n"); return 2; }
  if (!springOK(gUp) || !springOK(gDown)) { fprintf(stderr, "%s", kSpringRange); return 2; }
  signal(SIGTERM, onSignal); signal(SIGINT, onSignal); signal(SIGHUP, onSignal);

  BOOL dark = NO;
  while (!gStop) { @autoreleasepool {
    if (!shouldRun()) { sleep(1); continue; }       // display off, locked, etc.: leave it to macOS
    if (!dark) { fadeTo(NO, 1.0); dark = YES; if (!waitFor(1.0)) continue; }  // start from dark
    fadeTo(YES, rise);  dark = NO; if (!waitFor(rise + on)) continue;
    fadeTo(NO, fall);   dark = YES; if (!waitFor(fall + off)) continue;
  }}
  if (shouldRun()) fadeTo(NO, 1.0);   // leave the logo dark on exit
  return 0;
}}
