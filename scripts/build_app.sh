#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="CaffeinatePlus"
BUILD_DIR="${ROOT}/.build/release"
DIST_DIR="${ROOT}/dist"
APP_DIR="${DIST_DIR}/${APP_NAME}.app"
MACOS_DIR="${APP_DIR}/Contents/MacOS"
RESOURCES_DIR="${APP_DIR}/Contents/Resources"
PROJECT_RESOURCES="${ROOT}/Resources"
INFO_PLIST_SRC="${ROOT}/CaffeinatePlusApp/Info.plist"

swift build -c release --package-path "${ROOT}"

rm -rf "${APP_DIR}"
mkdir -p "${MACOS_DIR}"
cp "${INFO_PLIST_SRC}" "${APP_DIR}/Contents/Info.plist"
cp "${BUILD_DIR}/${APP_NAME}" "${MACOS_DIR}/${APP_NAME}"
chmod +x "${MACOS_DIR}/${APP_NAME}"

/usr/libexec/PlistBuddy -c "Set :CFBundleExecutable ${APP_NAME}" "${APP_DIR}/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.valtteri.caffeinateplus" "${APP_DIR}/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleName ${APP_NAME}" "${APP_DIR}/Contents/Info.plist"

if [ -d "${PROJECT_RESOURCES}" ]; then
  mkdir -p "${RESOURCES_DIR}"
  cp -R "${PROJECT_RESOURCES}/." "${RESOURCES_DIR}/"
fi

echo "Built ${APP_DIR}"
