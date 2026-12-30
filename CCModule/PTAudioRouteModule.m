//
//  PTRouteModule.m
//  PTAudioRouteCC 0.3.1
//
//  控制中心 1x1。继承系统公开类 CCUIToggleModule，与真机正常显示的
//  CCSIM / CCVPN / CCRespring 完全同一套：
//   - iconGlyph 用 imageNamed:inBundle: （让系统按屏幕倍率挑图）
//   - setSelected: 处理点击，弹 UIAlertController
//   - 点击即切：写配置后当场 pickRoute:，不等任何通知
//
//  0.3.1 起：选设备时把"切换前那一刻的路由"存成快照，
//  退出该 App 时由 PTCore 的状态机恢复，不会把扬声器带去下一个 App。
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "PTCore.h"

// CCUIToggleModule 是 ControlCenterUIKit 私有类，无公开头文件。
// 符号表已确认这些 selector。
@interface CCUIToggleModule : NSObject
- (UIImage *)iconGlyph;
- (void)setSelected:(BOOL)selected;
- (BOOL)isSelected;
@end

static UIViewController *PTPresenter(void) {
    for (UIWindow *win in [[UIApplication sharedApplication] windows]) {
        if (![win isKeyWindow]) continue;
        UIViewController *vc = [win rootViewController];
        while (vc.presentedViewController) vc = vc.presentedViewController;
        return vc;
    }
    return nil;
}

static void PTPresentAlert(UIViewController *presenter, NSString *title, NSString *message) {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title
                                                              message:message
                                                       preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
    [presenter presentViewController:a animated:YES completion:nil];
}

@interface PTRouteModule : CCUIToggleModule
@end

@implementation PTRouteModule

- (UIImage *)iconGlyph {
    return [UIImage imageNamed:@"icon"
                     inBundle:[NSBundle bundleForClass:[self class]]
compatibleWithTraitCollection:nil];
}

// 动作按钮，不是状态开关：永远不显示选中态，图标也就不会消失。
- (BOOL)isSelected { return NO; }

- (void)setSelected:(BOOL)selected {
    NSString *bid = PTFrontBundleID();
    UIViewController *presenter = PTPresenter();
    if (!presenter) { PTLog(@"CC 找不到可弹窗的控制器"); return; }

    if (!bid.length || [bid isEqualToString:@"com.apple.springboard"]) {
        PTLog(@"CC 点击时无前台 App");
        PTPresentAlert(presenter, @"音频路由", @"请先打开一个 App，再从这里选择它的输出设备。");
        return;
    }

    PTConfig *cfg = [PTConfig shared];
    NSString *curUID = [cfg uidFor:bid];

    UIAlertController *alert =
        [UIAlertController alertControllerWithTitle:bid
                                            message:@"为该 App 选择音频输出"
                                     preferredStyle:UIAlertControllerStyleAlert];

    for (id route in PTAvailableRoutes()) {
        NSString *uid = PTRouteUID(route);
        NSString *name = PTRouteName(route);
        if (!uid.length) continue;

        NSString *label = [uid isEqualToString:curUID] ? [@"✓ " stringByAppendingString:name] : name;
        [alert addAction:[UIAlertAction actionWithTitle:label
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *a) {
            // 快照 = 切换前那一刻的系统路由。退出该 App 后由状态机恢复到它。
            NSString *before = PTCurrentUID();
            if (before.length && ![before isEqualToString:uid]) {
                [cfg setRestoreSnapshot:before name:PTCurrentName()];
                [cfg setActiveBundleID:bid];
            }
            [cfg setUID:uid name:name for:bid];
            BOOL ok = PTPickUID(uid);   // 点击即切，不等通知
            PTLog(@"CC %@ 选 %@ pick=%@", bid, name, ok ? @"YES" : @"NO");
        }]];
    }

    [alert addAction:[UIAlertAction actionWithTitle:@"默认（交给系统）"
                                              style:UIAlertActionStyleDestructive
                                            handler:^(UIAlertAction *a) {
        PTRestoreNow();          // 先恢复（此时该 App 的记忆还在，校验才有依据）
        [cfg removeFor:bid];     // 再删配置
        PTLog(@"CC %@ -> 默认", bid);
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消"
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];

    [presenter presentViewController:alert animated:YES completion:nil];
}

@end
