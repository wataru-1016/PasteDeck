#!/bin/bash
# PasteDeck.app をビルドする（フル Xcode 不要・Command Line Tools のみで動作）
set -euo pipefail

cd "$(dirname "$0")/.."

# swift build は、リンクした SDK の版として対応 OS の版（14.0）を実行ファイルに記録する。
# macOS はこの値を見て標準部品の見た目を決めるため、そのままでは macOS 26 以降でも
# ボタンやスイッチが古い見た目で動く。実際の SDK の版をリンカへ渡して直す（対応 OS は変えない）
MIN_OS_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' Resources/Info.plist)"
SDK_VERSION="$(xcrun --sdk macosx --show-sdk-version)"

echo "==> リリースビルド（macOS SDK ${SDK_VERSION}）"
swift build -c release --product PasteDeck \
    -Xlinker -platform_version -Xlinker macos \
    -Xlinker "$MIN_OS_VERSION" -Xlinker "$SDK_VERSION"

APP="build/PasteDeck.app"
echo "==> ${APP} を作成"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/PasteDeck "$APP/Contents/MacOS/PasteDeck"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# 外観ごとに変わるアイコン。変換済みを置くのは、変換（scripts/build-icon.sh）にフル Xcode が要るため
cp Resources/Assets.car "$APP/Contents/Resources/Assets.car"

echo "==> ad-hoc 署名"
codesign --force --sign - "$APP"

echo "==> 完了: $APP"
echo "    open $APP で起動できます"
