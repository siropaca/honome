#!/bin/zsh
# Shoots a concept page whole with headless Chrome: shoot.sh <file.html> <out.png> [width] [height] [scale]
set -e
p=$(mktemp -d); here=${0:A:h}
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --disable-gpu --hide-scrollbars --user-data-dir="$p" \
  --allow-file-access-from-files --force-device-scale-factor=${5:-1} --window-size=${3:-1770},${4:-2800} --virtual-time-budget=9000 --screenshot="$2" "file://${1:A}" 2>/dev/null
rm -rf "$p"; echo "$2"
