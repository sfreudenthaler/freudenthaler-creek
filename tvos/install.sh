#!/bin/bash
# Builds BonairTV and installs it on every Apple TV paired with this Mac.
# A free Apple account signs apps for 7 days, so run this about once a week. See the README's Apple TV section.
set -euo pipefail
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
cd "$(dirname "$0")"

if ! grep -qsE '^DEVELOPMENT_TEAM *= *[A-Z0-9]+' Local.xcconfig; then
    echo "Add DEVELOPMENT_TEAM = <your team id> to tvos/Local.xcconfig (Xcode → Settings → Accounts)." >&2
    exit 1
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Paired Apple TVs as: devicectl identifier <tab> hardware UDID (what xcodebuild wants) <tab> name
xcrun devicectl list devices --json-output "$tmp/devices.json" > /dev/null
python3 -I - "$tmp/devices.json" > "$tmp/tvs.tsv" <<'PY'
import json, sys
for d in json.load(open(sys.argv[1]))["result"]["devices"]:
    hw = d.get("hardwareProperties", {})
    paired = d.get("connectionProperties", {}).get("pairingState") == "paired"
    if hw.get("platform") == "tvOS" and hw.get("reality") == "physical" and paired: # devicectl lists simulators too
        print(d["identifier"], hw.get("udid", ""), d.get("deviceProperties", {}).get("name", "Apple TV"), sep="\t")
PY
if [ ! -s "$tmp/tvs.tsv" ]; then
    echo "No paired Apple TVs. Pair each one once first (README, Apple TV section)." >&2
    exit 1
fi

app=build/Build/Products/Release-appletvos/BonairTV.app
action="clean build" # the first good build is clean, so every run re-signs with a fresh 7-day profile
installed=0
while IFS=$'\t' read -r id udid name; do
    if xcodebuild -project BonairTV.xcodeproj -scheme BonairTV -configuration Release -destination "id=$udid" \
        -derivedDataPath build -allowProvisioningUpdates -allowProvisioningDeviceRegistration $action \
        < /dev/null > "$tmp/build.log" 2>&1 &&
        xcrun devicectl device install app --device "$id" "$app" < /dev/null > "$tmp/install.log" 2>&1; then
        # Free-account signatures last 7 days; show when this one ends, so a reinstall is never a surprise.
        expires=$(security cms -D -i "$app/embedded.mobileprovision" 2> /dev/null |
            plutil -extract ExpirationDate raw -o - - 2> /dev/null || true)
        echo "$name: installed (stops opening after ${expires:-an unknown date})"
        installed=$((installed + 1))
        action=build
    else
        # Asleep, off the network, or a signing problem: report it and carry on with the rest.
        reason=$(grep -h -m1 -i "error" "$tmp/build.log" "$tmp/install.log" 2> /dev/null | head -1 | cut -c1-160 || true) # install.log is missing when the build failed
        echo "$name: skipped (${reason:-see xcodebuild output})"
    fi
done < "$tmp/tvs.tsv"

echo "Installed on $installed Apple TV(s)."
[ "$installed" -gt 0 ]
