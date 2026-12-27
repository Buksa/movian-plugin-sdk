#!/usr/bin/env bash
# Real acceptance smoke for M7 (c) or Movian Go (go). Run in an already-started container.
set -euo pipefail
case "${1:-c}" in c|go) runtime="${1:-c}" ;; *) echo 'usage: lab-smoke.sh [c|go]' >&2; exit 2;; esac
dest=$(mktemp -d /artifacts/lab-smoke.XXXXXX)
work=$(mktemp -d)
name="lab-smoke-$$"
started=0
cleanup() {
    if (( started )); then
        if ! mdev stop --name "$name" > "$dest/stop.json"; then
            echo "Stop failed for $name; retained fixture at $work inside the container." >&2
            return
        fi
    fi
    rm -rf -- "$work"
}
trap cleanup EXIT
mdev --version | tee "$dest/version.txt"
mdev doctor | tee "$dest/doctor.txt"
mdev lsp doctor | tee "$dest/lsp-doctor.txt"
mdev pagination --demo "$work/demo"
cd "$work/demo"
mdev check js | tee "$dest/js.txt"
mdev check views | tee "$dest/views.txt"
printf 'var = ;\n' > "$work/demo/bad.js"
set +e
mdev check js "$work/demo/bad.js" > "$dest/rejected-js.txt" 2>&1
rc=$?
set -e
test "$rc" = 1
# Failure must be syntax rejection, not missing analyzer/usage.
grep -q 'bad\.js:1: SyntaxError' "$dest/rejected-js.txt"
printf '@\n' > "$work/demo/bad.view"
set +e
mdev check views "$work/demo/bad.view" > "$dest/rejected-view.txt" 2>&1
rc=$?
set -e
test "$rc" = 1
grep -q "bad\.view:1: Invalid char '@'" "$dest/rejected-view.txt"
rm -- "$work/demo/bad.js" "$work/demo/bad.view"
args=(--name "$name" --display "$DISPLAY" --ready-timeout 90s -p .)
if [[ "$runtime" = go ]]; then
    : "${MOVIAN_GO_BINARY:?MOVIAN_GO_BINARY is unset}"
    args+=(--runtime movian-go --binary "$MOVIAN_GO_BINARY" --core none)
fi
pactl list short sinks | grep . > "$dest/sinks.txt"  # the sound server must answer and have a sink
started=1
mdev run "${args[@]}" > "$dest/start.json"
jq -e '.ready_verified == true' "$dest/start.json" >/dev/null
mdev open --name "$name" pagerdemo:start | tee "$dest/open.json"
jq -e '.url == "pagerdemo:start" and .type == "raw" and .title == "Каталог"' "$dest/open.json" >/dev/null
mdev shot --name "$name" --out "$dest/ui.png" | tee "$dest/shot.json"
test -s "$dest/ui.png"
mdev smoke run health --name "$name" --core "$MOVIAN_CORE" --out-dir "$dest" | tee "$dest/health.txt"
pactl list short sinks | grep . >> "$dest/sinks.txt"  # and still do after the run
mdev stop --name "$name" > "$dest/stop.json"
started=0
printf 'Acceptance artifacts: %s\n' "$dest"
