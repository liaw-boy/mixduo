#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
BUILD_CONFIG="${1:-release}"

APP_NAME="Mixduo"
APP_BUNDLE="${PROJECT_ROOT}/.build/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

echo "[1/3] Building Swift package (${BUILD_CONFIG})..."
cd "${PROJECT_ROOT}"
swift build -c "${BUILD_CONFIG}"

echo "[2/3] Assembling ${APP_NAME}.app bundle structure..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

cp "${PROJECT_ROOT}/Resources/Info.plist" "${CONTENTS_DIR}/Info.plist"

# Release builds pass the version from the git tag (e.g. v2.1.0) and CI run number.
if [[ -n "${MIXDUO_VERSION:-}" ]]; then
    VERSION="${MIXDUO_VERSION#v}"
    if [[ ! "${VERSION}" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]]; then
        echo "Invalid MIXDUO_VERSION: ${MIXDUO_VERSION}" >&2
        exit 1
    fi
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${VERSION}" "${CONTENTS_DIR}/Info.plist"
fi
if [[ -n "${MIXDUO_BUILD:-}" ]]; then
    if [[ ! "${MIXDUO_BUILD}" =~ ^[0-9]+$ ]]; then
        echo "Invalid MIXDUO_BUILD: ${MIXDUO_BUILD}" >&2
        exit 1
    fi
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${MIXDUO_BUILD}" "${CONTENTS_DIR}/Info.plist"
fi

BIN_PATH="${PROJECT_ROOT}/.build/${BUILD_CONFIG}/${APP_NAME}"
if [[ -f "${BIN_PATH}" ]]; then
    cp "${BIN_PATH}" "${MACOS_DIR}/${APP_NAME}"
    chmod +x "${MACOS_DIR}/${APP_NAME}"
else
    echo "Built binary not found at ${BIN_PATH}" >&2
    exit 1
fi

if [[ -d "${PROJECT_ROOT}/Resources" ]]; then
    find "${PROJECT_ROOT}/Resources" -maxdepth 1 -type f ! -name "Info.plist" -exec cp {} "${RESOURCES_DIR}/" \;
    find "${PROJECT_ROOT}/Resources" -maxdepth 1 -type d -name "*.lproj" -exec cp -R {} "${RESOURCES_DIR}/" \;
fi

echo "[3/3] Signing (ad-hoc) and validating Info.plist..."
codesign --force --deep --sign - "${APP_BUNDLE}"
plutil -lint "${CONTENTS_DIR}/Info.plist"

echo "Bundle ready at: ${APP_BUNDLE}"
echo "To install for current user: cp -R \"${APP_BUNDLE}\" ~/Library/Input\\ Methods/"
