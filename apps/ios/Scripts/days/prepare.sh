#!/bin/sh
# The six source pages describe their photos as free to use under the Unsplash License.
set -eu
[ "${HONOME_SKIP_DAYS_PHOTOS:-NO}" != YES ] || exit 0
ios=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
destination="$ios/Film"
scratch="$ios/../../scratchpad/days-assets"
mkdir -p "$destination" "$scratch"
stage=$(mktemp -d "$scratch/download.XXXXXX")
trap 'rm -f "$stage"/days-*.jpg; rmdir "$stage"' EXIT

download() {
  name="days-$1.jpg"
  [ -s "$destination/$name" ] && return 0
  if curl -fsSL --retry 0 --connect-timeout 3 --max-time 8 \
    "https://images.unsplash.com/photo-$2?w=512&h=512&fit=max&fm=jpg&q=78" \
    -o "$stage/$name" && sips -g pixelWidth "$stage/$name" >/dev/null 2>&1; then
    mv "$stage/$name" "$destination/$name"
  fi
}
# https://unsplash.com/photos/LH2IytJE69s
download latte 1770349694645-c0bcaf544740
# https://unsplash.com/photos/SdS_XZ2CBqo
download ramen 1501200040150-4d65c94e8f21
# https://unsplash.com/photos/wcGb8Y3kaSE
download tea 1641997825980-cbaf406765db
# https://unsplash.com/photos/zFSwKehUHxg
download toast 1694103198478-1f6d40027768
# https://unsplash.com/photos/p_APqCUnZQE
download fruit 1562166421-a406750d2535
# https://unsplash.com/photos/nTZOILVZuOg
download yogurt 1494390248081-4e521a5940db
