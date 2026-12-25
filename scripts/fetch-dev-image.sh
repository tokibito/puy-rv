#!/bin/sh
# Fetches the prebuilt kernel used while developing (Linux 6.8-rc1 and BusyBox 1.36.1 for RV32
# without an MMU, from cnlohr/mini-rv32ima-images) to images/dev.Image.
set -eu
cd "$(dirname "$0")/.."
URL=https://raw.githubusercontent.com/cnlohr/mini-rv32ima-images/7da8c6e486b7d510426b5c2283cd338abcf04eb7/images/linux-6.8-rc1-rv32nommu-cnl-1.zip
mkdir -p images build
curl -fsSL --retry 3 -o build/dev-image.zip "$URL"
echo "f6fa72e17ee810dfa42daec6d3836e427cadac3693069daa9a52d00055e4c056  build/dev-image.zip" | sha256sum -c -
unzip -p build/dev-image.zip Image > images/dev.Image
echo "72590e2d1d3c49c7a238144a69f37f09bcbf5ec815434e248639c8355a8278b7  images/dev.Image" | sha256sum -c -
cp scripts/dev.Image.json images/
