#!/usr/bin/env bash
# Installs XcodeGen from its official release after checking the archive's SHA-256,
# and puts it on PATH for the following GitHub Actions steps.
set -euo pipefail

VERSION="2.49.1"
SHA256="85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b"
DEST="${1:-${RUNNER_TEMP:-/tmp}/xcodegen-$VERSION}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

curl --fail --location --silent --show-error --retry 3 \
  -o "$WORK/xcodegen.zip" \
  "https://github.com/yonaskolb/XcodeGen/releases/download/$VERSION/xcodegen.zip"
echo "$SHA256  $WORK/xcodegen.zip" | shasum -a 256 --check

rm -rf "$DEST"
mkdir -p "$DEST"
unzip -q "$WORK/xcodegen.zip" -d "$DEST"
"$DEST/xcodegen/bin/xcodegen" --version
if [ -n "${GITHUB_PATH:-}" ]; then
  echo "$DEST/xcodegen/bin" >> "$GITHUB_PATH"
fi
