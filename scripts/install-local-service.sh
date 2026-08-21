#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
PROJECT_DIR="${SCRIPT_DIR:h}"
NODE_PATH="$(command -v node)"
LABEL="com.berlinwei.agentdeck.server"
BONJOUR_LABEL="com.berlinwei.agentdeck.bonjour"
LAUNCH_AGENTS_DIR="$HOME/Library/LaunchAgents"
PLIST_PATH="$LAUNCH_AGENTS_DIR/$LABEL.plist"
BONJOUR_PLIST_PATH="$LAUNCH_AGENTS_DIR/$BONJOUR_LABEL.plist"
LOG_DIR="$HOME/Library/Logs/AgentDeck"
LOG_FILE="$LOG_DIR/server.log"
USER_DOMAIN="gui/$(id -u)"

if [[ ! -x "$NODE_PATH" ]]; then
  print -u2 "Node.js 22 or newer is required"
  exit 1
fi
if [[ ! -f "$PROJECT_DIR/server/.env" ]]; then
  print -u2 "Missing server/.env; configure the model before installing"
  exit 1
fi

mkdir -p "$LAUNCH_AGENTS_DIR" "$LOG_DIR"
launchctl bootout "$USER_DOMAIN" "$PLIST_PATH" 2>/dev/null || true
launchctl bootout "$USER_DOMAIN" "$BONJOUR_PLIST_PATH" 2>/dev/null || true

cat > "$PLIST_PATH" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>$NODE_PATH</string>
    <string>--env-file-if-exists=.env</string>
    <string>src/index.mjs</string>
  </array>
  <key>WorkingDirectory</key><string>$PROJECT_DIR/server</string>
  <key>EnvironmentVariables</key>
  <dict>
    <key>AGENTDECK_LOG_FILE</key><string>$LOG_FILE</string>
    <key>AGENTDECK_SCHEDULER_ENABLED</key><string>true</string>
  </dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
  <key>ThrottleInterval</key><integer>15</integer>
  <key>ProcessType</key><string>Background</string>
  <key>StandardOutPath</key><string>/dev/null</string>
  <key>StandardErrorPath</key><string>$LOG_DIR/launcher-error.log</string>
</dict>
</plist>
PLIST

cat > "$BONJOUR_PLIST_PATH" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$BONJOUR_LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>/usr/bin/dns-sd</string>
    <string>-R</string>
    <string>AgentDeck</string>
    <string>_agentdeck._tcp</string>
    <string>local</string>
    <string>8787</string>
  </array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>15</integer>
  <key>ProcessType</key><string>Background</string>
  <key>StandardOutPath</key><string>/dev/null</string>
  <key>StandardErrorPath</key><string>/dev/null</string>
</dict>
</plist>
PLIST

plutil -lint "$PLIST_PATH" > /dev/null
plutil -lint "$BONJOUR_PLIST_PATH" > /dev/null
chmod 600 "$PLIST_PATH" "$BONJOUR_PLIST_PATH"
launchctl bootstrap "$USER_DOMAIN" "$PLIST_PATH"
launchctl bootstrap "$USER_DOMAIN" "$BONJOUR_PLIST_PATH"
launchctl kickstart -k "$USER_DOMAIN/$LABEL"
launchctl kickstart -k "$USER_DOMAIN/$BONJOUR_LABEL"

print "AgentDeck local service installed"
print "Status: launchctl print $USER_DOMAIN/$LABEL"
print "Log: $LOG_FILE"
