#!/usr/bin/env bash
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"
python3 script/generate_plugin_icons.py
mkdir -p dist
# Official packer validates the manifest, images, and package structure.
npx --yes @elgato/cli pack StreamDeck/com.matwebapps.screencontrol.sdPlugin --output dist --force --no-update-check
