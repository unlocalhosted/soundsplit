#!/bin/zsh
# Fetches (or reuses) the pinned Sparkle 2 release into .build/vendor/Sparkle-<version>/.
# Source: the official GitHub release asset only, checked against a pinned SHA-256.
# Prints the extracted directory (Sparkle.framework, bin/generate_keys, bin/generate_appcast, ...).
set -euo pipefail
project_dir="${0:A:h:h}"
sparkle_version="2.10.0"
sparkle_sha256="c2bf58aa8387266ac179357b1415d6f2635f044da8be41042af32425dae6da0c"
archive_name="Sparkle-$sparkle_version.tar.xz"
url="https://github.com/sparkle-project/Sparkle/releases/download/$sparkle_version/$archive_name"
vendor_dir="$project_dir/.build/vendor"
dest_dir="$vendor_dir/Sparkle-$sparkle_version"
archive="$vendor_dir/$archive_name"

if [[ -f "$dest_dir/.verified" && -d "$dest_dir/Sparkle.framework" ]]; then
    print -r -- "$dest_dir"
    exit 0
fi
mkdir -p "$vendor_dir"
if [[ ! -f "$archive" ]]; then
    print -u2 "Downloading $url"
    curl --fail --location --silent --show-error --proto '=https' --output "$archive.partial" "$url"
    mv "$archive.partial" "$archive"
fi
actual="$(shasum -a 256 "$archive" | awk '{print $1}')"
if [[ "$actual" != "$sparkle_sha256" ]]; then
    rm -f "$archive"
    print -u2 "Sparkle archive checksum mismatch: expected $sparkle_sha256, got $actual"
    exit 1
fi
rm -rf "$dest_dir"
mkdir -p "$dest_dir"
tar -xJf "$archive" -C "$dest_dir"
[[ -d "$dest_dir/Sparkle.framework" ]] || { print -u2 "Sparkle.framework missing from $archive_name"; exit 1; }
touch "$dest_dir/.verified"
print -r -- "$dest_dir"
