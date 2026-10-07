#!/bin/zsh
set -euo pipefail
project_dir="${0:A:h:h}"
# Debug (default): galleries, previews and fault flags compiled in.
# Release (`--release`): those compiled out, hardened runtime, entitlements.
configuration=debug
[[ "${1:-}" == "--release" ]] && configuration=release
swift_flags=(-O)
[[ $configuration == debug ]] && swift_flags+=(-D DEBUG)
build_dir="$project_dir/.build"
app_dir="$project_dir/build/SoundSplit.app"
mkdir -p "$build_dir" "$app_dir/Contents/MacOS"
# Sparkle (auto-updates): pinned release, fetched once into .build/vendor, never committed.
sparkle_dir="$("$project_dir/scripts/fetch-sparkle.sh")"
sdk_dir="$(xcrun --sdk macosx --show-sdk-path)"
xcrun clang++ -std=c++20 -fobjc-arc -O2 -mmacosx-version-min=26.0 -isysroot "$sdk_dir" \
    -c "$project_dir/Sources/Audio/AudioBridge.mm" -o "$build_dir/AudioBridge.o"
swift_files=("$project_dir"/Sources/**/*.swift)
xcrun swiftc -swift-version 6 "${swift_flags[@]}" -sdk "$sdk_dir" -target arm64-apple-macosx26.0 \
    -import-objc-header "$project_dir/Sources/Audio/AudioBridge.h" \
    "${swift_files[@]}" "$build_dir/AudioBridge.o" -lc++ \
    -F "$sparkle_dir" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
    -framework CoreAudio -framework Foundation -framework AppKit -framework SwiftUI -framework ServiceManagement -framework AVFoundation \
    -o "$app_dir/Contents/MacOS/SoundSplit"
# SwiftUI shaders: compile every .metal into the bundle's default.metallib (ShaderLibrary.default).
metal_files=("$project_dir"/Sources/**/*.metal(N))
if (( ${#metal_files} )); then
    mkdir -p "$app_dir/Contents/Resources"
    air_files=()
    for metal_file in "${metal_files[@]}"; do
        air_file="$build_dir/${metal_file:t:r}.air"
        xcrun -sdk macosx metal -std=metal3.1 -O3 -mmacosx-version-min=26.0 -c "$metal_file" -o "$air_file"
        air_files+=("$air_file")
    done
    xcrun -sdk macosx metallib "${air_files[@]}" -o "$app_dir/Contents/Resources/default.metallib"
fi
cp "$project_dir/Info.plist" "$app_dir/Contents/Info.plist"
mkdir -p "$app_dir/Contents/Resources"
cp "$project_dir/Resources/AppIcon/AppIcon.icns" "$app_dir/Contents/Resources/AppIcon.icns"
# Embed Sparkle.framework (ditto keeps its Versions/ symlinks intact).
rm -rf "$app_dir/Contents/Frameworks"
mkdir -p "$app_dir/Contents/Frameworks"
ditto "$sparkle_dir/Sparkle.framework" "$app_dir/Contents/Frameworks/Sparkle.framework"
# Prefer an existing development identity so privacy authorization can survive
# subsequent builds. The override supports another identity or explicit ad-hoc '-'.
sign_identity="${SOUNDSPLIT_SIGN_IDENTITY:-}"
if [[ -z "$sign_identity" ]]; then
    sign_identity="$(security find-identity -v -p codesigning | awk '/"Apple Development:/ {print $2; exit}')"
    sign_identity="${sign_identity:--}"
fi
# Sign inside-out: Sparkle's helpers, then the framework, then the app. Release keeps the
# hardened runtime on every Mach-O; ad-hoc ('-') when there is no identity.
sign_flags=(--force --sign "$sign_identity")
[[ $configuration == release ]] && sign_flags+=(--options runtime)
sparkle_embedded="$app_dir/Contents/Frameworks/Sparkle.framework/Versions/B"
codesign "${sign_flags[@]}" "$sparkle_embedded/XPCServices/Installer.xpc"
codesign "${sign_flags[@]}" --preserve-metadata=entitlements "$sparkle_embedded/XPCServices/Downloader.xpc"
codesign "${sign_flags[@]}" "$sparkle_embedded/Autoupdate"
codesign "${sign_flags[@]}" "$sparkle_embedded/Updater.app"
codesign "${sign_flags[@]}" "$app_dir/Contents/Frameworks/Sparkle.framework"
if [[ $configuration == release ]]; then
    entitlements="$project_dir/Resources/SoundSplit.entitlements"
    if [[ $sign_identity == - ]]; then
        # Ad-hoc signatures carry no Team ID, so the hardened runtime's library validation would
        # refuse to load the (equally ad-hoc) Sparkle.framework. Developer ID builds don't need this.
        entitlements="$build_dir/SoundSplit-adhoc.entitlements"
        cp "$project_dir/Resources/SoundSplit.entitlements" "$entitlements"
        /usr/libexec/PlistBuddy -c "Add :com.apple.security.cs.disable-library-validation bool true" "$entitlements"
    fi
    codesign "${sign_flags[@]}" --entitlements "$entitlements" \
        --identifier com.unlocalhosted.soundsplit "$app_dir"
else
    codesign "${sign_flags[@]}" --identifier com.unlocalhosted.soundsplit "$app_dir"
fi
print "Built ($configuration): $app_dir"
