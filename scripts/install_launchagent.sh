#!/usr/bin/env bash
set -euo pipefail

APP_NAME="CaffeinatePlus"
LABEL="com.valtteri.caffeinateplus"
LAUNCHD_DIR="${HOME}/Library/LaunchAgents"
PLIST_PATH="${LAUNCHD_DIR}/${LABEL}.plist"

MODE="binary"
APP_PATH=""

if [ "${1:-}" = "--open" ]; then
  MODE="open"
  APP_PATH="${2:-}"
else
  APP_PATH="${1:-}"
fi

if [ -z "${APP_PATH}" ]; then
  if [ -d "/Applications/${APP_NAME}.app" ]; then
    APP_PATH="/Applications/${APP_NAME}.app"
  elif [ -d "${HOME}/Applications/${APP_NAME}.app" ]; then
    APP_PATH="${HOME}/Applications/${APP_NAME}.app"
  else
    echo "App bundle not found."
    echo "Provide the .app path as the first argument, e.g.:"
    echo "  ./scripts/install_launchagent.sh /Applications/${APP_NAME}.app"
    exit 1
  fi
fi

if [ ! -d "${APP_PATH}" ]; then
  echo "App bundle not found at: ${APP_PATH}"
  exit 1
fi

if [ ! -d "${LAUNCHD_DIR}" ]; then
  echo "LaunchAgents directory not found: ${LAUNCHD_DIR}"
  echo "Create it manually if you want to install a LaunchAgent."
  exit 1
fi

if [ "${MODE}" = "open" ]; then
  PROGRAM_ARGUMENTS="    <string>/usr/bin/open</string>
    <string>-a</string>
    <string>${APP_PATH}</string>"
  KEEP_ALIVE=""
else
  PROGRAM_ARGUMENTS="    <string>${APP_PATH}/Contents/MacOS/${APP_NAME}</string>"
  # Restart only after crashes; quitting from the menu must stick.
  KEEP_ALIVE="  <key>KeepAlive</key>
  <dict>
    <key>SuccessfulExit</key>
    <false/>
  </dict>"
fi

cat > "${PLIST_PATH}" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>${LABEL}</string>
  <key>ProgramArguments</key>
  <array>
${PROGRAM_ARGUMENTS}
  </array>
  <key>RunAtLoad</key>
  <true/>
${KEEP_ALIVE}
</dict>
</plist>
EOF

plutil -lint "${PLIST_PATH}"

DOMAIN="gui/$(id -u)"
launchctl bootout "${DOMAIN}" "${PLIST_PATH}" >/dev/null 2>&1 || true
launchctl bootstrap "${DOMAIN}" "${PLIST_PATH}"
launchctl enable "${DOMAIN}/${LABEL}"
launchctl kickstart -k "${DOMAIN}/${LABEL}"

echo "Installed LaunchAgent: ${PLIST_PATH}"
echo "App location: ${APP_PATH}"
