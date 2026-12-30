//
//  Tweak.xm
//  PTAudioRoute 0.3.1
//
//  【为什么不用 Logos】
//  %hook 会引入 substrate.h，Theos 默认让产物硬链接
//  /Library/Frameworks/CydiaSubstrate.framework/CydiaSubstrate。
//  roothide 上该路径不存在，dylib 加载失败 —— 0.2.x 的 hook 与切路由
//  从未执行过，日志里只有 CC 打的「配置」行，就是这个原因。
//  这里改用 method_setImplementation（与真机正常工作的 PTSilentCall 同款），
//  产物零 substrate 依赖。
//
//  hook 点 -[SpringBoard frontDisplayDidChange:] 已在 iOS 16.4.1 符号表确认。
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <dispatch/dispatch.h>
#import <unistd.h>
#import "PTCore.h"

#ifndef PT_VERSION
#define PT_VERSION "0.0.0"
#endif

static IMP gOrigFrontDisplay = NULL;

static void PTFrontDisplayHook(id self, SEL _cmd, id arg) {
    ((void (*)(id, SEL, id))gOrigFrontDisplay)(self, _cmd, arg);
    PTApply();
}

static void PTInstall(void *ctx) {
    Class sb = objc_getClass("SpringBoard");
    if (!sb) { PTLog(@"安装失败: SpringBoard 类未就绪"); return; }

    Method m = class_getInstanceMethod(sb, sel_registerName("frontDisplayDidChange:"));
    if (!m) { PTLog(@"安装失败: frontDisplayDidChange: 不存在"); return; }

    gOrigFrontDisplay = method_setImplementation(m, (IMP)PTFrontDisplayHook);
    PTLog(@"PTAudioRoute %s 已加载 (pid=%d, hook=%s)",
          PT_VERSION, (int)getpid(), gOrigFrontDisplay ? "ok" : "null");
}

// constructor 里不碰 ObjC/CF（dyld 早期会崩），0.3s 后回主队列再装 hook。
__attribute__((constructor))
static void PTCtor(void) {
    dispatch_after_f(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)),
                     dispatch_get_main_queue(), NULL, PTInstall);
}
