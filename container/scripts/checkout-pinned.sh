#!/usr/bin/env bash
set -euo pipefail
[[ $# == 3 && $2 =~ ^[0-9a-f]{40}$ ]] || { echo 'usage: checkout-pinned.sh HTTPS_URL FULL_SHA DEST' >&2; exit 2; }
git init "$3"
git -C "$3" remote add origin "$1"
git -C "$3" fetch --depth=1 origin "$2"
git -C "$3" checkout --detach FETCH_HEAD
test "$(git -C "$3" rev-parse HEAD)" = "$2"
