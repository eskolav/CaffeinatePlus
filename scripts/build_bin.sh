#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="CaffeinatePlus"
BUILD_DIR="${ROOT}/.build/release"
DIST_DIR="${ROOT}/dist"

swift build -c release --package-path "${ROOT}"

mkdir -p "${DIST_DIR}"
cp "${BUILD_DIR}/${APP_NAME}" "${DIST_DIR}/${APP_NAME}"
chmod +x "${DIST_DIR}/${APP_NAME}"

echo "Built ${DIST_DIR}/${APP_NAME}"
