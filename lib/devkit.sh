#!/usr/bin/env bash
# Resolve and run the pinned Go DevKit binary. Sourced by bin/mdev;
# needs lib/locate.sh sourced first (MOVIAN_SDK_CONFIG).
# The binary lives OFF PATH ($libdir/devkit/mdev): the shim is the only mdev anyone types.

if [ -z "${MOVIAN_DEVKIT_PIN_VERSION:-}" ]; then
  # shellcheck source=devkit.pin
  . "$MOVIAN_SDK_LIB/devkit.pin"
fi

# MOVIAN_DEVKIT -> config "devkit" -> $libdir/devkit/mdev. Never searched for.
devkit_path() {
  local p="${MOVIAN_DEVKIT:-}"
  if [ -z "$p" ] && [ -f "$MOVIAN_SDK_CONFIG" ]; then
    p="$(jq -r '.devkit // empty' "$MOVIAN_SDK_CONFIG" 2>/dev/null)" || p=""
  fi
  printf '%s\n' "${p:-$MOVIAN_SDK_LIB/devkit/mdev}"
}

# 0 when the binary at $1 is the pinned version (and sha256, if the pin has one).
devkit_check() {
  local kit="$1" got
  got="$("$kit" --version 2>/dev/null | sed -n '1{s/^mdev //;p;q}')"
  if [ "$got" != "$MOVIAN_DEVKIT_PIN_VERSION" ]; then
    echo "mdev: DevKit $kit is '${got:-unknown}', this SDK is pinned to $MOVIAN_DEVKIT_PIN_VERSION." >&2
    echo "  fix: ./install.sh --devkit /abs/path/to/mdev-$MOVIAN_DEVKIT_PIN_VERSION   (or --devkit-src DIR at $MOVIAN_DEVKIT_PIN_COMMIT)" >&2
    return 1
  fi
  if [ -n "$MOVIAN_DEVKIT_PIN_SHA256" ] &&
     [ "$(sha256sum "$kit" | cut -d' ' -f1)" != "$MOVIAN_DEVKIT_PIN_SHA256" ]; then
    echo "mdev: DevKit $kit has the pinned version but not the pinned sha256." >&2
    return 1
  fi
}

# Replace this process with the DevKit.
devkit_exec() {
  local kit
  kit="$(devkit_path)"
  [ -x "$kit" ] || { echo "mdev: no DevKit at $kit. fix: ./install.sh --devkit /abs/path/to/mdev  (or --devkit-src DIR)" >&2; exit 127; }
  devkit_check "$kit" || exit 1
  # Hand the DevKit the core THIS locator resolved: its own lookup reads
  # os.UserConfigDir() ($XDG_CONFIG_HOME), the locator reads $HOME/.config, so two config
  # files could name two cores. Silent when unresolved: a Movian Go target needs no core.
  if movian_sdk_locate >/dev/null 2>&1; then export MOVIAN_CORE="$MOVIAN_SDK_CORE"; fi
  exec "$kit" "$@"
}

# The skills' names need the DevKit; no silent fallback to the Python mdev (owner decision 2026-12-19).
devkit_require() {
  local kit; kit="$(devkit_path)"
  if [ ! -x "$kit" ]; then
    echo "mdev: the DevKit is required for '$1' and none is installed at $kit." >&2
  else
    devkit_check "$kit" || true   # prints the version/sha256 mismatch
  fi
  echo "  fix: ./install.sh --devkit /abs/path/to/mdev-$MOVIAN_DEVKIT_PIN_VERSION   (or --devkit-src DIR at $MOVIAN_DEVKIT_PIN_COMMIT)" >&2
  echo "  the old harness is still reachable as: mdev py $*   (Python syntax: no --name for props/log, float --timeout, /tmp/mdev state)" >&2
  exit 1
}

# True when a DevKit binary is installed (it may still fail devkit_check).
devkit_present() { [ -x "$(devkit_path)" ]; }

# True when the DevKit is installed AND passes devkit_check; silent, for callers with a Python fallback.
devkit_usable() { devkit_present && devkit_check "$(devkit_path)" 2>/dev/null; }
