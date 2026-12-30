#!/bin/bash
# Optional, for a free Apple account: rebuilds Docket from origin/main and installs it on your iPhone and iPad, so the
# 7-day profiles never run out. launchd runs it at 12:00 and 22:00 and whenever the Mac's network changes. It installs
# only when there is a reason: a new app/ on main, a device not yet installed by this job, or 3 days or less left;
# otherwise it exits after a git fetch. A device that can't be reached is logged, and notified (at most every 6 hours)
# once 3 days or less are left on it. The Mac app has no profile and needs none of this.
# First put the devices' UDIDs in ~/.config/docket/devices, one per line (`xcrun devicectl list devices`).
# `tools/reinstall.sh --install` (run from the repository) copies this script and app/Local.xcconfig and clones the
# repository to ~/.local/state/docket/ and writes the launchd job, which runs that copy: launchd may not read the
# Downloads folder. Run --install again after changing this script or Local.xcconfig.
set -uo pipefail
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin
CONF=~/.config/docket STATE=~/.local/state/docket
SRC=$STATE/src/Docket
APP=$SRC/app/build.noindex/Build/Products/Release-iphoneos/Docket.app
WIDGET=$APP/PlugIns/DocketWidget.appex
# Optional: a script that makes a device visible over Tailscale while this one runs (Xcode finds devices only on its own network;
# how: https://dev.to/kvnpt/how-to-remotely-iterate-deploy-your-sideloaded-ios-apps-over-tailnet-jak). Without it, nothing changes.
BRIDGE=~/.local/state/device-bridge/bridge.py
PLIST=~/Library/LaunchAgents/app.docket.reinstall.plist
mkdir -p "$CONF" "$STATE/src"

if [ "${1:-}" = --install ]; then   # 12:00 and 22:00 + on network change; a time missed in sleep runs on wake
  REPO=$(cd "$(dirname "$0")/.." && pwd)
  [ -s "$CONF/devices" ] || { echo "Put the devices' UDIDs in ~/.config/docket/devices first" >&2; exit 1; }
  cp "$0" "$STATE/reinstall.sh" && cp "$REPO/app/Local.xcconfig" "$CONF/" || exit 1
  [ -d "$SRC" ] || git clone -q "$(git -C "$REPO" remote get-url origin)" "$SRC" || exit 1
  [ "${2:-}" = --no-job ] && { echo "copied and cloned; no launchd job written"; exit; }
  cat > "$PLIST" <<PLISTEOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>app.docket.reinstall</string>
  <key>ProgramArguments</key><array><string>$STATE/reinstall.sh</string></array>
  <key>StartCalendarInterval</key><array>
    <dict><key>Hour</key><integer>12</integer><key>Minute</key><integer>0</integer></dict>
    <dict><key>Hour</key><integer>22</integer><key>Minute</key><integer>0</integer></dict>
  </array>
  <key>WatchPaths</key><array><string>/Library/Preferences/SystemConfiguration</string></array>
  <key>ThrottleInterval</key><integer>300</integer>
  <key>StandardOutPath</key><string>$STATE/launchd.log</string>
  <key>StandardErrorPath</key><string>$STATE/launchd.log</string>
</dict></plist>
PLISTEOF
  launchctl bootout "gui/$(id -u)" "$PLIST" 2>/dev/null
  launchctl bootstrap "gui/$(id -u)" "$PLIST" && echo "launchd job installed: daily at 12:00 and 22:00, and on network changes"
  exit
fi

# While the Mac is locked, macOS does not let Xcode read its login from the keychain: it says "No Accounts", and can make no new profile.
locked() { /usr/sbin/ioreg -n Root -d1 -a | grep -A1 CGSSessionScreenIsLocked | grep -q '<true/>'; }
# The work is done by a second copy of this script. When that one ends with 75 (no new profile, as the Mac is locked), this one waits for
# the Mac to be unlocked and starts it again; meanwhile nothing holds the bridge, which other apps' jobs use too.
if [ "${1:-}" != --once ]; then
  "$0" --once; code=$?
  [ $code = 75 ] || exit $code
  for _ in $(seq 540); do   # 9 hours: then the next run is near
    locked || exec "$0" --once
    sleep 60
  done
  exit 1
fi

LOCKED="The Mac is locked, so Xcode cannot make new profiles: unlock it, and they are made"
log() { echo "$(date '+%F %T') $*" >> "$STATE/reinstall.log"; }
secs() { TZ=UTC date -j -f %Y-%m-%dT%H:%M:%SZ "$1" +%s; }   # a profile's ExpirationDate
name() { xcrun devicectl list devices 2>/dev/null | grep "$1" | awk -F'  +' '{print $1}'; }
# a device with no expiry yet (installed by hand before this job) counts as 7 days left, so it does not notify at once
days_left() { local e; e=$(cat "$STATE/expiry.$1" 2>/dev/null) && echo $(( ($(secs "$e") - $(date +%s)) / 86400 )) || echo 7; }
FAILED=0
SOON=3   # days left at which a device must be reinstalled, and an unreachable one notifies
fail() {   # fail UDID MESSAGE: logs, notifies (at most every 6 h) when SOON days or less are left, and carries on
  local left; left=$(days_left "$1"); FAILED=1
  log "$1 failed ($left days left): $2"
  if [ "$left" -le $SOON ] && [ -z "$(find "$STATE/notified.$1" -mmin -360 2>/dev/null)" ]; then
    touch "$STATE/notified.$1"
    osascript -e "display notification \"$2\" with title \"Docket on $(name "$1") expires in $left day$([ "$left" = 1 ] || echo s)\" subtitle \"The reinstall failed\""
  fi
}
fail_all() { for d in "${DEVICES[@]}"; do fail "$d" "$1"; done; exit "${2:-1}"; }
# a build that failed: because of the lock, or for a reason of its own?
no_login() { locked && tail -n 300 "$STATE/build.log" | grep -q "No Accounts"; }
fail_build() { no_login && fail_all "$LOCKED" 75; fail_all "$1"; }
# profile FILE KEY: a key of the provisioning profile inside the app or the widget
profile() { security cms -D -i "$1" 2>/dev/null | plutil -extract "$2" raw - 2>/dev/null; }
build() {   # build DESTINATION; always lets Xcode make profiles and register the device
  (cd "$SRC" && xcodegen -s app/project.yml && xcodebuild -project app/Docket.xcodeproj -scheme Docket \
    -destination "$1" -configuration Release -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
    -derivedDataPath app/build.noindex build) >> "$STATE/build.log" 2>&1
}
# With no device registered ("Your team has no devices") only a build that names one works: it registers it again.
build_any() {
  build generic/platform=iOS && return
  for d in "${UP[@]}"; do bridge "$d"; build "id=$d" && return; done
  return 1
}
left() { echo $(( $(secs "$(profile "$1/embedded.mobileprovision" ExpirationDate)") - $(date +%s) )); }
names() { security cms -D -i "$APP/embedded.mobileprovision" 2>/dev/null | plutil -extract ProvisionedDevices xml1 -o - - | grep -q "$1"; }

# The bridge serves one device at a time, so call this again before each use of a device.
bridge() { [ ! -f "$BRIDGE" ] || /usr/bin/python3 "$BRIDGE" start "$1" $$ >> "$STATE/build.log" 2>&1; }
# The Mac can miss a device for a few seconds, so look up to 5 times.
up() {
  bridge "$1"
  for try in 1 2 3 4 5; do
    xcrun devicectl list devices 2>/dev/null | grep "$1" | grep -qwE "connected|available" && return
    [ $try = 5 ] || sleep 5
  done
  return 1
}

DEVICES=()
while read -r d; do [ -n "$d" ] && DEVICES+=("$d"); done < "$CONF/devices" 2>/dev/null
[ ${#DEVICES[@]} -gt 0 ] || { log "no devices in ~/.config/docket/devices"; exit 1; }
# Install only where there is a reason: a new app/ on main, never installed by this job, or SOON days or less left.
git -C "$SRC" fetch -q origin || fail_all "Could not fetch main from GitHub"
NEW=$(git -C "$SRC" rev-parse --short origin/main:app)   # the app folder's tree: a server or log commit installs nothing
NEED=()
for d in "${DEVICES[@]}"; do
  [ "$(cat "$STATE/commit.$d" 2>/dev/null)" != "$NEW" ] || [ "$(days_left "$d")" -le $SOON ] && NEED+=("$d")
done
[ ${#NEED[@]} -gt 0 ] || exit 0
UP=()
for d in "${NEED[@]}"; do
  if up "$d"; then UP+=("$d")
  else fail "$d" "$(name "$d") was not reachable: put the Mac (and the iPad) on the iPhone's hotspot, or plug in the cable"; fi
done
[ ${#UP[@]} -gt 0 ] || exit 1

# Build main as pushed, never half-done work in the repository's own folder.
git -C "$SRC" checkout -q --detach origin/main || fail_all "Could not check out main"
cp "$CONF/Local.xcconfig" "$SRC/app/" || fail_all "Local.xcconfig is missing: run tools/reinstall.sh --install"

build_any || fail_build "The build failed (see ~/.local/state/docket/build.log)"
# On a free account a device's registration lapses after 7 days too: if the app's profile does not name a device,
# build naming it, which registers it again.
for d in "${UP[@]}"; do
  names "$d" && continue
  log "the app's profile does not name $d: building for it"
  bridge "$d"; build "id=$d" || fail_build "The build failed (see ~/.local/state/docket/build.log)"
done
# Xcode may reuse profiles made days ago: if either has under 6 days left, put both aside and build again. When no new ones can be
# made (Xcode is signed out, say), the old ones go back, and new work is still installed with them. The same while the Mac is locked.
STALE= WAIT=
if [ "$(left "$APP")" -lt $((6 * 86400)) ] || [ "$(left "$WIDGET")" -lt $((6 * 86400)) ]; then
  STALE=1; locked && STALE=locked
fi
if [ "$STALE" = 1 ]; then
  log "a profile has under 6 days left: making new ones"
  profiles=~/Library/Developer/Xcode/UserData/Provisioning\ Profiles
  mkdir -p "$STATE/old"
  for f in "$APP" "$WIDGET"; do
    mv "$profiles/$(profile "$f/embedded.mobileprovision" UUID).mobileprovision" "$STATE/old/"
  done
  if build_any; then STALE=
  else
    no_login && STALE=locked
    mv "$STATE"/old/*.mobileprovision "$profiles/"
    build_any || fail_all "The build failed (see ~/.local/state/docket/build.log)"
  fi
  rm -rf "$STATE/old"
fi
# the earlier of the two expiries
a=$(profile "$APP/embedded.mobileprovision" ExpirationDate) w=$(profile "$WIDGET/embedded.mobileprovision" ExpirationDate)
expiry=$([ "$(secs "$a")" -le "$(secs "$w")" ] && echo "$a" || echo "$w")
# On weak Wi-Fi most tries fail at once and a later one goes through, so try up to 6 times.
put() {
  bridge "$1"
  for try in 1 2 3 4 5 6; do
    xcrun devicectl device install app --device "$1" "$APP" --timeout 120 >> "$STATE/build.log" 2>&1 && return
    [ $try = 6 ] || sleep 5
  done
  return 1
}
for d in "${UP[@]}"; do
  if ! names "$d"; then fail "$d" "The profile does not name $(name "$d") (see ~/.local/state/docket/build.log)"; continue; fi
  if put "$d"; then
    echo "$expiry" > "$STATE/expiry.$d"; echo "$NEW" > "$STATE/commit.$d"
    log "$d: installed main $(git -C "$SRC" rev-parse --short HEAD) on try $try; runs until $expiry"
    [ -n "$STALE" ] || continue
    if [ "$STALE" = 1 ]; then fail "$d" "No new profile: is Xcode signed in? (see ~/.local/state/docket/build.log)"
    elif [ "$(days_left "$d")" -le $SOON ]; then fail "$d" "$LOCKED"; WAIT=1; fi   # with more days left there is time
  else
    fail "$d" "Installing failed 6 times: move $(name "$d") closer to the router (see ~/.local/state/docket/build.log)"
  fi
done
[ -z "$WAIT" ] || exit 75
exit $FAILED
