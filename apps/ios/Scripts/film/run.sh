#!/bin/sh
set -eu
ios=$(CDPATH='' cd "$(dirname "$0")/../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
design="$ios/Packages/HONOMEKit/Sources/HONOMEDesign"
xcrun swiftc -O -o "$work/film" \
  "$design/Generated/WelcomeFilm.swift" "$design/WelcomeFrame.swift" \
  "$ios/HONOME/Onboarding/Film/WelcomeFilmMedia.swift" "$ios"/Scripts/film/*.swift
HONOME_FILM_IOS_ROOT="$ios" "$work/film" "$@"
