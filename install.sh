#!/bin/zsh
# Builds UsageBar, installs it to ~/Applications, makes it open at login, and starts it.
set -e
cd "$(dirname "$0")"

say() { print -P "%B==>%b $1"; }
warn() { print -P "%F{yellow}warning:%f $1"; }

[[ "$(uname)" == "Darwin" ]] || { echo "UsageBar only runs on macOS."; exit 1; }

if ! xcrun --find swiftc >/dev/null 2>&1; then
  say "The Swift compiler is missing. Installing Xcode Command Line Tools..."
  xcode-select --install || true
  echo "When that installer finishes, run ./install.sh again."
  exit 1
fi

pgrep -qx TouchBarServer || warn "No Touch Bar found on this Mac. UsageBar will run, but there is nothing to show it on."

if ! security find-generic-password -s "Claude Code-credentials" >/dev/null 2>&1 && [[ ! -f "$HOME/.claude/.credentials.json" ]]; then
  warn "No Claude Code login found. Install Claude Code and run 'claude' once to log in with your Claude account."
fi

say "Building UsageBar..."
./build.sh

say "Making it open at login..."
PLIST="$HOME/Library/LaunchAgents/app.usagebar.plist"
mkdir -p "$HOME/Library/LaunchAgents"
cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>app.usagebar</string>
  <key>ProgramArguments</key>
  <array>
    <string>/usr/bin/open</string>
    <string>$HOME/Applications/UsageBar.app</string>
  </array>
  <key>RunAtLoad</key><true/>
</dict>
</plist>
EOF

say "Starting UsageBar..."
launchctl bootout "gui/$(id -u)/app.usagebar" 2>/dev/null || true
pkill -x UsageBar 2>/dev/null || true
sleep 1
launchctl bootstrap "gui/$(id -u)" "$PLIST"

say "Done! Look at your Touch Bar."
echo "  • Tap the bar to get your normal Touch Bar back for 5 seconds."
echo "  • The ✳︎ item in the menu bar has Refresh Now and Quit."
echo "  • If macOS asks to let 'security' read \"Claude Code-credentials\", click Always Allow."
