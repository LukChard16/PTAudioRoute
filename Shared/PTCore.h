//
//  PTCore.h
//  PTAudioRoute 0.3.1
//
//  按 App 记忆音频输出。全部 API 已在 iOS 16.4.1 dyld 符号表确认：
//    切换      -[MPAVRoutingController pickRoute:]（0.1.x 真机验证过的同步 API）
//    控制中心  +[SBControlCenterController sharedInstance] -> -window
//    锁屏      +[SBLockScreenManager sharedInstance] -> -isUILocked
//    通知中心  +[SBCoverSheetPresentationManager sharedInstance] -> -isVisible
//    多任务    +[SBMainSwitcherControllerCoordinator sharedInstance] -> -isAnySwitcherVisible
//    桌面      -[SpringBoard isShowingHomescreen]
//
//  这五个状态是并列的独立判定：AX 侧同样是五个分开的方法
//  （_isShowingHomescreen: / _isCoverSheetVisible: / _isAppSwitcherVisible: …）。
//  通知中心与多任务下屏幕上同样没有 App 全屏，只看 isShowingHomescreen 会把它们当成桌面。
//

#ifndef PTCORE_H
#define PTCORE_H

#import <Foundation/Foundation.h>

FOUNDATION_EXPORT NSString *const PTAudioRouteConfigPath;

FOUNDATION_EXPORT void PTLog(NSString *fmt, ...);

/// 前台界面状态。五个状态源都是系统自己的判定（辅助功能服务用同一套），不是推断。
typedef NS_ENUM(NSInteger, PTFrontState) {
    PTFrontStateApp = 0,        // 某个 App 在前台
    PTFrontStateHome,           // 真桌面
    PTFrontStateControlCenter,  // 控制中心展开
    PTFrontStateNotificationCenter, // 通知中心 / 锁屏下拉（CoverSheet）
    PTFrontStateSwitcher,       // 多任务切换器
    PTFrontStateLocked,         // 锁屏
};

FOUNDATION_EXPORT PTFrontState PTFrontStateCurrent(void);

FOUNDATION_EXPORT NSString *PTFrontBundleID(void);

FOUNDATION_EXPORT NSArray *PTAvailableRoutes(void);
FOUNDATION_EXPORT NSString *PTRouteUID(id route);
FOUNDATION_EXPORT NSString *PTRouteName(id route);

FOUNDATION_EXPORT NSString *PTCurrentUID(void);
FOUNDATION_EXPORT NSString *PTCurrentName(void);
FOUNDATION_EXPORT BOOL PTPickUID(NSString *uid);

/// 按当前状态应用一次：
///   控制中心 / 通知中心 / 多任务 / 锁屏  -> 不动作
///   桌面 / 未配置的 App                -> 有快照且三道校验通过才恢复
///   已配置的 App                       -> 切到记忆设备，并记下切换前的快照
FOUNDATION_EXPORT void PTApply(void);

/// 立即执行一次恢复（CC 选「默认」时用）。显式指令，跳过「当前路由是否仍等于记忆」这道校验，
/// 只保留「快照设备在线」；否则用户手改过路由时会点了没反应。
FOUNDATION_EXPORT void PTRestoreNow(void);

@interface PTConfig : NSObject
+ (instancetype)shared;

- (NSString *)uidFor:(NSString *)bundleID;
- (NSString *)nameFor:(NSString *)bundleID;
- (void)setUID:(NSString *)uid name:(NSString *)name for:(NSString *)bundleID;
- (void)removeFor:(NSString *)bundleID;

// 保留键：快照（切到记忆设备前那一刻的路由）与生效 App，不参与 bundleID 查询
- (NSDictionary *)restoreSnapshot;
- (void)setRestoreSnapshot:(NSString *)uid name:(NSString *)name;
- (void)clearRestore;
- (NSString *)activeBundleID;
- (void)setActiveBundleID:(NSString *)bid;
- (void)clearActive;

@end

#endif
