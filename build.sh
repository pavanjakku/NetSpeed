#!/bin/zsh
# Builds NetSpeed and installs it as a background service (LaunchAgent), not an app:
#  - lives in ~/Library/Application Support/NetSpeed (not in Applications/Launchpad)
#  - no Dock icon, no app menu, no Quit item
#  - macOS starts it at every login and restarts it if it ever stops
set -euo pipefail
cd "$(dirname "$0")"

LABEL=local.netspeed.menubar
DEST="$HOME/Library/Application Support/NetSpeed.noindex"   # .noindex: Spotlight skips it
APP="$DEST/NetSpeed.app"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
UID_NUM=$(id -u)

# Build
rm -rf build
mkdir -p build/NetSpeed.app/Contents/MacOS
cp Info.plist build/NetSpeed.app/Contents/Info.plist
mkdir -p build/NetSpeed.app/Contents/Resources
cp AppIcon.icns build/NetSpeed.app/Contents/Resources/AppIcon.icns
# One app for every Mac: built for Apple chips and Intel, joined into a universal binary.
# MIN must match LSMinimumSystemVersion in Info.plist.
MIN=26.0
swiftc -O -swift-version 5 -target arm64-apple-macos$MIN main.swift -o build/NetSpeed-arm64
swiftc -O -swift-version 5 -target x86_64-apple-macos$MIN main.swift -o build/NetSpeed-x86_64
lipo -create build/NetSpeed-arm64 build/NetSpeed-x86_64 -output build/NetSpeed.app/Contents/MacOS/NetSpeed
rm -f build/NetSpeed-arm64 build/NetSpeed-x86_64
# Sign with the fixed "Claude Projects Code Signing" certificate (in the login keychain) so the
# identity stays the same across rebuilds and macOS keeps permissions. Falls back to ad-hoc.
IDENTITY="Claude Projects Code Signing"
if security find-identity -p codesigning | grep -q "$IDENTITY"; then
    codesign --force --sign "$IDENTITY" build/NetSpeed.app
else
    codesign --force --sign - build/NetSpeed.app
fi

# Stop any running copy (old app-style install or previous service)
launchctl bootout "gui/$UID_NUM/$LABEL" 2>/dev/null || true
pkill -x NetSpeed 2>/dev/null || true
rm -rf "$HOME/Applications/NetSpeed.app"

# Install
rm -rf "$HOME/Library/Application Support/NetSpeed/NetSpeed.app"   # old location (was indexed by Spotlight)
mkdir -p "$DEST" "$HOME/Library/LaunchAgents"
rm -rf "$APP"
cp -R build/NetSpeed.app "$APP"

cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>$APP/Contents/MacOS/NetSpeed</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>ThrottleInterval</key>
    <integer>30</integer>      <!-- if it ever crashes at launch, retry every 30 s, not every 10 -->
    <key>LimitLoadToSessionType</key>
    <string>Aqua</string>
    <key>ProcessType</key>
    <string>Interactive</string>
</dict>
</plist>
EOF

launchctl bootstrap "gui/$UID_NUM" "$PLIST"


# Clean up the temporary build copy
rm -rf build
echo "Installed and started $LABEL"
