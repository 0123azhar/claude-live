#!/bin/bash
# Builds ClaudeLive.app and installs it in /Applications for every account on this Mac. Needs an administrator account.
#   build.sh --me    installs it in ~/Applications instead, for this account only
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
app="/Applications/ClaudeLive.app"
if [ "${1:-}" = --me ]; then app="$HOME/Applications/ClaudeLive.app"; mkdir -p "$HOME/Applications"; fi
[ -w "$(dirname "$app")" ] || { echo "Only an administrator account can install this."; exit 1; }
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp .build/release/ClaudeLive "$app/Contents/MacOS/"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.claudelive</string>
<key>CFBundleName</key><string>ClaudeLive</string>
<key>CFBundleExecutable</key><string>ClaudeLive</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>2.2</string>
<key>CFBundleVersion</key><string>4</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>NSCameraUsageDescription</key><string>Claude sees small still frames from your camera while you are on a call.</string>
<key>NSMicrophoneUsageDescription</key><string>Your speech is turned into text on this Mac, and the text is sent to Claude.</string>
<key>NSSpeechRecognitionUsageDescription</key><string>Your speech is turned into text on this Mac.</string>
</dict></plist>
PLIST
# A copy of the skill, for other accounts. The owner's permission to be rung is theirs alone, so it is taken out.
skill="$app/Contents/Resources/claude-live"
mkdir -p "$skill/source"
cp -R Package.swift Sources Tests build.sh talk.sh .gitignore "$skill/source/"
sed -e 's/; they have said you may\. Also/, but only if they have said you may. Also/' \
    -e "s/^The user has said Claude may call whenever it feels it's necessary\. Ring/Only if this user has said you may call them: ring/" ../SKILL.md > "$skill/SKILL.md"
cp ../DEVELOP.md "$skill/"
if grep -qE "; they have said you may|user has said Claude may" "$skill/SKILL.md"; then echo "The shared skill still claims permission to ring."; exit 1; fi
if grep -rqF "$HOME" "$skill"; then echo "The shared copy contains a private path."; exit 1; fi
chmod -R u+rwX,go+rX,go-w "$app"
codesign --force --sign - "$app"
echo "Installed $app"
echo "Preparing text recognition for the new build. This can take two minutes, once."
"$app/Contents/MacOS/ClaudeLive" --prepare || echo "Skipped: the first call will do it."
