#!/bin/bash
set -euo pipefail

# Downloads the prebuilt PDFium iOS device framework used for text-object editing.
# Usage: scripts/install-pdfium.sh [tag]   (default: chromium/8206)
TAG="${1:-chromium/8206}"
DEST="$(cd "$(dirname "$0")/.." && pwd)/vendor/pdfium"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "Downloading PDFium ${TAG} (iOS device arm64)…"
curl -fsSL "https://github.com/bblanchon/pdfium-binaries/releases/download/${TAG}/pdfium-ios-device-arm64.tgz" -o "$TMP/pdfium.tgz"
rm -rf "$DEST"
mkdir -p "$DEST"
tar -xzf "$TMP/pdfium.tgz" -C "$DEST"
echo "PDFium installed at $DEST"
