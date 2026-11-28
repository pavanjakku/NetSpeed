#!/bin/zsh
# Stops NetSpeed and removes it completely (usage history is kept unless you pass --data).
LABEL=local.netspeed.menubar
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/$LABEL.plist"
rm -rf "$HOME/Library/Application Support/NetSpeed" "$HOME/Library/Application Support/NetSpeed.noindex"
if [[ "${1:-}" == "--data" ]]; then
    defaults delete "$LABEL" 2>/dev/null || true
    echo "Removed NetSpeed and its usage history."
else
    echo "Removed NetSpeed. Usage history kept (run with --data to delete it too)."
fi
