#!/bin/bash
# Builds June.app and installs the launch agents. Re-run after edits. `./install.sh remote` adds phone access.
set -e
D="$(cd "$(dirname "$0")" && pwd)"
[ -f "$D/local.env" ] && . "$D/local.env"  # personal overrides, not in git
A="$HOME/Applications/June.app/Contents"
LA="$HOME/Library/LaunchAgents"

mkdir -p "$A/MacOS" "$A/Resources" "$LA"
cp "$D/June.icns" "$A/Resources/"
swiftc -O "$D/June.swift" -o "$A/MacOS/June"
cat > "$A/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>${JUNE_ID:-local.june}</string>
<key>CFBundleName</key><string>June</string>
<key>JuneDir</key><string>$D</string>
<key>CFBundleExecutable</key><string>June</string>
<key>LSUIElement</key><true/>
<key>CFBundleIconFile</key><string>June</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>NSMicrophoneUsageDescription</key><string>June listens while you hold the talk key.</string>
</dict></plist>
PL
# Set SIGN_ID in local.env to a certificate of yours to keep macOS permissions across rebuilds; without one, sign ad hoc.
ID="-"; [ -n "$SIGN_ID" ] && security find-identity -p codesigning | grep -q "$SIGN_ID" && ID="$SIGN_ID"
codesign --force -s "$ID" "$A/.."

# agent <label> <keepalive|calendar-xml> <args...>   (WD=dir sets working directory)
agent() {
  local label=$1 when=$2; shift 2
  local args=""; for a in "$@"; do args+="<string>$a</string>"; done
  cat > "$LA/$label.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>$label</string>
<key>ProgramArguments</key><array>$args</array>
<key>WorkingDirectory</key><string>${WD:-$HOME}</string>
<key>EnvironmentVariables</key><dict><key>PATH</key><string>$HOME/.local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin</string></dict>
<key>StandardErrorPath</key><string>$D/$label.err</string>
$when
</dict></plist>
PL
  launchctl bootout "gui/$UID/$label" 2>/dev/null && sleep 1 || true
  launchctl bootstrap "gui/$UID" "$LA/$label.plist"
}

KEEP='<key>RunAtLoad</key><true/><key>KeepAlive</key><true/>'
cal() { local x=""; for h in "$@"; do x+="<dict><key>Hour</key><integer>$h</integer><key>Minute</key><integer>0</integer></dict>"; done
        echo "<key>StartCalendarInterval</key><array>$x</array>"; }

launchctl bootout "gui/$UID/local.june.tts" 2>/dev/null || true; rm -f "$LA/local.june.tts.plist"
agent local.june.server "$KEEP" "$D/tts-env/bin/python" "$D/server.py"
agent local.june.app "$KEEP" "$A/MacOS/June"
launchctl bootout "gui/$UID/local.june.morning" 2>/dev/null || true; rm -f "$LA/local.june.morning.plist"  # June.app triggers it on first unlock
agent local.june.check "$(cal 11 13 15 17 19)" /usr/bin/curl -s -X POST -d '{"kind":"check"}' http://127.0.0.1:5790/brief
if [ "$1" = remote ]; then
  WD=$D agent local.june.remote "$KEEP" "$(command -v claude)" remote-control --name June --permission-mode auto --chrome --add-dir "$HOME"
fi
[ -d "$D/June.app" ] && mv "$D/June.app" "$HOME/.Trash/June-old-$$.app"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$HOME/Applications/June.app"
echo "June installed."
