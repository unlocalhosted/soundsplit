#!/bin/zsh
# Builds a release and everything to upload for it. Uploads nothing.
#
#   zsh scripts/release.sh 1.1.0
#
# 1. Sets CFBundleShortVersionString to <version>; CFBundleVersion goes up by one when the
#    version changes (Sparkle compares CFBundleVersion, so it must only ever increase).
#    Override with SOUNDSPLIT_BUILD_NUMBER=<n>.
# 2. scripts/build.sh --release (ad-hoc unless SOUNDSPLIT_SIGN_IDENTITY is set).
# 3. scripts/make-dmg.sh → dist/SoundSplit-<version>.dmg
# 4. Release notes: CHANGELOG.md's "## <version>" section → dist/SoundSplit-<version>.html
# 5. generate_appcast over dist/ → dist/appcast.xml, EdDSA-signed with the key in your login
#    keychain (see docs/RELEASING.md). Keep earlier DMGs in dist/ so it can add deltas.
set -euo pipefail
project_dir="${0:A:h:h}"
version="${1:-}"
[[ "$version" =~ '^[0-9]+\.[0-9]+\.[0-9]+$' ]] || { print -u2 "usage: scripts/release.sh <major.minor.patch>"; exit 64; }
plist="$project_dir/Info.plist"
feed_base="https://soundsplit.unlocalhosted.com"
dist_dir="$project_dir/dist"

# 1. Version. sed keeps Info.plist's one-line-per-key layout (PlistBuddy would reformat it).
current_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist")"
current_build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$plist")"
if [[ -n "${SOUNDSPLIT_BUILD_NUMBER:-}" ]]; then
    build="$SOUNDSPLIT_BUILD_NUMBER"
elif [[ "$version" == "$current_version" ]]; then
    build="$current_build"
else
    build=$(( current_build + 1 ))
fi
sed -i '' -E \
    -e "s#(<key>CFBundleShortVersionString</key><string>)[^<]*(</string>)#\1$version\2#" \
    -e "s#(<key>CFBundleVersion</key><string>)[^<]*(</string>)#\1$build\2#" "$plist"
print "Version $version (build $build)"

# 2–3. Build and package.
export SOUNDSPLIT_SIGN_IDENTITY="${SOUNDSPLIT_SIGN_IDENTITY:--}"
zsh "$project_dir/scripts/build.sh" --release
zsh "$project_dir/scripts/make-dmg.sh"
dmg="$dist_dir/SoundSplit-$version.dmg"

# 4. Release notes from the changelog (a small Markdown subset: paragraphs, "- " bullets, `code`).
notes="$dist_dir/SoundSplit-$version.html"
python3 - "$project_dir/CHANGELOG.md" "$version" "$notes" <<'PY'
import html, re, sys
changelog, version, out = sys.argv[1:]
section, inside = [], False
for line in open(changelog, encoding="utf-8").read().splitlines():
    if line.startswith("## "):
        if inside:
            break
        inside = line[3:].strip().lstrip("[").split("]")[0].split(" ")[0] == version
        continue
    if inside:
        section.append(line)
if not any(l.strip() for l in section):
    sys.exit(f"CHANGELOG.md has no '## {version}' section")
def inline(text):
    return re.sub(r"`([^`]+)`", r"<code>\1</code>", html.escape(text))
parts, bullets, para = [], [], []
def flush():
    if para:
        parts.append("<p>" + inline(" ".join(para)) + "</p>"); para.clear()
    if bullets:
        parts.append("<ul>" + "".join(f"<li>{inline(b)}</li>" for b in bullets) + "</ul>"); bullets.clear()
for line in section:
    s = line.strip()
    if s.startswith("- "):
        if para: flush()
        bullets.append(s[2:])
    elif not s:
        flush()
    else:
        if bullets: flush()
        para.append(s)
flush()
open(out, "w", encoding="utf-8").write("\n".join(parts) + "\n")
PY

# 5. Appcast.
sparkle_dir="$("$project_dir/scripts/fetch-sparkle.sh")"
"$sparkle_dir/bin/generate_appcast" \
    --download-url-prefix "$feed_base/" \
    --link "$feed_base" \
    --embed-release-notes \
    --maximum-deltas 3 \
    "$dist_dir"
appcast="$dist_dir/appcast.xml"
grep -q "sparkle:edSignature" "$appcast" || { print -u2 "appcast.xml has no EdDSA signature"; exit 1; }

print
print "Release $version (build $build) is ready. Nothing was uploaded."
print "Upload to $feed_base/ (same names, site root):"
for file in "$dmg" "$appcast" "$dist_dir"/*.delta(N); do
    print "  ${file#$project_dir/}  →  $feed_base/${file:t}"
done
print "Then commit Info.plist + CHANGELOG.md and tag v$version."
