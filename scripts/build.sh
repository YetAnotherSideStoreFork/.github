#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
source "$ROOT/scripts/sources.env"
WORK="$ROOT/work"
DIST="$ROOT/dist"

fetch() {
  local dir=$1 repo=$2 ref=$3
  rm -rf "$dir"
  git init -q "$dir"
  git -C "$dir" remote add origin "$repo"
  git -C "$dir" fetch -q --depth 1 origin "$ref"
  git -C "$dir" checkout -q FETCH_HEAD
  git -C "$dir" submodule update -q --init --recursive --depth 1
}

use_sidesign() {
  local src=$1 dir="$1/Dependencies/SideSign" pinned url
  pinned=$(git -C "$src" ls-tree HEAD Dependencies/SideSign | awk '{print $3}')
  url=$(git -C "$src" config -f .gitmodules submodule.Dependencies/SideSign.url)
  rm -rf "$dir"
  git clone -q "$SIDESIGN_REPO" "$dir"
  git -C "$dir" checkout -q "${SIDESIGN_SHA:-origin/$SIDESIGN_REF}"
  git -C "$dir" fetch -q "$url" "$pinned"
  git -C "$dir" -c user.name=build -c user.email=build@localhost merge -q --no-edit "$pinned" ||
    { echo "::error::SideSign $pinned from $url conflicts with $SIDESIGN_REPO"; exit 1; }
  git -C "$dir" submodule update -q --init --recursive
}

apply() {
  local dir=$1 set p
  shift
  for set in "$@"; do
    for p in "$ROOT/patches/$set"/*.patch; do
      [ -e "$p" ] || continue
      echo "Applying ${p#"$ROOT/"} to ${dir##*/}"
      git -C "$dir" apply --whitespace=nowarn "$p" ||
        { echo "::error::patch failed: ${p#"$ROOT/"} on ${dir##*/}"; exit 1; }
    done
  done
}

build_sidestore() {
  (
    cd "$1"
    make -B build
    make fakesign
    make ipa
    cp SideStore.ipa "$2"
  )
}

package_livecontainer() {
  local script=.github/build_github.sh
  grep -q '^wget .*SideStore\.ipa' "$script" &&
    grep -q '^zip -r "\$scheme\.ipa"' "$script" ||
    { echo "::error::$script changed upstream; update package_livecontainer in scripts/build.sh"; exit 1; }
  sed -i '' \
    -e "s|^wget .*SideStore\.ipa.*|cp \"$DIST/.embedded.ipa\" SideStore.ipa|" \
    -e '/^zip -r "\$scheme\.ipa"/d' \
    -e '/^brew install ldid/d' \
    "$script"
  sed -i '' -e 's|^rm -r \.zsign_cache|rm -rf .zsign_cache|' \
    -e 's|^find payloadlc/Payload .*|true|' "$script"
  archive_path=archive scheme=LiveContainer bash -e "$script"
}

fetch "$WORK/SideStore" "$SIDESTORE_REPO" "${SIDESTORE_SHA:-$SIDESTORE_REF}"
fetch "$WORK/SideStore-Embedded" "$EMBEDDED_REPO" "${EMBEDDED_SHA:-$EMBEDDED_REF}"
fetch "$WORK/LiveContainer" "$LIVECONTAINER_REPO" "${LIVECONTAINER_SHA:-$LIVECONTAINER_REF}"

use_sidesign "$WORK/SideStore"
use_sidesign "$WORK/SideStore-Embedded"

apply "$WORK/SideStore" sidestore
apply "$WORK/SideStore-Embedded" sidestore
apply "$WORK/LiveContainer" livecontainer
[ "${1:-}" = "--patch-only" ] && exit 0

if [ -n "${BUILD_NUMBER:-}" ]; then
  sed -i '' -E "s/^(CURRENT_PROJECT_VERSION = .*)/\1.$BUILD_NUMBER/" \
    "$WORK/SideStore/Build.xcconfig" "$WORK/SideStore-Embedded/Build.xcconfig"
  plist="$WORK/LiveContainer/LiveContainer/Info.plist"
  version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$plist")
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $version.$BUILD_NUMBER" "$plist"
fi

rm -rf "$DIST"
mkdir -p "$DIST"
build_sidestore "$WORK/SideStore" "$DIST/SideStore.ipa"
build_sidestore "$WORK/SideStore-Embedded" "$DIST/.embedded.ipa"

(
  cd "$WORK/LiveContainer"
  xcodebuild archive -archivePath archive -scheme LiveContainer -project LiveContainer.xcodeproj \
    -sdk iphoneos -arch arm64 -configuration Release
  package_livecontainer
  cp "LiveContainer+SideStore.ipa" "$DIST/"
)
rm "$DIST/.embedded.ipa"
ls -lh "$DIST"
