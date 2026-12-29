#!/usr/bin/env bash
# Starts Xvfb and PulseAudio. With arguments: runs them as a command and exits with its code. Without: stays up.
set -euo pipefail
# with a command, stdout belongs to it alone: no service may hold descriptor 3 open
if (($#)); then exec 3>&1 >&2; fi
mask=$(umask)
umask 077
unset WAYLAND_DISPLAY WAYLAND_SOCKET
# A restarted container keeps /tmp: stale X and PulseAudio locks would block startup.
rm -rf "$XDG_RUNTIME_DIR" "/tmp/.X${DISPLAY#:}-lock" "/tmp/.X11-unix/X${DISPLAY#:}"
mkdir -p "$(dirname "$XAUTHORITY")" "$XDG_RUNTIME_DIR/pulse" "$HOME/.config/pulse"
chmod 700 "$XDG_RUNTIME_DIR" "$XDG_RUNTIME_DIR/pulse" "$HOME/.config/pulse"
touch "$XAUTHORITY"
chmod 600 "$XAUTHORITY"
xauth -f "$XAUTHORITY" add "$DISPLAY" MIT-MAGIC-COOKIE-1 "$(mcookie)"
pulseaudio -D -n --exit-idle-time=-1 --load=module-null-sink --load=module-native-protocol-unix 3>&-
Xvfb "$DISPLAY" -screen 0 1280x720x24 -nolisten tcp -auth "$XAUTHORITY" 3>&- &
xpid=$!
cleanup() {
    local dir base="${XDG_CONFIG_HOME:-$HOME/.config}/movian-devkit/sessions"
    exec 3>&-
    for dir in "$base"/*; do
        [[ -f "$dir/control.json" ]] || continue
        timeout 15s mdev stop --name "${dir##*/}" >&2 || true
    done
    kill "$xpid" 2>/dev/null || true
    wait "$xpid" 2>/dev/null || true
    timeout 5s pulseaudio -k >/dev/null 2>&1 || true
    rm -f "$XDG_RUNTIME_DIR/ready"
}
trap cleanup EXIT
trap 'exit 143' TERM
trap 'exit 130' INT
run_command() {
    local cpid rc sig
    # A background job would get /dev/null as stdin and ignore Ctrl-C. In the foreground bash would hold back `podman stop`.
    (umask "$mask"; trap - INT QUIT; exec -- "$@") <&0 >&3 3>&- &
    cpid=$!
    trap 'sig=1; kill -TERM "$cpid" 2>/dev/null || true' TERM
    # a terminal sends Ctrl-C to the command itself
    trap 'sig=1; [[ -t 0 ]] || kill -INT "$cpid" 2>/dev/null || true' INT
    # a trapped signal ends `wait` early: wait again
    while sig=; rc=0; wait "$cpid" || rc=$?; [[ $sig ]]; do :; done
    exit "$rc"
}
for _ in {1..50}; do
    kill -0 "$xpid" || exit 1
    if pactl info >/dev/null 2>&1 && xdpyinfo -display "$DISPLAY" >/dev/null 2>&1; then
        echo "PulseAudio null sink ready: $(pactl list short sinks | awk 'NR==1 {print $2}')"
        echo "Movian lab: Xvfb ready on $DISPLAY"
        touch "$XDG_RUNTIME_DIR/ready"
        if (($#)); then run_command "$@"; fi
        wait "$xpid"
        exit
    fi
    sleep 0.2
done
echo "Movian lab: PulseAudio or Xvfb readiness timeout" >&2
exit 1
