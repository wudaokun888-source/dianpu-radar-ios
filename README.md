# 电商雷达 · iOS 版（GitHub Actions 自动出 ipa）

原生壳 + GitHub 的 macOS 机器自动编译，**不需要 Mac、不需要 99 美元的开发者账号**，产出一个未签名 `.ipa`，用电脑上的 Sideloadly / AltStore 用你自己的 Apple ID 签名装到 iPhone 上。

线上 H5 是唯一内容源，App 只是壳：**内容更新不需要重新装 App**。

---

## 一、出 ipa

推代码到 `main`，或仓库 Actions → Build IPA → Run workflow，2–4 分钟后在本次运行的 Artifacts 下载 `DianpuRadar-ipa.zip`，解压得到 `DianpuRadar-unsigned.ipa`。

## 二、装到 iPhone（Windows 电脑）

1. 装 **Sideloadly**（https://sideloadly.io ，免费）和 **iTunes**（微软商店版就行，提供驱动）。
2. iPhone 用数据线连电脑，解锁并点「信任此电脑」。
3. Sideloadly：**IPA** 选解压出来的 `.ipa`；**Apple ID** 填你自己的 Apple ID；点 **Start**，按提示输密码（开了双重认证会要一次专用密码）。
4. iPhone：**设置 → 通用 → VPN 与设备管理 → 开发者应用**，点你的 Apple ID → **信任**。
5. 回到桌面，点「电商雷达」图标即可。

Mac 用户也可以直接用 Xcode：`Window → Devices and Simulators` 拖进去，或用 AltStore。

## 三、限制

- 免费 Apple ID 签的 App **7 天有效期**，过期打不开；重连电脑用 Sideloadly 再 Start 一次即可（本地数据和登录态不丢）。
- 一个 Apple ID 同时最多 3 个自签 App。
- 这是**侧载**，不是上架 App Store。真上架需要开发者账号 + 审核，而且虚拟会员必须走苹果内购（抽 30%），个人收款码的卖法在 App Store 走不通。

## 四、这一版壳做了什么（v1.20 / build 576）

**和安卓端对齐**
- 全屏 WKWebView 加载线上 H5，无地址栏，左右侧滑返回，target=_blank 一律当前页打开。
- **原生登录桥**：H5 的 `cloudPost` 被接管为异步原生 POST（`AppBridge.postJsonAsync` → `window.webkit.messageHandlers.net`），彻底绕开 WebView 跨域，和安卓的 `Bridge.postJson` 效果一致；服务端地址仍由 H5 的 `localStorage['bd_auth'] / bd_cloud` 决定，换后端不用重装。
- **断网离线整包**：构建时把当时的线上页打进 App（`offline.html`），断网或 9 秒没响应就自动切到离线页，活动日历、表格照样能看。
- **9 秒看门狗**：加载卡住不会白屏。
- **CSV/课件导出**：blob 下载拦截后走 iOS 系统分享面板，可存「文件」或直接发微信。
- **收款码存相册**：H5 里的「保存收款码到相册」按钮调用原生存相册（需相册权限）。

**iOS 多出来的**
- 外站链接（淘宝规则、京东规则、小红书公告等）**自动用 Safari 打开**，不再在 WebView 里被拦或白屏。
- **下拉刷新**：离线页下拉会自动切回线上。
- 全屏 + 刘海安全区适配（`viewport-fit=cover`，内容不被状态栏压住）。

## 五、目录

```
Sources/main.swift          # 原生壳（UIKit + WebKit）
Resources/Info.plist        # 包名 com.baodan.radar.ios，1.20 / 576
Assets/Icon-120/180/1024.png
Offline/offline.html        # 打进 App 的离线整包（换新版时替换这个文件即可）
build.sh                    # swiftc 直接编译 + 组装 .app + 打 ipa
.github/workflows/build-ipa.yml
```
