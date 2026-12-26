#!/usr/bin/env bash
# dev-kit, fetched without an npm git dependency — written into the repo by /project-init as
# scripts/fetch-dev-kit.sh, for a project whose npm refuses git dependencies (npm 12's default).
#
# Clones the pinned release tag to the path every gate reads. Run it after `npm ci` or
# `npm install`, both of which remove it. To move to a new release, change VERSION.
set -euo pipefail
VERSION="v{{DEV_KIT_VERSION}}"
REPO="${DEV_KIT_REPO:-https://github.com/roofadvisor/dev-kit}"

cd "$(dirname "$0")/.."
dest=node_modules/@roofadvisor/dev-kit
# Removed first, so a failed fetch leaves no older kit for the gates to pass on.
rm -rf "$dest"
git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$VERSION" "$REPO" "$dest"
rm -rf "$dest/.git"
echo "dev-kit $VERSION is in $dest"
