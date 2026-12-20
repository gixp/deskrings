#!/bin/zsh
LABEL=local.deskrings
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/$LABEL.plist"
rm -rf "$HOME/Applications/DeskRings.app"
echo "removed"
