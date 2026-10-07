#!/bin/zsh
# Packages build/SoundSplit.app into dist/SoundSplit-<version>.dmg: the app, an /Applications
# link, the Night glass background and a fixed Finder layout (written by dmg-layout.py, no
# AppleScript / Finder automation). Compressed ULFO (LZFSE), ad-hoc signed.
#
#   zsh scripts/build.sh --release && zsh scripts/make-dmg.sh
set -euo pipefail
project_dir="${0:A:h:h}"
app="$project_dir/build/SoundSplit.app"
[[ -d "$app" ]] || { print -u2 "No $app — run scripts/build.sh --release first"; exit 1; }
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")"
volname="SoundSplit"
dist_dir="$project_dir/dist"
dmg="$dist_dir/SoundSplit-$version.dmg"
work="$(mktemp -d "${TMPDIR:-/tmp}/soundsplit-dmg.XXXXXX")"
mount_point=""
cleanup() {
    [[ -n "$mount_point" ]] && hdiutil detach "$mount_point" -quiet -force 2>/dev/null || true
    rm -rf "$work"
}
trap cleanup EXIT

background="$project_dir/Resources/DMG/background.tiff"
[[ -f "$background" ]] || swift "$project_dir/scripts/gen-dmg-background.swift"

# Stage: app, Applications link, hidden background folder, volume icon.
stage="$work/stage"
mkdir -p "$stage/.background"
ditto "$app" "$stage/SoundSplit.app"
ln -s /Applications "$stage/Applications"
cp "$background" "$stage/.background/background.tiff"
cp "$project_dir/Resources/AppIcon/AppIcon.icns" "$stage/.VolumeIcon.icns"

# Writable image first (layout is written into it), then compress.
size_mb=$(( $(du -sm "$stage" | awk '{print $1}') + 20 ))
hdiutil create -quiet -srcfolder "$stage" -volname "$volname" -fs HFS+ -format UDRW -size "${size_mb}m" "$work/rw.dmg"
# Hidden from Finder: never shows on the desktop or opens a window.
mkdir -p "$work/mnt"
mount_point="$(hdiutil attach -nobrowse -noautoopen -mountrandom "$work/mnt" "$work/rw.dmg" | awk -F'\t' '/Apple_HFS/ {print $NF}')"
[[ -d "$mount_point" ]] || { print -u2 "Could not mount $work/rw.dmg"; exit 1; }
python3 "$project_dir/scripts/dmg-layout.py" "$mount_point" "$volname"
# Custom volume icon: kHasCustomIcon (0x0400) in the root folder's FinderInfo flags.
xattr -wx com.apple.FinderInfo "0000000000000000040000000000000000000000000000000000000000000000" "$mount_point"
rm -rf "$mount_point/.fseventsd" "$mount_point/.Trashes"
sync
hdiutil detach -quiet "$mount_point"
mount_point=""

mkdir -p "$dist_dir"
rm -f "$dmg"
hdiutil convert -quiet "$work/rw.dmg" -format ULFO -o "$dmg"
codesign --force --sign - --identifier com.unlocalhosted.soundsplit.dmg "$dmg"
print "DMG: $dmg"
