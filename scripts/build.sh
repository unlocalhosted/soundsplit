#!/bin/zsh
set -euo pipefail
project_dir="${0:A:h:h}"
build_dir="$project_dir/.build"
app_dir="$project_dir/build/SoundSplit.app"
mkdir -p "$build_dir" "$app_dir/Contents/MacOS"
sdk_dir="$(xcrun --sdk macosx --show-sdk-path)"
xcrun clang++ -std=c++20 -fobjc-arc -O2 -mmacosx-version-min=26.0 -isysroot "$sdk_dir" \
    -c "$project_dir/Sources/Audio/AudioBridge.mm" -o "$build_dir/AudioBridge.o"
swift_files=("$project_dir"/Sources/**/*.swift)
xcrun swiftc -swift-version 6 -O -sdk "$sdk_dir" -target arm64-apple-macosx26.0 \
    -import-objc-header "$project_dir/Sources/Audio/AudioBridge.h" \
    "${swift_files[@]}" "$build_dir/AudioBridge.o" -lc++ \
    -framework CoreAudio -framework Foundation -framework AppKit -framework SwiftUI -framework ServiceManagement -framework AVFoundation \
    -o "$app_dir/Contents/MacOS/SoundSplit"
cp "$project_dir/Info.plist" "$app_dir/Contents/Info.plist"
# Prefer an existing development identity so privacy authorization can survive
# subsequent builds. The override supports another identity or explicit ad-hoc '-'.
sign_identity="${SOUNDSPLIT_SIGN_IDENTITY:-${SPLITSOUND_SIGN_IDENTITY:-}}"
if [[ -z "$sign_identity" ]]; then
    sign_identity="$(security find-identity -v -p codesigning | awk '/"Apple Development:/ {print $2; exit}')"
    sign_identity="${sign_identity:--}"
fi
codesign --force --sign "$sign_identity" --identifier dev.local.SplitSound "$app_dir"
print "Built: $app_dir"
