//
//  PTCore.m
//  PTAudioRoute 0.3.1
//
//  一条链路，没有兜底：
//    取控制器  SBMediaController.sharedInstance._routingController
//    列设备    -[MPAVRoutingController availableRoutes]
//    切路由    -[MPAVRoutingController pickRoute:]        （同步 BOOL，0.1.x 真机验证）
//    当前路由  -[MPAVRoutingController pickedRoute]
//
//  状态机只有三条规则：
//    1. 配置过的 App 在前台 -> 切到它的记忆；切之前把当前路由存成快照
//    2. 没配置的 App / 桌面 -> 有快照就恢复（三道校验全过才动手）
//    3. 控制中心 / 锁屏    -> 一律不动
//
//  动手的前提是"前台 App 真的换了"（gLastBundleID 比对）。前台没变却
//  发现路由不是记忆值时，说明路由是被外部事件改的 —— CarPlay 接入、
//  蓝牙断开、来电、系统音量面板手改 —— 一律不碰，抢回来等于跟用户作对。
//
//  快照用完即弃，不会跨场景腐烂；恢复前校验"当前路由仍等于记忆"，
//  你手动改过的路由不会被覆盖。
//
//  线程：MPAVRoutingController 内部有主队列断言，所有路由读写只在主线程。
//

#import "PTCore.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dispatch/dispatch.h>
#import <stdio.h>
#import <string.h>
#import <sys/stat.h>
#import <sys/time.h>

NSString *const PTAudioRouteConfigPath = @"/var/mobile/Library/Preferences/com.123bnb.ptaudioroute.plist";
static NSString *const kLogPath = @"/var/mobile/Library/Preferences/PTAudioRoute.log";

static NSString *const kKeyRestore = @"@restore";
static NSString *const kKeyActive  = @"@active";

#pragma mark - 日志

/// 日志上限 256 KB。到顶就把当前文件改名成 .1（覆盖上一份），新文件从空开始。
/// 检查放在写之前，只在真的写日志时发生，不额外起定时器。
static void PTRotateLogIfNeeded(void) {
    struct stat st;
    if (stat([kLogPath fileSystemRepresentation], &st) != 0) return;
    if (st.st_size < 256 * 1024) return;

    NSString *old = [kLogPath stringByAppendingString:@".1"];
    remove([old fileSystemRepresentation]);
    rename([kLogPath fileSystemRepresentation], [old fileSystemRepresentation]);
}

void PTLog(NSString *fmt, ...) {
    if (!fmt) return;
    va_list ap; va_start(ap, fmt);
    NSString *body = [[NSString alloc] initWithFormat:fmt arguments:ap] ?: @"";
    va_end(ap);

    struct timeval tv; gettimeofday(&tv, NULL);
    struct tm tm; time_t sec = tv.tv_sec; localtime_r(&sec, &tm);
    NSString *line = [NSString stringWithFormat:@"[%02d:%02d:%02d.%03d] %@\n",
                      tm.tm_hour, tm.tm_min, tm.tm_sec, (int)(tv.tv_usec / 1000), body];

    PTRotateLogIfNeeded();

    FILE *fp = fopen([kLogPath fileSystemRepresentation], "a");
    if (fp) {
        // [line length] 是 UTF-16 字符数，fwrite 要的是字节数。
        // 一个中文在 UTF-8 里占 3 字节，按字符数写会每字少 2 字节，
        // 行尾的 \n 先被截掉 -> 多行粘连 + 末尾半个字符发乱码。
        const char *utf8 = [line UTF8String];
        if (utf8) fwrite(utf8, 1, strlen(utf8), fp);
        fclose(fp);
    }
}

#pragma mark - 前台状态

/// 控制中心是否展开：直接看它自己的 window。收起时 window 不可见，与"桌面"结构上分开。
static BOOL PTControlCenterVisible(void) {
    Class C = objc_getClass("SBControlCenterController");
    if (!C) return NO;
    id cc = ((id (*)(id, SEL))objc_msgSend)(C, sel_registerName("sharedInstance"));
    if (!cc) return NO;
    id w = ((id (*)(id, SEL))objc_msgSend)(cc, sel_registerName("window"));
    if (![w isKindOfClass:[UIWindow class]]) return NO;
    UIWindow *win = (UIWindow *)w;
    return !win.isHidden && win.alpha > 0.01;
}

static BOOL PTUILocked(void) {
    Class C = objc_getClass("SBLockScreenManager");
    if (!C) return NO;
    id m = ((id (*)(id, SEL))objc_msgSend)(C, sel_registerName("sharedInstance"));
    if (!m) return NO;
    return ((BOOL (*)(id, SEL))objc_msgSend)(m, sel_registerName("isUILocked"));
}

/// 通知中心 / 锁屏下拉（CoverSheet）。与锁屏是两个独立判定：
/// 锁屏时 CoverSheet 同样可见，所以判定顺序里锁屏必须在前。
static BOOL PTNotificationCenterVisible(void) {
    Class C = objc_getClass("SBCoverSheetPresentationManager");
    if (!C) return NO;
    id m = ((id (*)(id, SEL))objc_msgSend)(C, sel_registerName("sharedInstance"));
    if (!m) return NO;
    return ((BOOL (*)(id, SEL))objc_msgSend)(m, sel_registerName("isVisible"));
}

/// 多任务切换器。协调器自己就有 isAnySwitcherVisible，
/// 不必绕到 SBSwitcherController 再问 isMainSwitcherVisible。
static BOOL PTSwitcherVisible(void) {
    Class C = objc_getClass("SBMainSwitcherControllerCoordinator");
    if (!C) return NO;
    id m = ((id (*)(id, SEL))objc_msgSend)(C, sel_registerName("sharedInstance"));
    if (!m) return NO;
    return ((BOOL (*)(id, SEL))objc_msgSend)(m, sel_registerName("isAnySwitcherVisible"));
}

static BOOL PTHomeScreenVisible(void) {
    UIApplication *app = [UIApplication sharedApplication];
    if (!app) return NO;
    return ((BOOL (*)(id, SEL))objc_msgSend)(app, sel_registerName("isShowingHomescreen"));
}

PTFrontState PTFrontStateCurrent(void) {
    if (PTUILocked()) return PTFrontStateLocked;
    if (PTControlCenterVisible()) return PTFrontStateControlCenter;
    if (PTNotificationCenterVisible()) return PTFrontStateNotificationCenter;
    if (PTSwitcherVisible()) return PTFrontStateSwitcher;
    if (PTHomeScreenVisible()) return PTFrontStateHome;
    return PTFrontStateApp;
}

NSString *PTFrontBundleID(void) {
    UIApplication *app = [UIApplication sharedApplication];
    if (!app) return nil;
    id front = ((id (*)(id, SEL))objc_msgSend)(app, sel_registerName("_accessibilityFrontMostApplication"));
    if (!front) return nil;
    id bid = ((id (*)(id, SEL))objc_msgSend)(front, sel_registerName("bundleIdentifier"));
    return [bid isKindOfClass:[NSString class]] ? bid : nil;
}

#pragma mark - 路由

/// 唯一来源：SBMediaController 的 _routingController ivar（符号表 + 0.1.x 真机验证）
static id PTRoutingController(void) {
    Class MC = objc_getClass("SBMediaController");
    if (!MC) return nil;
    id mc = ((id (*)(id, SEL))objc_msgSend)(MC, sel_registerName("sharedInstance"));
    if (!mc) return nil;
    return [mc valueForKey:@"_routingController"];
}

NSString *PTRouteUID(id route) {
    if (!route) return nil;
    id v = ((id (*)(id, SEL))objc_msgSend)(route, sel_registerName("routeUID"));
    return [v isKindOfClass:[NSString class]] ? v : nil;
}

NSString *PTRouteName(id route) {
    if (!route) return nil;
    id v = ((id (*)(id, SEL))objc_msgSend)(route, sel_registerName("routeName"));
    if ([v isKindOfClass:[NSString class]] && [v length]) return v;
    return PTRouteUID(route);
}

NSArray *PTAvailableRoutes(void) {
    id rc = PTRoutingController();
    if (!rc) return @[];
    id routes = ((id (*)(id, SEL))objc_msgSend)(rc, sel_registerName("availableRoutes"));
    return [routes isKindOfClass:[NSArray class]] ? routes : @[];
}

NSString *PTCurrentUID(void) {
    id rc = PTRoutingController();
    if (!rc) return nil;
    id cur = ((id (*)(id, SEL))objc_msgSend)(rc, sel_registerName("pickedRoute"));
    return PTRouteUID(cur);
}

NSString *PTCurrentName(void) {
    id rc = PTRoutingController();
    if (!rc) return nil;
    id cur = ((id (*)(id, SEL))objc_msgSend)(rc, sel_registerName("pickedRoute"));
    return PTRouteName(cur);
}

BOOL PTPickUID(NSString *uid) {
    if (!uid.length) return NO;
    if (![NSThread isMainThread]) {
        PTLog(@"pick 被非主线程调用，拒绝: %@", uid);
        return NO;
    }

    id rc = PTRoutingController();
    if (!rc) { PTLog(@"取不到路由控制器"); return NO; }

    if ([PTCurrentUID() isEqualToString:uid]) {
        PTLog(@"已在目标: %@", uid);
        return YES;
    }

    for (id route in PTAvailableRoutes()) {
        if (![PTRouteUID(route) isEqualToString:uid]) continue;
        BOOL ok = ((BOOL (*)(id, SEL, id))objc_msgSend)(rc, sel_registerName("pickRoute:"), route);
        PTLog(@"pick %@ (%@) -> %@", uid, PTRouteName(route), ok ? @"YES" : @"NO");
        return ok;
    }

    PTLog(@"目标不在可用列表: %@", uid);
    return NO;
}

#pragma mark - 状态机

/// 恢复快照。默认三道校验缺一不可，任何一道不过就丢弃快照、不动路由。
/// force=YES 是 CC「默认」这条显式指令：跳过校验 1（当前路由是否仍等于记忆），
/// 因为用户手动改过路由时，"我要恢复"恰恰就是在这种状态下点下去的。
/// 校验 2（目标设备仍在线）任何情况下都必须过 —— 设备不在，切不过去。
static void PTRestoreEx(NSString *scene, BOOL force) {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ PTRestoreEx(scene, force); });
        return;
    }

    PTConfig *cfg = [PTConfig shared];
    NSDictionary *snap = [cfg restoreSnapshot];
    NSString *snapUID = snap[@"uid"];
    if (![snapUID isKindOfClass:[NSString class]] || !snapUID.length) {
        [cfg clearActive];   // 没有快照就没有恢复可言，顺手清掉残留的生效标记
        return;
    }

    NSString *active = [cfg activeBundleID];
    if (!active.length) {
        [cfg clearRestore]; [cfg clearActive];
        return;
    }

    // 校验 1：当前路由仍等于生效 App 的记忆 —— 否则说明你已经手动改过，不覆盖
    if (!force) {
        NSString *activeMem = [cfg uidFor:active];
        NSString *cur = PTCurrentUID();
        if (!activeMem.length || ![cur isEqualToString:activeMem]) {
            PTLog(@"%@: 路由已被改动(当前 %@ / 记忆 %@)，放弃恢复", scene, cur ?: @"?", activeMem ?: @"?");
            [cfg clearRestore]; [cfg clearActive];
            return;
        }
    }

    // 校验 2：快照设备仍在线
    NSString *snapName = nil;
    for (id r in PTAvailableRoutes()) {
        if ([PTRouteUID(r) isEqualToString:snapUID]) { snapName = PTRouteName(r); break; }
    }
    if (!snapName) {
        PTLog(@"%@: 恢复目标已离线 %@，丢弃快照", scene, snapUID);
        [cfg clearRestore]; [cfg clearActive];
        return;
    }

    BOOL ok = PTPickUID(snapUID);
    PTLog(@"%@: 恢复 %@ %@", scene, snapName, ok ? @"完成" : @"失败");
    [cfg clearRestore];
    [cfg clearActive];
}

static void PTRestore(NSString *scene) { PTRestoreEx(scene, NO); }

static void PTApplyOnce(BOOL allowRecheck);

/// 上一次处理过的前台 App，只活在进程内存里。
/// 它回答的问题是"这次 PTApply 是前台变了引起的，还是别的原因引起的"。
/// 前台没变 -> 路由不是我们该管的，返回。SpringBoard 重启后为 nil，
/// 第一次必然视为"变了"，此时路由本来也刚重置，重新切一次是对的。
static NSString *gLastBundleID = nil;

void PTApply(void) {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ PTApply(); });
        return;
    }
    PTApplyOnce(YES);
}

void PTRestoreNow(void) {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ PTRestoreNow(); });
        return;
    }
    PTRestoreEx(@"CC 默认", YES);
}

static void PTApplyOnce(BOOL allowRecheck) {
    PTFrontState st = PTFrontStateCurrent();

    if (st == PTFrontStateLocked) return;

    if (st == PTFrontStateControlCenter ||
        st == PTFrontStateNotificationCenter ||
        st == PTFrontStateSwitcher) {
        // 三者都是"App 还在、只是被盖住"：一律不动路由。
        // 控制中心收起时 window 可能滞后于前台变化，所以只对它补判一次，不循环、不轮询。
        if (allowRecheck && st == PTFrontStateControlCenter) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ PTApplyOnce(NO); });
        }
        return;
    }

    if (st == PTFrontStateHome) {
        gLastBundleID = nil;   // 回到桌面，下一次进任何 App 都算"换了前台"
        PTRestore(@"桌面");
        return;
    }

    NSString *bid = PTFrontBundleID();
    if (!bid.length || [bid isEqualToString:@"com.apple.springboard"]) return;

    // 前台是否真的换过 —— 本函数后面所有 pick 动作的唯一前提
    BOOL frontChanged = ![bid isEqualToString:gLastBundleID];
    gLastBundleID = bid;

    PTConfig *cfg = [PTConfig shared];
    NSString *want = [cfg uidFor:bid];

    if (!want.length) {
        PTRestore([NSString stringWithFormat:@"进 %@", bid]);   // 没配置的 App：走回快照
        return;
    }

    // 已在目标：前台换了才记一行（对照组）；前台没换则完全静默 —— 这是高频路径，
    // 下拉通知、锁屏解锁都会走到，记下来只会把日志淹掉。
    NSString *cur = PTCurrentUID();
    if ([cur isEqualToString:want]) {
        if (frontChanged) PTLog(@"前台 %@ 已在 %@，无需切换", bid, want);
        return;
    }

    // 前台没变：路由现在不是记忆值，但那是外部事件改的（CarPlay 接入、蓝牙断开、
    // 来电、系统音量面板手改），不归我们管，不抢。这一行是 0.3.2 判据的唯一观测点。
    if (!frontChanged) {
        PTLog(@"%@ 前台未变(当前 %@)，不抢", bid, cur ?: @"?");
        return;
    }

    if (cur.length) [cfg setRestoreSnapshot:cur name:PTCurrentName()];
    [cfg setActiveBundleID:bid];
    PTLog(@"前台 %@ → %@", bid, want);
    PTPickUID(want);
}

#pragma mark - 配置

@implementation PTConfig

+ (instancetype)shared {
    static id inst; static dispatch_once_t once;
    dispatch_once(&once, ^{ inst = [[self alloc] init]; });
    return inst;
}

/// 每次现读：主插件与 CC bundle 各自一份单例，现读保证看到对方刚写的值。
- (NSMutableDictionary *)load {
    NSDictionary *raw = [NSDictionary dictionaryWithContentsOfFile:PTAudioRouteConfigPath];
    return [raw isKindOfClass:[NSDictionary class]] ? [raw mutableCopy] : [NSMutableDictionary dictionary];
}

- (NSString *)uidFor:(NSString *)bundleID {
    if (!bundleID.length) return nil;
    id e = [self load][bundleID];
    id u = [e isKindOfClass:[NSDictionary class]] ? e[@"uid"] : nil;
    return [u isKindOfClass:[NSString class]] ? u : nil;
}

- (NSString *)nameFor:(NSString *)bundleID {
    if (!bundleID.length) return nil;
    id e = [self load][bundleID];
    id n = [e isKindOfClass:[NSDictionary class]] ? e[@"name"] : nil;
    return [n isKindOfClass:[NSString class]] ? n : nil;
}

- (void)setUID:(NSString *)uid name:(NSString *)name for:(NSString *)bundleID {
    if (!bundleID.length || !uid.length) return;
    NSMutableDictionary *all = [self load];
    all[bundleID] = @{ @"uid": uid, @"name": name.length ? name : uid };
    [all writeToFile:PTAudioRouteConfigPath atomically:YES];
    PTLog(@"配置 %@ -> %@ (%@)", bundleID, name.length ? name : uid, uid);
}

- (void)removeFor:(NSString *)bundleID {
    if (!bundleID.length) return;
    NSMutableDictionary *all = [self load];
    if (!all[bundleID]) return;
    [all removeObjectForKey:bundleID];
    [all writeToFile:PTAudioRouteConfigPath atomically:YES];
    PTLog(@"配置 %@ -> 默认", bundleID);
}

#pragma mark 快照 / 生效 App

- (NSDictionary *)restoreSnapshot {
    id e = [self load][kKeyRestore];
    return [e isKindOfClass:[NSDictionary class]] ? e : nil;
}

- (void)setRestoreSnapshot:(NSString *)uid name:(NSString *)name {
    if (!uid.length) return;
    NSMutableDictionary *all = [self load];
    all[kKeyRestore] = @{ @"uid": uid, @"name": name.length ? name : uid };
    [all writeToFile:PTAudioRouteConfigPath atomically:YES];
    PTLog(@"快照 %@ (%@)", name.length ? name : uid, uid);
}

- (void)clearRestore {
    NSMutableDictionary *all = [self load];
    if (!all[kKeyRestore]) return;
    [all removeObjectForKey:kKeyRestore];
    [all writeToFile:PTAudioRouteConfigPath atomically:YES];
}

- (NSString *)activeBundleID {
    id v = [self load][kKeyActive];
    return [v isKindOfClass:[NSString class]] ? v : nil;
}

- (void)setActiveBundleID:(NSString *)bid {
    if (!bid.length) return;
    NSMutableDictionary *all = [self load];
    all[kKeyActive] = bid;
    [all writeToFile:PTAudioRouteConfigPath atomically:YES];
}

- (void)clearActive {
    NSMutableDictionary *all = [self load];
    if (!all[kKeyActive]) return;
    [all removeObjectForKey:kKeyActive];
    [all writeToFile:PTAudioRouteConfigPath atomically:YES];
}

@end
