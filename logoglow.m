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
// One cycle: fade in over `rise` s -> fade out over `fall` s -> stay dark for `off` s
// Usage:
//   logoglow [rise_s (5)] [fall_s (5)] [off_s (5)]   breathe (run as a daemon)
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
static void fadeTo(BOOL on, double seconds) {
  setProp(@"RampSpringProfileMass", @1.0);
  setProp(@"RampSpringProfileStiffness", @10.0);
  setProp(@"RampSpringProfileDamping", @6.33);
  setProp(@"RampSpringProfileVelocity", @0.0);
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
static BOOL waitFor(double sec) {
  for (double t = 0; t < sec; t += 0.25) {
    if (gStop || !shouldRun()) return NO;
    usleep(250000);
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

int main(int argc, char **argv) { @autoreleasepool {
  if (!dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_NOW)) return 1;
  gClient = [NSClassFromString(@"BrightnessSystemClient") new];
  if (!gClient) return 1;
  if (argc > 1 && !strcmp(argv[1], "--setup")) return setup(argc > 2 ? atof(argv[2]) : 100);
  if (argc > 1 && !strcmp(argv[1], "--status")) return status();
  if (argc > 1 && !strcmp(argv[1], "--on")) return turn(YES, argc > 2 ? atof(argv[2]) : 1.0);
  if (argc > 1 && !strcmp(argv[1], "--off")) return turn(NO, argc > 2 ? atof(argv[2]) : 1.0);
  if (argc > 1 && argv[1][0] == '-') {
    fprintf(stderr, "usage: logoglow [rise_s] [fall_s] [off_s] | --setup [nits] | --on [fade_s] | --off [fade_s] | --status\n"); return 2; }

  double rise = argc > 1 ? atof(argv[1]) : 5, fall = argc > 2 ? atof(argv[2]) : 5, off = argc > 3 ? atof(argv[3]) : 5;
  if (!(rise > 0 && fall > 0 && off >= 0)) { fprintf(stderr, "usage: logoglow [rise_s] [fall_s] [off_s]\n"); return 2; }
  signal(SIGTERM, onSignal); signal(SIGINT, onSignal); signal(SIGHUP, onSignal);

  BOOL dark = NO;
  while (!gStop) { @autoreleasepool {
    if (!shouldRun()) { sleep(1); continue; }       // display off, locked, etc.: leave it to macOS
    if (!dark) { fadeTo(NO, 1.0); dark = YES; if (!waitFor(1.0)) continue; }  // start from dark
    fadeTo(YES, rise);  dark = NO; if (!waitFor(rise)) continue;
    fadeTo(NO, fall);   dark = YES; if (!waitFor(fall + off)) continue;
  }}
  if (shouldRun()) fadeTo(NO, 1.0);   // leave the logo dark on exit
  return 0;
}}
