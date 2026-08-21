#!/bin/zsh
set -euo pipefail

LABEL="com.berlinwei.agentdeck.server"
BONJOUR_LABEL="com.berlinwei.agentdeck.bonjour"
PLIST_PATH="$HOME/Library/LaunchAgents/$LABEL.plist"
BONJOUR_PLIST_PATH="$HOME/Library/LaunchAgents/$BONJOUR_LABEL.plist"
USER_DOMAIN="gui/$(id -u)"

launchctl bootout "$USER_DOMAIN" "$PLIST_PATH" 2>/dev/null || true
launchctl bootout "$USER_DOMAIN" "$BONJOUR_PLIST_PATH" 2>/dev/null || true
if [[ -f "$PLIST_PATH" ]]; then
  BACKUP_PATH="$PLIST_PATH.disabled-$(date +%Y%m%d-%H%M%S)"
  mv "$PLIST_PATH" "$BACKUP_PATH"
  print "LaunchAgent disabled; recoverable plist: $BACKUP_PATH"
else
  print "AgentDeck local service was not installed"
fi
if [[ -f "$BONJOUR_PLIST_PATH" ]]; then
  BONJOUR_BACKUP="$BONJOUR_PLIST_PATH.disabled-$(date +%Y%m%d-%H%M%S)"
  mv "$BONJOUR_PLIST_PATH" "$BONJOUR_BACKUP"
  print "Bonjour advertisement disabled; recoverable plist: $BONJOUR_BACKUP"
fi
