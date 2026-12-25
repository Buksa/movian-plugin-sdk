#!/usr/bin/env bash
# Install the Movian SDK execution shims.
#
# The Claude Code plugin channel delivers skills (markdown) only; `mdev` and
# `movian-lsp` are executables on PATH, so they need this second channel.
#
# Usage:  ./install.sh [--fix-path|--unfix-path] [/abs/path/to/movian/core/checkout]
#
# The path argument is optional: omit it to install the shims without touching
# an existing ~/.config/movian-sdk/config.json.
#
#   --fix-path    make the shims reachable from ordinary terminals and from
#                 `ssh host 'mdev ...'`, by writing a delimited managed block
#                 into ~/.bashrc above its interactive guard. OPT-IN: without
#                 this flag nothing outside the SDK's own directories is
#                 touched, only a warning is printed (movian-plugin-sdk#39).
#   --unfix-path  remove that block again.
#   (default)         download the pinned DevKit release asset for this OS/arch (curl or wget),
#                     check its sha256 against lib/devkit.pin, then install it. Base URL override:
#                     MOVIAN_DEVKIT_BASE_URL. No network or unsupported platform: the error names
#                     the two options below.
#   --no-devkit       do not install or replace a DevKit; an already installed one is kept, and with
#                     none the skills report the DevKit missing.
#   --devkit FILE     install an already built Go DevKit `mdev` (must be the pinned
#                     version in lib/devkit.pin) as the binary the shim runs.
#   --devkit-src DIR  build it from a movian-devkit checkout at the pinned commit
#                     (needs Go; GOTOOLCHAIN=go1.23.12 is used). Not both.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
bindir="${MOVIAN_SDK_BINDIR:-$HOME/.local/bin}"
libdir="${MOVIAN_SDK_LIBDIR:-$HOME/.local/lib/movian-sdk}"
config="${MOVIAN_SDK_CONFIG:-$HOME/.config/movian-sdk/config.json}"

# This script had no option parsing at all until #34: `$1` was positionally the
# core path, so `./install.sh --fix-path` would have been read as one and
# rejected for not being absolute.
core=""
fixmode=""
devkit=""
devkit_src=""
no_devkit=""
downloaded=""
while [ $# -gt 0 ]; do
  arg="$1"; shift
  case "$arg" in
    --devkit)     [ $# -gt 0 ] || { echo "error: --devkit needs a file" >&2; exit 1; }; devkit="$1"; shift ;;
    --devkit-src) [ $# -gt 0 ] || { echo "error: --devkit-src needs a directory" >&2; exit 1; }; devkit_src="$1"; shift ;;
    --no-devkit)  no_devkit=1 ;;
    --fix-path)   fixmode=apply ;;
    --unfix-path) fixmode=remove ;;
    # Print the header comment, and stop at the first line that is not one.
    # A fixed line range leaked `set -euo pipefail` and the line after it into
    # the help text as soon as the header grew.
    -h|--help)    sed -n '2,/^[^#]/p' "${BASH_SOURCE[0]}" | sed '/^[^#]/d; s/^# \{0,1\}//'; exit 0 ;;
    -*) echo "error: unknown option '$arg'" >&2; exit 1 ;;
    *)
      [ -z "$core" ] || { echo "error: more than one core path given" >&2; exit 1; }
      core="$arg"
      ;;
  esac
done

# The bindir is validated as strictly as the core path (below), and for a
# sharper reason: `--fix-path` writes this string into ~/.bashrc, where a
# relative entry lands at the FRONT of PATH in every shell and resolves against
# whatever directory the user is in. A `./mybin/git` in any checked-out
# repository would then run instead of git. Normalising also collapses a
# trailing slash, which the textual PATH scrub and the `$bindir/mdev`
# comparison would otherwise treat as a different directory -- reporting a
# working install as UNREACHABLE.
. "$here/lib/locate.sh"
. "$here/lib/reachable.sh"
bindir="$(movian_sdk_normalise_bindir "$bindir")" || exit 1

# The DevKit is checked (flags, pin, source checkout, build) BEFORE anything is installed:
# a rejected --devkit/--devkit-src changes nothing, not even the shims.
if [ -n "$devkit" ] && [ -n "$devkit_src" ]; then
  echo "error: give --devkit or --devkit-src, not both" >&2; exit 1
fi
if [ -n "$no_devkit" ] && { [ -n "$devkit" ] || [ -n "$devkit_src" ]; }; then
  echo "error: --no-devkit cannot be combined with --devkit or --devkit-src" >&2; exit 1
fi
if [ -z "$devkit" ] && [ -z "$devkit_src" ] && [ -z "$no_devkit" ]; then
  # shellcheck source=lib/devkit.pin
  . "$here/lib/devkit.pin"
  MOVIAN_SDK_LIB="$here/lib"
  . "$here/lib/devkit.sh"
  hint="  fix: ./install.sh --devkit /abs/path/to/mdev, ./install.sh --devkit-src DIR (needs Go), or ./install.sh --no-devkit"
  plat="$(devkit_platform)" || { echo "error: no DevKit release for $(uname -s)/$(uname -m)" >&2; echo "$hint" >&2; exit 1; }
  var="MOVIAN_DEVKIT_PIN_SHA256_${plat//-/_}"; want="${!var:-}"
  [ -n "$want" ] || {
    echo "error: lib/devkit.pin has no release digest for $MOVIAN_DEVKIT_PIN_VERSION on $plat: this pin has no verified release, so nothing is downloaded" >&2
    echo "$hint" >&2; exit 1; }
  url="${MOVIAN_DEVKIT_BASE_URL:-https://github.com/Buksa/movian-devkit/releases/download/v$MOVIAN_DEVKIT_PIN_VERSION}/mdev-$plat"
  # The trap owns exactly this directory, on every exit path.
  build_dir="$(mktemp -d)"
  trap 'rm -rf -- "$build_dir"' EXIT
  echo "Downloading $url"
  if command -v curl >/dev/null; then curl -fsSL --retry 2 -o "$build_dir/mdev" "$url"
  elif command -v wget >/dev/null; then wget -q -O "$build_dir/mdev" "$url"
  else echo "error: neither curl nor wget is installed" >&2; echo "$hint" >&2; exit 1; fi || {
    echo "error: could not download $url" >&2; echo "$hint" >&2; exit 1; }
  if [ "$(devkit_sha256 "$build_dir/mdev")" != "$want" ]; then
    echo "error: sha256 of the downloaded $plat asset does not match lib/devkit.pin; nothing installed" >&2
    echo "$hint" >&2
    exit 1
  fi
  chmod 755 "$build_dir/mdev"
  devkit="$build_dir/mdev"
  downloaded=1
fi
if [ -n "$devkit_src" ]; then
  [ -d "$devkit_src" ] || { echo "error: '$devkit_src' is not a directory" >&2; exit 1; }
  command -v go >/dev/null || { echo "error: --devkit-src needs Go on PATH" >&2; exit 1; }
  # shellcheck source=lib/devkit.pin
  . "$here/lib/devkit.pin"
  if ! git -C "$devkit_src" cat-file -e "$MOVIAN_DEVKIT_PIN_COMMIT^{commit}" 2>/dev/null; then
    echo "error: $devkit_src has no commit $MOVIAN_DEVKIT_PIN_COMMIT (the pin)" >&2
    echo "  fix: git -C $devkit_src fetch, or point --devkit-src at a checkout that has it" >&2
    exit 1
  fi
  build_dir="$(mktemp -d)"
  trap 'rm -rf -- "$build_dir"' EXIT
  # Build the pinned commit itself, never the working tree (local edits would install as "pinned").
  mkdir "$build_dir/src"
  git -C "$devkit_src" archive "$MOVIAN_DEVKIT_PIN_COMMIT" | tar -x -C "$build_dir/src" || { echo "error: could not export $MOVIAN_DEVKIT_PIN_COMMIT" >&2; exit 1; }
  (cd "$build_dir/src" && GOTOOLCHAIN=go1.23.12 go build -o "$build_dir/mdev" ./cmd/mdev) || { echo "error: go build failed" >&2; exit 1; }
  devkit="$build_dir/mdev"
fi
if [ -n "$devkit" ]; then
  [ -f "$devkit" ] && [ -x "$devkit" ] || { echo "error: '$devkit' is not an executable file" >&2; exit 1; }
  # shellcheck disable=SC2034 # read by the sourced devkit.sh
  MOVIAN_SDK_LIB="$here/lib"  # devkit.sh reads the pin from here
  . "$here/lib/devkit.sh"
  devkit_check "$devkit" || exit 1
fi

mkdir -p "$bindir" "$libdir" "$(dirname "$config")"

# Never clobber silently: an existing file that differs is backed up first.
# Shims carry a default MOVIAN_SDK_LIB; rewrite it so a non-default --libdir
# install produces a shim that actually finds its own resolver. MOVIAN_SDK_ROOT
# is stamped the same way: `mdev viewdoc` validates docs that live in this
# checkout, so the installed shim has to remember where the checkout is. It is
# recorded, never searched for — same contract as the core locator.
install_file() {
  local src="$1" dst="$2" tmp
  tmp="$(mktemp)"
  sed -e "s|^MOVIAN_SDK_LIB=.*|MOVIAN_SDK_LIB=\"\${MOVIAN_SDK_LIB:-$libdir}\"|" \
      -e "s|^MOVIAN_SDK_ROOT=.*|MOVIAN_SDK_ROOT=\"\${MOVIAN_SDK_ROOT:-$here}\"|" \
      "$src" > "$tmp"
  if [ -e "$dst" ] && ! cmp -s "$tmp" "$dst"; then
    local bak
    bak="$dst.bak-$(date +%Y%m%d%H%M%S)"
    cp -p "$dst" "$bak"
    echo "  backed up existing $dst -> $bak"
  fi
  install -m "${3:-755}" "$tmp" "$dst"
  rm -f "$tmp"
  echo "  installed $dst"
}

echo "Installing Movian SDK shims:"
# Install the DevKit binary validated above, BEFORE the shims: a DevKit failure then leaves the
# previous shims alone. It lives off PATH, in $libdir/devkit/, so the shim stays the only mdev.
# Staged next to the target and renamed: a failure leaves the old one. (Later failures, such as a
# bad core path, still leave what was installed by then: there is no full rollback.)
if [ -n "$devkit" ]; then
  kitdir="$libdir/devkit"
  mkdir -p "$kitdir" || exit 1
  if [ "$devkit" -ef "$kitdir/mdev" ]; then
    echo "  kept $kitdir/mdev (already the installed binary)"
  else
    for t in "$kitdir/mdev.new" "$kitdir/mdev"; do
      if { [ -e "$t" ] || [ -L "$t" ]; } && { [ -L "$t" ] || [ ! -f "$t" ]; }; then
        echo "error: $t exists and is not a regular file; remove it and rerun" >&2; exit 1
      fi
    done
    install -m 755 "$devkit" "$kitdir/mdev.new" || { echo "error: could not stage $kitdir/mdev.new" >&2; exit 1; }
    mv -f "$kitdir/mdev.new" "$kitdir/mdev" || { echo "error: could not install $kitdir/mdev" >&2; exit 1; }
    echo "  installed $kitdir/mdev ($("$kitdir/mdev" --version | head -1))"
    # Mark the origin: devkit_check re-verifies the sha256 only for a release download. Not touched
    # when the installed binary itself was given: it keeps whatever origin it had.
    if [ -n "$downloaded" ]; then : > "$kitdir/mdev.release"; else rm -f "$kitdir/mdev.release"; fi
  fi
fi

install_file "$here/lib/locate.sh" "$libdir/locate.sh"
install_file "$here/lib/reachable.sh" "$libdir/reachable.sh"
install_file "$here/lib/devkit.sh" "$libdir/devkit.sh"
install_file "$here/lib/devkit.pin" "$libdir/devkit.pin"
install_file "$here/lib/viewdoc.py" "$libdir/viewdoc.py"
install_file "$here/lib/typefloor.py" "$libdir/typefloor.py"
install_file "$here/lib/pagination.py" "$libdir/pagination.py"
install_file "$here/lib/playback.js" "$libdir/playback.js" 644
pagination_tmp="$(mktemp -d "$libdir/.pagination.XXXXXX")"
chmod 755 "$pagination_tmp"
mkdir -p "$pagination_tmp/lib" "$pagination_tmp/views" "$pagination_tmp/demo"
for template in "$here"/lib/pagination/{lib/*.js,views/*.view,demo/*.js,demo/*.json}; do
  relative="${template#"$here/lib/pagination/"}"
  install -m 644 "$template" "$pagination_tmp/$relative"
done
rm -rf -- "$libdir/pagination"
mv -- "$pagination_tmp" "$libdir/pagination"
install_file "$here/bin/mdev" "$bindir/mdev"
install_file "$here/bin/movian-lsp" "$bindir/movian-lsp"

if [ -n "$core" ]; then
  case "$core" in
    /*) ;;
    *) echo "error: core path must be absolute, got '$core'" >&2; exit 1 ;;
  esac
  [ -d "$core" ] || { echo "error: '$core' is not a directory" >&2; exit 1; }
  # The same diagnosis the locator gives, at the moment the path is first
  # named. Without this a new user following the documented setup with a
  # genuine Movian checkout on an older revision is told it is "not a Movian
  # checkout" and never reaches the shim that would have said otherwise.
  if marker="$(movian_sdk_core_missing_marker "$core")"; then
    echo "error: $(movian_sdk_shquote "$core") has no $marker" >&2
    movian_sdk_explain_missing_marker "$core" "$marker"
    exit 1
  fi
  printf '{\n  "core": "%s"\n}\n' "$core" > "$config"
  echo "  wrote $config -> $core"
elif [ -f "$config" ]; then
  echo "  kept existing $config"
else
  echo
  echo "No core configured. Either re-run with the checkout path:"
  echo "    ./install.sh /abs/path/to/movian"
  echo "or write $config yourself:"
  echo "    {\"core\": \"/abs/path/to/movian\", \"bin\": \"$bindir\"}"
  echo "  the \"bin\" key is how the skills resolve mdev without PATH; a config"
  echo "  without it makes them report the SDK as not installed."
fi

# Record WHERE the shims went. Until #34 nothing on the system knew: `bindir`
# was a local here, absent from the config and from the shims' own stamps, so
# anything resolving them had to guess `~/.local/bin` — a guess that fails
# silently under MOVIAN_SDK_BINDIR, because that variable lives in this shell
# and is never exported into the agent session that needs it. The skills read
# this key instead of relying on PATH (movian-plugin-sdk#41).
#
# Merged with jq rather than rewritten, so a config carrying "core" keeps it.
# Only written when a config exists or was just created: an install with no
# core at all has nothing for mdev to do, and inventing a config here would
# turn the locator's "no Movian core configured" into "has no usable core key".
if [ -f "$config" ]; then
  tmpcfg="$(mktemp)"
  # Report the merge honestly. `jq ... && cat ...` swallows a jq failure -- it
  # is not the last command of the AND-list, so `set -e` does not fire -- and
  # the script would then print that the bindir was recorded when the config
  # was untouched, leaving the skills' fallback with no "bin" key to read.
  # The write is guarded too, not just the jq. jq SUCCEEDS on a read-only
  # config -- it writes to $tmpcfg -- so the failure landed on the unguarded
  # `cat > "$config"`, and `set -e` aborted the script from INSIDE the branch
  # meant to report honestly: no WARNING, no reachability report, and $tmpcfg
  # left behind.
  if jq --arg bin "$bindir" '. + {bin: $bin}' "$config" > "$tmpcfg" 2>/dev/null &&
     cat "$tmpcfg" > "$config" 2>/dev/null; then
    echo "  recorded bin -> $bindir in $config"
  else
    echo "  WARNING: could not record bin in $config" >&2
    echo "  it is not valid JSON, jq is unavailable, or the file is not writable." >&2
    echo "  The skills resolve mdev through this key, so fix the file and rerun:" >&2
    echo "    {\"core\": \"/abs/path/to/movian\", \"bin\": \"$bindir\"}" >&2
  fi
  rm -f "$tmpcfg"
fi

# The reachability question, asked of the shells that will RUN mdev rather than
# of this one. The check it replaces tested `:$PATH:` of the installer's own
# shell, which is wrong in both directions at once (movian-plugin-sdk#34): it
# warned from a shell that happened to carry the directory, and stayed silent
# from a login shell while every ordinary terminal failed.
# (Both libraries are already sourced above, to validate the bindir before it
# reaches a directory, a config, or a startup file.)

if [ -n "$fixmode" ]; then
  echo
  echo "PATH:"
  movian_sdk_fix_path "$HOME/.bashrc" "$bindir" "$fixmode"
fi

echo
movian_sdk_reachability_report "$bindir"
if [ "$MOVIAN_SDK_REACH_WORST" != REACHABLE ]; then
  echo
  movian_sdk_explain_unreachable "$bindir" "$here" "$MOVIAN_SDK_REACH_WORST"
fi
# Deliberately not a gate: the files ARE installed, and reachability is a
# property of the user's shell configuration. Same ruling as the locator's —
# a command, not a gate (movian-plugin-sdk#3).

echo
# THIS shell cannot see what was just installed unless the bindir was already on
# its PATH before the script started -- PATH is inherited at exec time, and no
# amount of installing changes a running process's environment. Saying so is the
# difference between "it works, open a new terminal" and a user typing `mdev`,
# getting `command not found`, and concluding the install failed.
#
# The test is which mdev WINS, not whether the directory appears in PATH. An
# older shim earlier in PATH shadows the one just installed, and then
# `mdev doctor` would report on a different executable entirely -- which is why
# the probe above compares `command -v mdev` against "$bindir/mdev" rather than
# testing membership. The same comparison decides the advice.
this_shell_sees_it=0
if [ "$(command -v mdev 2>/dev/null || true)" = "$bindir/mdev" ]; then
  this_shell_sees_it=1
fi

echo
if [ "$this_shell_sees_it" -eq 1 ]; then
  echo "Verify from any plugin repo (not from the core):"
  echo "    mdev doctor"
elif [ "$MOVIAN_SDK_REACH_WORST" = UNREACHABLE ] &&
     [ "${MOVIAN_SDK_REACH_LOGIN:-}" != REACHABLE ] &&
     [ "${MOVIAN_SDK_REACH_INTERACTIVE:-}" != REACHABLE ]; then
  # No fresh shell would find it either, so telling the reader to open a new
  # terminal sends them to reproduce the same failure and contradicts the
  # --fix-path advice printed just above.
  echo "A new terminal will NOT help: no startup file puts $bindir on PATH."
  echo "Apply the fix above first, then open a new terminal and verify:"
  echo "    mdev doctor"
else
  echo "This shell will NOT see mdev: its PATH was fixed when it started, before"
  echo "$bindir was installed. That is expected and is not a failed install."
  echo
  echo "Open a new terminal, or reload this one:"
  echo "    exec \"\$SHELL\" -l"
  echo
  echo "Then verify from any plugin repo (not from the core):"
  echo "    mdev doctor"
fi
