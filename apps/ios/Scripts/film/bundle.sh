#!/bin/sh
set -eu
source="$SRCROOT/Film"
destination="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/Film"
mkdir -p "$destination"
for name in welcome-cards.mp4 welcome-start.heic welcome-morning.heic welcome-noon.heic welcome-night.heic welcome-table.heic days-latte.jpg days-ramen.jpg days-tea.jpg days-toast.jpg days-fruit.jpg days-yogurt.jpg; do
  if [ -f "$source/$name" ]; then
    cp "$source/$name" "$destination/$name"
  else
    rm -f "$destination/$name"
  fi
done
