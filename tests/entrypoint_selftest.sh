#!/usr/bin/env bash
# container/scripts/lab-entrypoint.sh with stub programs: no podman, X server or PulseAudio.
# usage: tests/entrypoint_selftest.sh [another lab-entrypoint.sh]
set -uo pipefail
# omp runs `bash file` inside its own process: $$ is no real process there, and signals could hit omp. No `exec`, same reason.
if [[ $(readlink "/proc/$$/exe") != */bash ]]; then
  [[ -z ${REAL_BASH:-} ]] || { echo "FAIL: needs a real bash" >&2; exit 2; }
  REAL_BASH=1 /usr/bin/env bash "$0" "$@"; exit $?
fi
exec </dev/null
script=$(realpath "${1:-$(dirname "$0")/../container/scripts/lab-entrypoint.sh}")
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir "$T/bin" "$T/tmp"
stub() { printf '#!/bin/sh\n%s\n' "$2" >"$T/bin/$1"; chmod +x "$T/bin/$1"; }
leak="[ ! -e /proc/self/fd/3 ] || echo \"\$0 \$*\" >>'$T/leaks'"  # 3 is the command's stdout
services() {
  stub Xvfb "$leak; echo noise; touch '$T/x-up'; exec sleep 15"
  stub pulseaudio "$leak; echo noise; echo \"\$*\" >>'$T/pulse.log'"
}
services
stub mcookie 'echo 0'
stub pactl 'echo "0 null-sink"'
stub mdev "$leak; echo \"\$*\" >>'$T/mdev.log'"
stub xauth :
stub xdpyinfo "[ -e '$T/x-up' ]"

# The script deletes $XDG_RUNTIME_DIR and the lock files of $DISPLAY in /tmp: both must be ours. No X server can
# have a display that is not a number.
clean=(env -i PATH="$T/bin:/usr/bin:/bin" HOME="$T/home" TMPDIR="$T/tmp" XDG_CONFIG_HOME="$T/config"
  XDG_RUNTIME_DIR="$T/run" XAUTHORITY="$T/home/.Xauthority" DISPLAY=":selftest-$$" PULSE_SERVER="unix:$T/none")
run() { timeout -k 2 5 "${clean[@]}" bash "$script" "$@" 2>"$T/err"; }

bad=0
is() { [[ $2 = "$3" ]] && echo "ok   $1" || { echo "FAIL $1: got '$2', want '$3'"; bad=1; }; }

out=$(run printf '<%s>' 'a b' '' '*'); is 'exit code 0' $? 0
is 'arguments, and nothing else on stdout' "$out" '<a b><><*>'
[[ $bad = 0 ]] || exit 1  # a script that ignores the command would time out in every case below
run sh -c 'exit 7'; is 'exit code 7' $? 7
run no-such-command; is 'unknown command' $? 127
is stdin "$(echo hello | run cat)" hello
is umask "$(umask 027; run sh -c umask)" 0027

mkdir -p "$T/config/movian-devkit/sessions/left"; touch "$T/config/movian-devkit/sessions/left/control.json"
rm -f "$T/pulse.log"
run true
is 'cleanup stops mdev sessions' "$(cat "$T/mdev.log")" 'stop --name left'
is 'cleanup stops PulseAudio' "$(tail -n1 "$T/pulse.log")" -k
rm -r "$T/config"
is 'services and cleanup do not hold stdout' "$(cat "$T/leaks" 2>/dev/null)" ''

# start FILE [command]: in the background, for signals; returns when FILE exists. A background job ignores INT unless told
# otherwise. `timeout --foreground` passes a signal to the script alone, not to its children, and kills it 5 s later.
start() {
  local up=$1; shift
  (trap - INT; exec timeout --foreground -k 5 10 "${clean[@]}" bash "$script" "$@") >"$T/out" 2>"$T/err" & pid=$!
  for _ in {1..50}; do [[ -e $up ]] && break; sleep 0.1; done
}
# 42: the command got the signal and decided. A script that only dies of it itself gives 143 or 130.
for s in TERM INT; do
  start "$T/$s" sh -c "trap 'exit 42' $s; touch '$T/$s'; for i in 1 2 3 4 5 6; do sleep 0.5; done"
  kill -$s $pid; wait $pid; is "$s reaches the command" $? 42
done

rm "$T/x-up"; stub Xvfb 'exit 1'
out=$(run echo ran); is 'no Xvfb: exit code' $? 1; is 'no Xvfb: command not run' "$out" ''
services; stub pulseaudio 'exit 1'
out=$(run echo ran); is 'no PulseAudio: exit code' $? 1; is 'no PulseAudio: command not run' "$out" ''
services

start "$T/run/ready"; sleep 0.5
kill -0 $pid; is 'no command: keeps running' $? 0
is 'no command: ready file' "$(ls "$T/run/ready")" "$T/run/ready"
is 'no command: service lines on stdout' "$(grep -c ready "$T/out")" 2
kill -TERM $pid; wait $pid; is 'no command: TERM' $? 143
exit $bad
