#!/usr/bin/env bash
set -euo pipefail

APP_NAME="CaffeinatePlus"
LABEL="com.valtteri.caffeinateplus"
LAUNCHD_DIR="${HOME}/Library/LaunchAgents"
PLIST_PATH="${LAUNCHD_DIR}/${LABEL}.plist"
DOMAIN="gui/$(id -u)"

launchctl bootout "${DOMAIN}" "${PLIST_PATH}" >/dev/null 2>&1 || true
launchctl disable "${DOMAIN}/${LABEL}" >/dev/null 2>&1 || true

rm -f "${PLIST_PATH}"

echo "Uninstalled LaunchAgent: ${PLIST_PATH}"
echo "If you want to remove the app bundle, delete:"
echo "  /Applications/${APP_NAME}.app"
echo "  ~/Applications/${APP_NAME}.app"
