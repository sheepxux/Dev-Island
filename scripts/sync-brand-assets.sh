#!/usr/bin/env bash
# Re-export every Dev Island brand asset from the single approved master.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SOURCE="${ROOT}/scripts/assets/brand/dev-island-logo.png"
TEMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TEMP_ROOT"' EXIT

test -f "$SOURCE" || { echo "Missing brand master: $SOURCE" >&2; exit 1; }
sips -z 128 128 "$SOURCE" --out "${ROOT}/IslandApp/Resources/BrandLogo.png" >/dev/null
sips -z 256 256 "$SOURCE" --out "${ROOT}/IslandApp/Resources/BrandLogo@2x.png" >/dev/null
cp "$SOURCE" "${ROOT}/docs/media/logo.png"
cp "$SOURCE" "${ROOT}/docs/media/logo-trimmed.png"
sips -z 256 256 "$SOURCE" --out "${ROOT}/docs/media/logo-256.png" >/dev/null
swift "${ROOT}/scripts/make-menubar-icon.swift"
swift "${ROOT}/scripts/fit-app-icon.swift" "$SOURCE" "${TEMP_ROOT}/AppIcon.png"
bash "${ROOT}/scripts/make-icon.sh" "${TEMP_ROOT}/AppIcon.png"
echo "All Dev Island brand assets now use scripts/assets/brand/dev-island-logo.png"
