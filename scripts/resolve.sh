#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
source "$ROOT/scripts/sources.env"

head_of() {
  local sha
  sha=$(git ls-remote --exit-code "$1" "refs/heads/$2" | cut -f1)
  [ -n "$sha" ] || { echo "cannot resolve $1 $2" >&2; exit 1; }
  echo "$sha"
}

sidestore=$(head_of "$SIDESTORE_REPO" "$SIDESTORE_REF")
embedded=$(head_of "$EMBEDDED_REPO" "$EMBEDDED_REF")
sidesign=$(head_of "$SIDESIGN_REPO" "$SIDESIGN_REF")
livecontainer=$(head_of "$LIVECONTAINER_REPO" "$LIVECONTAINER_REF")

sha256() { if command -v sha256sum >/dev/null; then sha256sum "$@"; else shasum -a 256 "$@"; fi; }
patches=$(cd "$ROOT" && find patches -type f -name '*.patch' | LC_ALL=C sort |
  while IFS= read -r f; do sha256 "$f"; done | sha256 | cut -c1-64)
key=$(printf '%s\n' "$sidestore" "$embedded" "$sidesign" "$livecontainer" "$patches" | sha256 | cut -c1-16)

printf '%s=%s\n' sidestore "$sidestore" embedded "$embedded" \
  sidesign "$sidesign" \
  livecontainer "$livecontainer" key "$key"
