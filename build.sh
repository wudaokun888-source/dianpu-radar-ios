#!/bin/bash
# 在 macOS（本机 Xcode 或 GitHub Actions 的 macos runner）上把 Sources/main.swift
# 直接编译成 .app 并打包成未签名 .ipa，不需要 .xcodeproj / 不需要开发者账号。
set -euo pipefail

EXEC_NAME="DianpuRadar"
APP_ID="com.baodan.radar.ios"
VERSION="1.20"
BUILD_NO="576"
MIN_IOS="15.0"

OUT="build"
PAYLOAD="$OUT/Payload"
APP="$PAYLOAD/${EXEC_NAME}.app"
IPA="${EXEC_NAME}-unsigned.ipa"

rm -rf "$OUT" "$IPA"
mkdir -p "$APP"

SDK_PATH="$(xcrun --sdk iphoneos --show-sdk-path)"
echo "==> SDK: $SDK_PATH"

echo "==> 编译 Swift（arm64, iOS $MIN_IOS）"
xcrun -sdk iphoneos swiftc \
  -parse-as-library \
  -O -whole-module-optimization \
  -sdk "$SDK_PATH" \
  -target "arm64-apple-ios${MIN_IOS}" \
  -framework UIKit -framework WebKit -framework Photos -framework SafariServices \
  -o "$APP/$EXEC_NAME" \
  Sources/main.swift

echo "==> 组装 .app"
cp Resources/Info.plist "$APP/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $APP_ID" "$APP/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NO" "$APP/Info.plist"
/usr/libexec/PlistBuddy -c "Set :MinimumOSVersion $MIN_IOS" "$APP/Info.plist"

SDK_VER="$(xcrun --sdk iphoneos --show-sdk-version)"
# iOS 安装必需的平台标识（缺了会「无法安装」）
/usr/libexec/PlistBuddy -c "Add :CFBundleSupportedPlatforms array" "$APP/Info.plist" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Add :CFBundleSupportedPlatforms:0 string iPhoneOS" "$APP/Info.plist" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Add :DTPlatformName string iphoneos" "$APP/Info.plist" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Add :DTPlatformVersion string $SDK_VER" "$APP/Info.plist" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Add :DTSDKName string iphoneos$SDK_VER" "$APP/Info.plist" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Set :DTPlatformVersion $SDK_VER" "$APP/Info.plist" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Set :DTSDKName iphoneos$SDK_VER" "$APP/Info.plist" 2>/dev/null || true

cp Assets/Icon-120.png "$APP/Icon-120.png"
cp Assets/Icon-180.png "$APP/Icon-180.png"
cp Assets/Icon-1024.png "$PAYLOAD/iTunesArtwork"

# 断网离线整包：把当前线上页一起打进 App，没网也能看活动日历与表格
if [ -f Offline/offline.html ]; then
  cp Offline/offline.html "$APP/offline.html"
  echo "==> 已打入离线页：$(wc -c < "$APP/offline.html") 字节"
else
  echo "!! 缺少 Offline/offline.html，断网只会显示重试页"
fi

# 加一个空的 PkgInfo，老版本 iOS 更稳
printf 'APPL????' > "$APP/PkgInfo"

echo "==> ad-hoc 签名（Sideloadly / AltStore 会重新签，这里只是让包结构更规整）"
codesign -f -s - "$APP" || echo "ad-hoc 签名跳过（不影响后续重签）"

echo "==> 自检"
/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$APP/Info.plist"
/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Info.plist"
/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP/Info.plist"
ls -l "$APP"

echo "==> 打包 ipa"
( cd "$OUT" && zip -qry "../$IPA" Payload )

ls -lh "$IPA"
echo "==> 完成：$IPA"
