#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
APP="${ROOT}/dist/TouchBarPad.app"

cd "${ROOT}"
swift build -c release

rm -rf "${APP}"
mkdir -p "${APP}/Contents/MacOS" "${APP}/Contents/Resources"
cp "${ROOT}/.build/release/TouchBarPad" "${APP}/Contents/MacOS/TouchBarPad"
cp "${ROOT}/Resources/Info.plist" "${APP}/Contents/Info.plist"
cp "${ROOT}/Resources/AppIcon.icns" "${APP}/Contents/Resources/AppIcon.icns"
cp "${ROOT}"/Resources/MenuBarIcon*.png "${APP}/Contents/Resources/"
printf 'APPL????' > "${APP}/Contents/PkgInfo"

codesign --force --deep --sign - --timestamp=none "${APP}"
codesign --verify --deep --strict "${APP}"

echo "Built: ${APP}"
