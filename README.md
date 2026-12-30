按 App 指定音频输出路由。

## 功能
- 控制中心模块为当前 App 选择扬声器 / 蓝牙 / CarPlay，配置一次永久生效
- 退出该 App 自动恢复原路由；未配置的 App 完全不干预

## 组成
- SpringBoard 注入 dylib（Tweak/）
- 控制中心模块 bundle（CCModule/，安装到 /Library/ControlCenter/Bundles）
- 共享核心（Shared/）

## 安装
roothide 越狱，arm64 + arm64e 双架构，依赖 CCSupport (>= 1.3.12)。

---

## 仓库发布信息

- 版本：`0.3.4`
- Release 附件：`com.123bnb.ptaudioroute_0.3.4_iphoneos-arm64e.deb`
