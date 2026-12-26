#!/bin/sh
# Copy the exact release dictionary into the app, or clear an optional Debug resource.
# HONOME_OMIT_REGIONS=YES lets CI compile Release without it, for the simulator only.
set -eu
source="$SRCROOT/Regions/regions.hnr"
destination="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/Regions"
target="$destination/regions.hnr"
mkdir -p "$destination"
if [ -f "$source" ]; then
  expected="$(cat "$SRCROOT/Scripts/regions/dictionary.sha256")"
  cp "$source" "$target"
  if result="$(/usr/bin/shasum -a 256 "$target")" && [ "${result%% *}" = "$expected" ]; then
    exit 0
  fi
fi
rm -f "$target"
if [ "${HONOME_OMIT_REGIONS:-NO}" = YES ] && [ "${PLATFORM_NAME:-}" = iphonesimulator ]; then
  exit 0
fi
case "$CONFIGURATION" in
  Release*)
    echo "error: Regions/regions.hnr is missing or its SHA-256 differs. Run task regions:ios." >&2
    exit 1
    ;;
esac
