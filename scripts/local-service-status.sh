#!/bin/zsh
set -euo pipefail

LABEL="com.berlinwei.agentdeck.server"
USER_DOMAIN="gui/$(id -u)"

if launchctl print "$USER_DOMAIN/$LABEL" > /dev/null 2>&1; then
  print "AgentDeck local service: running or managed by launchd"
  curl --fail --silent http://127.0.0.1:8787/diagnostics
  print
else
  print "AgentDeck local service: not installed"
  exit 1
fi
