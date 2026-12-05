#!/bin/bash
# Usage: hidden-sill.sh build | start | pid | capture <directory> | stop
#
# Builds this checkout's Sill and runs it as a hidden instance (Sill/Utils/HiddenInstance.swift): its bar and popups
# are below the desktop picture, so the maintainer's screen, pointer and keyboard focus are left alone, and its windows
# can still be captured one at a time. Each checkout, such as a worktree, has its own instance, so several can run at
# once next to the maintainer's Sill.
#
# build    Builds into build/ and signs it with the certificate of the maintainer's Sill, so the calendar access already
#          granted to it applies and no permission prompt shows. That Sill is the running one outside this checkout, or
#          SILL_INSTALLED_APP when it is set.
# start    Starts the instance with its files in build/hidden-sill, its config in
#          build/hidden-sill/config/sill/config.toml, and prints its pid. A missing config is written with every widget
#          on the bar, so each widget's popup can be opened; the instance reads the config again when it is edited.
# pid      Prints the instance's pid, for SILL_PID with axpress and axscroll.
# capture  Captures each of the instance's windows on screen into <directory>/<window number>.png, over the desktop
#          picture that the instance puts behind them, so their glass shows it. Each capture is cropped to what the
#          window draws: a popup's window covers the screen and is transparent outside the popup. A capture shows the
#          moment it is taken, so something shown only briefly, such as an overlay scroll bar after a popup opens, can be
#          missed; capture several times before deciding it does not show.
# stop     Quits the instance.
set -euo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
app="$root/build/Build/Products/Release/Sill.app"
state="$root/build/hidden-sill"
tools="$root/build/verify-tools"

running_pid() {
    pgrep -f "^$app/Contents/MacOS/Sill" || true
}

require_pid() {
    local pid
    pid=$(running_pid)
    if [ -z "$pid" ]; then
        echo "The hidden instance is not running; start it with: $0 start" >&2
        exit 1
    fi
    echo "$pid"
}

# The maintainer's Sill: SILL_INSTALLED_APP, or the app of the running Sill that is not a build of a checkout, such as
# another worktree's hidden instance.
installed_app() {
    if [ -n "${SILL_INSTALLED_APP:-}" ]; then
        echo "$SILL_INSTALLED_APP"
        return
    fi
    local app
    app=$(ps -axo command= | sed -n 's|^\(/.*\.app\)/Contents/MacOS/Sill$|\1|p' | grep -v '/build/Build/Products/' | head -1)
    if [ -z "$app" ]; then
        echo "The maintainer's Sill is not running; set SILL_INSTALLED_APP to its app" >&2
        exit 1
    fi
    echo "$app"
}

# The SHA-1 of the maintainer's Sill's signing certificate, from its designated requirement. Signing with a different
# certificate would make the calendar access a new request.
installed_certificate() {
    local installed
    installed=$(installed_app)
    local requirement
    requirement=$(codesign -dr - "$installed" 2>&1) || {
        echo "Cannot read the signature of $installed; set SILL_INSTALLED_APP to the installed Sill" >&2
        exit 1
    }
    local hash
    hash=$(sed -n 's/.*certificate leaf = H"\([0-9a-f]*\)".*/\1/p' <<<"$requirement")
    if [ -z "$hash" ]; then
        echo "$installed is not signed with a certificate leaf requirement: $requirement" >&2
        exit 1
    fi
    echo "$hash"
}

case "${1:-}" in
build)
    identity=$(installed_certificate)
    xcodebuild -project "$root/Sill.xcodeproj" -scheme Sill -configuration Release -derivedDataPath "$root/build" \
        CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$identity" DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= \
        ENABLE_HARDENED_RUNTIME=YES CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO build -quiet
    mkdir -p "$tools"
    for tool in axpress axscroll windows trim composite; do
        swiftc -o "$tools/$tool" "$root/scripts/verify/$tool.swift"
    done
    echo "Built $app and the tools in $tools"
    ;;
start)
    if [ -n "$(running_pid)" ]; then
        echo "The hidden instance is already running: pid $(running_pid)" >&2
        exit 1
    fi
    mkdir -p "$state/config/sill"
    # Every widget that MenuBarView.buildView knows, so that each can be checked. Sill writes its own default config,
    # with only the battery and the time, when none exists.
    if [ ! -e "$state/config/sill/config.toml" ]; then
        cat >"$state/config/sill/config.toml" <<'EOF'
theme = "system" # system, light, dark

[widgets]
displayed = [
    "default.frontapp",
    "default.nowplaying",
    "default.usage-codexbar",
    "default.usage-cliproxy",
    "default.volume",
    "default.battery",
    "default.time"
]
EOF
    fi
    # open, rather than running the executable from this shell, so that Sill itself is responsible for its calendar
    # access instead of the app the shell runs in. -g keeps it from coming to the front.
    open -g -n --env SILL_HIDDEN_INSTANCE="$state" --env XDG_CONFIG_HOME="$state/config" "$app"
    for _ in $(seq 50); do
        pid=$(running_pid)
        if [ -n "$pid" ]; then
            echo "$pid"
            exit 0
        fi
        sleep 0.1
    done
    echo "The hidden instance did not start" >&2
    exit 1
    ;;
pid)
    require_pid
    ;;
capture)
    directory="${2:?Usage: $0 capture <directory>}"
    pid=$(require_pid)
    mkdir -p "$directory"
    windows=$("$tools/windows" "$pid" | awk '$7 == "on"')
    # The desktop picture is the instance's only window at the lowest level (HiddenInstance.placeWallpaper).
    lowest=$(sort -n -k2 <<<"$windows" | awk 'NR == 1 { print $2 }')
    wallpaper=$(awk -v layer="$lowest" '$2 == layer { print $1 }' <<<"$windows")
    if [ -z "$wallpaper" ] || [ "$(wc -l <<<"$wallpaper")" -ne 1 ] || [ "$(wc -l <<<"$windows")" -lt 2 ]; then
        echo "The instance shows no desktop picture behind its windows; its log says why" >&2
        exit 1
    fi
    awk -v wallpaper="$wallpaper" '$1 != wallpaper { print $1 }' <<<"$windows" | while read -r number; do
        # The window alone shows what it draws, as its capture over the desktop picture is opaque everywhere.
        screencapture -x -o -l "$number" "$directory/$number-alone.png"
        "$tools/composite" "$directory/$number.png" "$number" "$wallpaper"
        "$tools/trim" "$directory/$number.png" "$directory/$number-alone.png"
        rm "$directory/$number-alone.png"
        echo "$directory/$number.png"
    done
    ;;
stop)
    pid=$(require_pid)
    kill "$pid"
    for _ in $(seq 50); do
        [ -z "$(running_pid)" ] && exit 0
        sleep 0.1
    done
    echo "The hidden instance did not quit: pid $pid" >&2
    exit 1
    ;;
*)
    # The comment at the top of this file, up to its first line that is not a comment.
    awk 'NR > 1 { if (!/^#/) exit; sub(/^# ?/, ""); print }' "$0"
    exit 1
    ;;
esac
