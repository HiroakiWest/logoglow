// logoglow: MacBook Pro (PROLED) 背面リンゴマークをゆっくり明滅させる常駐プロセス
//
// Copyright (c) 2026 HiroakiWest — Original: https://github.com/HiroakiWest/logoglow
// MIT License (see LICENSE). 改変・再配布の際は、この著作権表示と元リポジトリへの参照を残してください。
//
// 仕組み (Backglow と同じ方式):
//   corebrightnessd に「画面が眠った/起きた」イベント (DisplayPowerStateEvent 4/2) と
//   フェード時間 (LEPWMFactorFadeDuration) を送ると、ロゴの Factor を macOS 自身が
//   なめらかに 1→0 / 0→1 へフェードさせる。画面側はこの 2 つのイベントには反応しない。
//   ※ 3 (WillSleep) は画面も暗くするので絶対に送らない。
//   設定ファイルへの書き込みはない（setProperty で送る一時的なイベントのみ）。
//
//   点灯時の明るさは macOS のロゴ輝度（対応表 LEPWMBrightnessNitsMapping）で決まる。
//   --setup で一定値（既定 100 nits ≒ 10%）に固定しておく。
//
// 1 周期: rise 秒で点灯 → fall 秒で消灯 → off 秒消えたまま
// 使い方:
//   logoglow [rise 秒 (5)] [fall 秒 (5)] [off 秒 (5)]   明滅（常駐）
//   logoglow --setup [nits (100)]                        点灯時の明るさを固定（初回 1 回だけ。設定ファイルに保存される）
//   logoglow --status                                     現在のロゴの状態を表示
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <objc/message.h>
#include <string.h>
#import <dlfcn.h>
#include <signal.h>

enum { kDidWake = 2, kDidSleep = 4 };   // 3 (WillSleep) は画面を暗くするので使わない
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

// 内蔵画面が点いていて、ロックされていないときだけ動かす
static BOOL shouldRun(void) {
  CGDirectDisplayID ids[16]; uint32_t n = 0; BOOL on = NO;
  CGGetOnlineDisplayList(16, ids, &n);
  for (uint32_t i = 0; i < n; i++)
    if (CGDisplayIsBuiltin(ids[i]) && CGDisplayIsActive(ids[i]) && !CGDisplayIsAsleep(ids[i])) on = YES;
  if (!on) return NO;
  NSDictionary *d = CFBridgingRelease(CGSessionCopyCurrentDictionary());
  return d != nil && ![d[@"CGSSessionScreenIsLocked"] boolValue];
}

// 指定秒数待つ。途中で止める条件になったら NO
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

// 点灯時の明るさを nits で固定する（照度による下限の引き上げも止める）。
// corebrightnessd が設定ファイルに保存するので、初回に 1 回だけ実行すればよい。
static int setup(double nits) {
  if (!(nits > 0 && nits <= 1000)) { fprintf(stderr, "nits must be 1-1000\n"); return 2; }
  setProp(@"LEPWMBrightnessNitsMapping", (id)flatMap(nits));
  setProp(@"LEPWMLuxToMinNitsRestrictionMapping", (id)flatMap(1));
  setProp(@"LEBacklightMode", @2);
  // 画面輝度を同じ値で再設定して再計算させる（画面の見た目は変わらない）
  void *ds = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW);
  int (*getB)(CGDirectDisplayID, float *) = ds ? dlsym(ds, "DisplayServicesGetBrightness") : NULL;
  int (*setB)(CGDirectDisplayID, float) = ds ? dlsym(ds, "DisplayServicesSetBrightness") : NULL;
  float b = 0;
  if (getB && setB && getB(CGMainDisplayID(), &b) == 0) setB(CGMainDisplayID(), b);
  printf("logo brightness fixed at %.0f nits. If the logo is still brighter, run: sudo killall corebrightnessd\n", nits);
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
  if (argc > 1 && argv[1][0] == '-') {
    fprintf(stderr, "usage: logoglow [rise_s] [fall_s] [off_s] | --setup [nits] | --status\n"); return 2; }

  double rise = argc > 1 ? atof(argv[1]) : 5, fall = argc > 2 ? atof(argv[2]) : 5, off = argc > 3 ? atof(argv[3]) : 5;
  if (!(rise > 0 && fall > 0 && off >= 0)) { fprintf(stderr, "usage: logoglow [rise_s] [fall_s] [off_s]\n"); return 2; }
  signal(SIGTERM, onSignal); signal(SIGINT, onSignal); signal(SIGHUP, onSignal);

  BOOL dark = NO;
  while (!gStop) { @autoreleasepool {
    if (!shouldRun()) { sleep(1); continue; }       // 画面オフ等は macOS に任せる
    if (!dark) { fadeTo(NO, 1.0); dark = YES; if (!waitFor(1.0)) continue; }  // 開始時はまず消す
    fadeTo(YES, rise);  dark = NO; if (!waitFor(rise)) continue;
    fadeTo(NO, fall);   dark = YES; if (!waitFor(fall + off)) continue;
  }}
  if (shouldRun()) fadeTo(NO, 1.0);   // 終了時は消えたまま
  return 0;
}}
