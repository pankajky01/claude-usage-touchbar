#!/bin/zsh
# Stops UsageBar and removes the app, its login item and its log.
launchctl bootout "gui/$(id -u)/app.usagebar" 2>/dev/null || true
pkill -x UsageBar 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/app.usagebar.plist"
rm -rf "$HOME/Applications/UsageBar.app"
rm -f "$HOME/Library/Logs/UsageBar.log"
echo "UsageBar removed. Your Claude Code login was not touched."
