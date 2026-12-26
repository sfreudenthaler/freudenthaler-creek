#!/bin/bash
# Builds BonairTV for this Mac and installs it in /Applications. Unlike the Apple TV install, it doesn't expire: the
# Mac build is signed with your team's certificate but carries no provisioning profile. See the README's Mac section.
#   --dmg   build tvos/build-mac/BonairTV-<version>.dmg to give to another Mac, instead of installing here
set -euo pipefail
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
cd "$(dirname "$0")"

if ! grep -qsE '^DEVELOPMENT_TEAM *= *[A-Z0-9]+' Local.xcconfig; then
    echo "Add DEVELOPMENT_TEAM = <your team id> to tvos/Local.xcconfig (Xcode → Settings → Accounts)." >&2
    exit 1
fi

dmg=false
[ "${1:-}" = "--dmg" ] && dmg=true

dest=/Applications/BonairTV.app
id=com.sfreudenthaler.bonairtv
if ! $dmg && [ -e "$dest" ] && [ "$(defaults read "$dest/Contents/Info" CFBundleIdentifier 2> /dev/null)" != "$id" ]; then
    echo "$dest is some other app; not replacing it." >&2
    exit 1
fi

# The new build is copied next to the installed one first (same folder, so moving it in is a rename) and the old one
# is removed only once the new one is in place.
new="${dest%/*}/.BonairTV-new.app"
old="${dest%/*}/.BonairTV-old.app"

log=$(mktemp)
stage=$(mktemp -d)
trap 'rm -rf "$log" "$stage" "$new"' EXIT
if ! xcodebuild -project BonairTV.xcodeproj -scheme BonairTV -configuration Release -destination 'platform=macOS' \
    -derivedDataPath build-mac clean build < /dev/null > "$log" 2>&1; then
    grep -m5 "error:" "$log" >&2 || tail -20 "$log" >&2
    exit 1
fi

app=build-mac/Build/Products/Release/BonairTV.app
if [ -e "$app/Contents/embedded.provisionprofile" ]; then
    echo "This build has a provisioning profile, so it would stop opening after 7 days. Not installing." >&2
    exit 1
fi

if $dmg; then
    version=$(defaults read "$PWD/$app/Contents/Info" CFBundleShortVersionString)
    ditto "$app" "$stage/BonairTV.app"
    # This copy may be published, so take out what identifies you: debug symbols hold paths in your home folder, and the
    # team certificate carries your Apple ID email.
    strip -S -x "$stage/BonairTV.app/Contents/MacOS/BonairTV" 2> "$log" || { cat "$log" >&2; exit 1; }
    codesign --force --sign - "$stage/BonairTV.app" 2> "$log" || { cat "$log" >&2; exit 1; }
    signature=$(codesign -dvv "$stage/BonairTV.app" 2>&1)
    if ! grep -q '^Signature=adhoc' <<< "$signature" || grep -q '^Authority=' <<< "$signature" ||
        grep -rqaF "$HOME/" "$stage/BonairTV.app"; then
        echo "The DMG's app still carries your signature or home folder path. Not making it." >&2
        exit 1
    fi
    ln -s /Applications "$stage/Applications"
    cat > "$stage/If macOS won't open it.txt" <<'TXT'
To install, drag BonairTV onto Applications. It needs macOS 15 or later.

BonairTV isn't from the App Store, so the first time you open it macOS may say it can't check it for malicious software:
1. Click Done.
2. Open System Settings, then Privacy & Security, and scroll down to Security.
3. Click Open Anyway next to BonairTV, and enter your Mac password.

After that it opens normally.
TXT
    out="build-mac/BonairTV-$version.dmg"
    if ! hdiutil create -volname BonairTV -srcfolder "$stage" -ov -format UDZO "$out" > "$log" 2>&1; then
        cat "$log" >&2 # (it also prints a harmless deprecation warning, hence the log)
        exit 1
    fi
    echo "Made tvos/$out"
    exit 0
fi

rm -rf "$new" "$old" # (left by an interrupted run)
ditto "$app" "$new"

# Quit the installed copy (asking, so it stops its streams) and wait up to 20 s. Never force it: it may be mid-game.
if pgrep -qf "$dest/Contents/MacOS/BonairTV"; then
    osascript -e "quit app id \"$id\"" > /dev/null 2>&1 || true
    for _ in $(seq 40); do pgrep -qf "$dest/Contents/MacOS/BonairTV" || break; sleep 0.5; done
    if pgrep -qf "$dest/Contents/MacOS/BonairTV"; then
        echo "BonairTV is still open. Quit it and run this again; the installed app wasn't changed." >&2
        exit 1
    fi
fi

if [ -e "$dest" ]; then mv "$dest" "$old"; fi
if ! mv "$new" "$dest"; then
    if [ -e "$old" ]; then mv "$old" "$dest"; fi
    exit 1
fi
rm -rf "$old"
echo "BonairTV $(defaults read "$dest/Contents/Info" CFBundleShortVersionString) installed in /Applications"
