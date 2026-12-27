---
name: run
description: Launch, stop, drive and observe a Movian instance from a plugin repo using the mdev harness — run with a dev plugin, open a route, screenshot, read logs and props, hot-reload views and plugin JS. Use when asked to run or restart Movian, load a plugin into it, open a route, take a screenshot, tail the log, inspect props, or reload a changed file. Judgment about whether a result proves anything lives in the verify skill.
---

# Running Movian from a plugin repo

> **Resolving `mdev` first.** Every `mdev` command below assumes the shim is
> reachable. It often is not: an agent session runs a **non-login,
> non-interactive** shell, which reads neither `~/.profile` nor `~/.bashrc`, so
> `mdev` is on `PATH` only if whatever launched the session happened to put it
> there. (A login shell — `bash -lc` — *is* non-interactive but does read
> `~/.profile`; the shape without any startup file is the plain `bash -c` an
> agent gets.) Do not rely on inheritance.
>
> Once per session, before the first `mdev` command, resolve it and use the
> resolved path for the rest of the session:
>
> ```sh
> command -v mdev \
>   || { p="$(jq -er '.bin // empty' "${MOVIAN_SDK_CONFIG:-$HOME/.config/movian-sdk/config.json}")/mdev" \
>        && [ -x "$p" ] && printf '%s\n' "$p"; } \
>   || { p="${MOVIAN_SDK_BINDIR:-$HOME/.local/bin}/mdev"; [ -x "$p" ] && printf '%s\n' "$p"; }
> ```
>
> Three steps, each earning its place. `jq -er` with `// empty` because a config
> written before the `bin` key existed would otherwise make `.bin + "/mdev"`
> print **`/mdev`** — a nonexistent path, with exit 0. `[ -x ]` because a
> recorded path that no longer exists must not be handed back as an answer. And
> the last step because `./install.sh` **without** a core path installs the shims
> and writes no config at all, so a config-only lookup would report "not
> installed" on a machine where `mdev` is sitting in `~/.local/bin`.
>
> If none of the three answers, the SDK really is absent here — say so rather
> than guessing a path, and point at the installer:
> `cd movian-plugin-sdk && ./install.sh /abs/path/to/movian/checkout`.
> This preamble is repeated in every `movian:*` skill on purpose, because skills
> load individually and you may be holding only this one. `tests/reachable_selftest.py`
> asserts that all seven copies stay identical.


Mechanics only. **What counts as proof is a separate question** — see the
`movian:verify` skill. This skill gets Movian running and gets data out of it.

`mdev` is the SDK's shim. **The pinned Go DevKit is a prerequisite** for everything
below: without a usable one these commands exit 1 with the install hint (`movian:locate`).
The core's Python devtools were removed in Buksa/movian #300 (`08cbfc5`). `mdev py <cmd>` reaches
them only on an older core checkout that still has `support/devtools/mdev`, and fails clearly
otherwise; use the DevKit commands for new work. Check with `mdev doctor` (the `devkit:` line;
absent or stale fails it). Evidence tags below are runs of
`0.2.0-dev.8`–`0.2.0-dev.10` on Movian 5.0.1107.g6a1b1 (2026-12-19) or DevKit source. What still
differs from the Python mdev is under "Moving from the Python mdev" below.

`mdev` finds the core checkout itself (`MOVIAN_CORE`, then the SDK config;
`cmd/mdev/core.go:18-31`), so every command works from any cwd. If it cannot, see
`movian:locate`.

## Agents: use a private display

`mdev` refuses to start a player for an agent on the user's desktop (dev.29; DevKit README,
"Agents and the desktop"). Start your own Xvfb once and pass `--display` to every command
that starts a player: `mdev run`, `mdev smoke run` when it launches the session itself,
`mdev gdb capture` and `mdev gdb scenario`.

```bash
for n in 191 192 193 194 195 196 197 198 199; do   # Xvfb exits if the number is taken: try the next
  read -r -t 10 d < <(exec nohup Xvfb ":$n" -displayfd 3 -screen 0 1280x720x24 -nolisten tcp 3>&1 >/dev/null 2>&1) && break
  kill $! 2>/dev/null
done
if [ -n "$d" ]; then echo "display :$d, Xvfb PID $!"; mdev run --name dev --display ":$d" -p .
else echo "Xvfb did not start; not launching" >&2; false; fi
# when done: mdev stop --name dev, then kill that PID
```

- It needs bash. Note the printed display and PID: a later shell call does not have the variables.
- Use only the display this block printed: the guard checks that a server is Xvfb, not who owns it.
- Do not let `-displayfd` choose the number. Under WSLg, where `/tmp/.X11-unix` is read-only, it never
  finishes, and with `-nolisten unix` it took `:0`, the desktop's number (run).
- Do not wrap a named `mdev run` in `xvfb-run`: Xvfb ends when `mdev` detaches.
- The other examples in these skills leave `--display` out; add it. Commands on a running
  session (`open`, `shot`, `preview`, `reload`, ...) need no display.
- `mdev legacy` has no `--display`: set `DISPLAY=:N` for it. A Movian binary started directly is
  not checked at all: use `env -u WAYLAND_DISPLAY -u WAYLAND_SOCKET DISPLAY=:N GDK_BACKEND=x11 GLFW_PLATFORM=x11`.
- `--allow-desktop` lifts the check for one command. Pass it only when the user asked for a window
  on their desktop. Off Linux `mdev` cannot verify Xvfb, so an agent always needs the flag: ask first.

## The loop

Every command acts on one **named session**. Always pass `--name`: `run` without
it is a foreground supervisor that blocks your shell
(README, "Named background sessions": "An unnamed run remains a foreground supervisor").

```
mdev run  --name dev [--display :N] -p . [--skin DIR] [--dev-flags K=1,K2=1] [--libav-log] [--wipe] [START_URL]
mdev open --name dev [--timeout 20s] URL
mdev shot --name dev [--out PATH] [--if-changed]
mdev stop --name dev
```

- **Flags go before the URL/path.** `mdev open URL --name dev` exits 2 with
  `Usage: mdev open [flags] URL (put flags before URL)` on stderr and nothing on stdout
  (run, dev.28); `mdev open --name dev URL` works. The DevKit uses Go's flag
  parser, which stops at the first positional argument.
- `-p .` loads the plugin you are in; relative `-p`/`--skin` paths resolve against
  **your** cwd. `-p` repeats. `run --name` loads the `viewpreview` helper itself, so
  `mdev preview` needs no extra `-p`, but the view must sit inside a `-p` dir (`movian:view`).
- Editing a `.view`? Load `movian:view` (preview order, fixtures, focus tracing).
- `run` prints one JSON receipt: `name`, `profile`, `log`, `port`, `pid`,
  `ready_verified`, `lease_held`. **`ready_verified:true` means the UI took
  navigation** (GLW has a frame, the start page is open): `open` works at once
  afterwards (README "Named background sessions"; dev.8 live check 5/5 plugin-route
  opens in ~250 ms). `false` is a warning, not a failure: the session is still
  running — wait and `mdev probe --name dev`, or `mdev stop --name dev`. Raise the
  budget with `--ready-timeout 45s` (default 20 s, max 2 m).
- Starting a name that is already running is refused (`named session already running
  or starting`, run). There is no `--force`: `mdev stop --name dev` first. A profile
  survives `stop`; `run --wipe` discards it.
- **Which binary:** `--binary /abs/movian` if given, else the target's `binary` in
  `mdev.json` (`--target`), else `$core/build.debug/movian`; a configured but
  missing binary is an error, never a silent fallback to the C build (README
  "Launch executable precedence"). For a Movian Go binary say so:
  `--binary /abs/movian-go --runtime movian-go --core none` (or a `movian-go`
  target in `mdev.json`). A bare `--binary` is labelled C, and the Go-specific
  preview, smoke and goroutine-evidence paths are skipped. `smoke run` takes the
  same `--runtime` for its auto-launch.
- `--dev-flags k=1` seeds `<persistent>/settings/dev` before launch — the
  profile-scoped way to turn on subsystem debug output. See `movian:verify` →
  `references/debug-flags.md`.
- **Where the state is:** `mdev session --name dev` prints it — `profile`, `log`,
  `socket`, `port`, `pid`. On disk that is
  `<UserConfigDir>/movian-devkit/sessions/<name>/` (`$XDG_CONFIG_HOME` is
  honoured; run: `.../sessions/dev/{persistent,movian.log,control.json}`). Read
  paths from `mdev session`, do not hard-code them. (Python mdev only: `/tmp/mdev/<name>/` and
  `state.json`.)
- Several names coexist (`--name dev`, `--name preview`); each gets its own free
  port (`session` shows it). Every attached command refuses a session whose lease
  is gone (`named session "x" no longer holds its lease`, dev.5 live report), so a
  recycled port is never driven by mistake.

## Observing

```
mdev log   --name dev [--tail N] [--errors]
mdev props --name dev [--depth N] PATH
mdev shot  --name dev --out /abs/x.png [--if-changed]
mdev key   --name dev Down
mdev probe --name dev
```

Output is one JSON value on stdout; errors go to stderr; exit 2 is usage.

- `log`: `{"lines":[...],"log":PATH,"matched":N}`. `--errors` applies the
  standard error filter and **exits 1 when anything matched**
  (`runtime_attach.go:96-128`) — a fresh Movian already logs SQLite and
  `/api/prop/global/userinterfaces` 404 lines (run), so a nonzero `--errors` is
  not by itself a failure of your plugin. Read the lines. It reads the session log
  file; it needs no network.
- `props`: slash-separated path starting at `global`; `--depth` max 8; a scalar
  gives `{"path":..,"value":..}`, a directory gives `child_count` and `children`
  (run). Unnamed children display as `*N`, an HTTP display alias, not a real path
  segment (carried over from the Python text; not re-checked on the DevKit).
- `shot`: with `--out`, **an existing file is not overwritten** (`file exists`,
  exit 1; `runtime_io.go:66`). Without `--out` a timestamped PNG lands in the
  session directory and its path is in the JSON. `--if-changed` writes/compares a
  stable file and **exits 3 with `"unchanged":true`** when the bytes are
  identical (`runtime_attach.go:229-233`). The JSON carries `sha256`; there is no
  `last_shot_hash` state (Python only).
- `open`: `{"title","type","url"}` once URL, type and `loading` match — **the title may be empty and still exit 0** (`runtime_attach.go:183-207`), so check the JSON against what you expect; **exit 1 if the page did
  not settle or the destination is already the current URL** (`cannot verify a new
  transition`, `runtime_attach.go:174`) — to redo the same page use `reload`, or
  open something else first. `--timeout` is a Go duration (`20s`), max 30 s. A
  plugin page that sets `p.type = 'directory'` and `p.loading = false` opens
  fine (dev.8 live check).
- `key`: `{"sent":["Down"],"verified_delivery":false}` — **sent is not took effect**;
  confirm with `props` or `shot` (run; dev.5 live report).
- `probe`: checks that the session answers as a Movian and reports the current
  page's scheme and type; it does not attest which runtime (`runtime_attested:false`).

For structured inspection beyond these:

```
mdev agent snapshot --name dev            # JSON: props, plugins' ECMAScript memory, log tail
mdev stpp --name dev --watch --seconds 5 PATH...   # STPP stream
mdev smoke run health --name dev          # startup + screenshot sanity gate
```

`mdev diag` (no `snapshot` word) and `prop` take `--config FILE --target NAME` (or
`--base-url` for read-only options), not `--name` (their `-h`; `diag snapshot` exits 2). Exact invocations are in `references/httpcontrol-stpp.md`
and `references/prop-debugging.md` of the `movian:verify` skill.

## Reloading without restarting

```
mdev reload --name dev            # .view files: ReloadUI
mdev reload --name dev --js       # dev-plugin JS: ReloadData
mdev watch  --name dev [--js] [--dir DIR] [--shot --out PATH]
```

`reload --js` and `watch --js` **verify per plugin in the log** and say so:
`{"ok":true,"plugins":[{"plugin":DIR,"status":"reloaded"|"failed"|"timeout","detail":LINE}]}`,
exit 1 unless every plugin reloaded (README "Verified reloads"). Run: an edited
title reloaded (`reloaded`, and `open` showed the new title); a `var x = ;` on
line 2 gave `"status":"failed"` with `SyntaxError: ... (line 2)` and exit 1; the
fix gave `reloaded` again; `watch --js` reported all three edits and kept watching
after the failure. `reload --js` reloads **every** `-p` plugin and reopens the
current page, so page state does not survive. `timeout` can mean the plugin was
not loaded at startup — read the log.

Plain `reload` (no `--js`) only sends `ReloadUI` and checks for fresh GLW errors in
the log; it reports `"evidence":"observed fresh log for GLW errors (ReloadUI
emits no per-plugin results)"`. It exited 1 and named the file for a missing view, a
missing include and an unterminated string, on C and on Movian Go (run, dev.29). **A clean exit is
not proof of the result**: only fresh log lines that match its GLW error patterns within 2 s
(`--settle`) count, so take a `shot`. The `movian:view`
skill covers the edit/reload loop. **Older Movian Go builds do not reload dev plugins on
`ReloadData`**: `reload --js` reports `timeout` there and exits 1 (run on `8.4.6.270.g9cb02`); builds from
`8.4.6.290` do reload (README, "Verified reloads").

## Coexistence

Movian instances started outside `mdev` are not owned by it; the DevKit never
signals a PID it merely read from a file (README). Before assuming nothing is
running, match on the **basename**, not a bare substring. To end a session whose
supervisor died, `mdev stop --name N` gives recovery guidance; if the session still
passes its witness, `mdev key --name N Quit` ends it. Do not bypass the lease with
a raw port, and do not delete `owner.lock` (README "Session security").

## Moving from the Python mdev

Breaks to expect when an old note or script says otherwise (`docs/PYTHON-PORT.md`):

- **State root:** `<UserConfigDir>/movian-devkit/sessions/<name>/`, not the Python mdev's `/tmp/mdev/<name>/`.
  Python sessions were not migrated, and `mdev py` did not see DevKit sessions.
- **No `run --force`:** `mdev stop --name N`, then `mdev run --name N ...`.
- **No `reload --shot`:** `mdev reload --name N`, then `mdev shot --name N`.
- **`preview` starts nothing:** it needs a session from `mdev run --name N -p .` with the helper loaded.
- **Default shot name:** with no `--out`, a timestamped PNG in the session directory
  (`--if-changed`: a stable name there).
- **Flags and JSON differ:** flags go before positional arguments; do not parse the Python output shapes.

**GDB** (Linux; needs an external Python-enabled `gdb`): `mdev gdb capture --name N --core DIR
[--display :N]`, `mdev gdb analyze EVENTS.jsonl` (offline), `mdev gdb scenario s3|s4 --name N
[--display :N]`. A failed named `smoke run` keeps a private failure transcript with bounded
log and state (`--out-dir`). When the smoke launched the session itself it also holds a GDB
thread dump (C; reactive attach works on `ptrace_scope=1` hosts since dev.21) or
`goroutines.txt` (Movian Go); `--gdb-collector` adds launch-attached lifecycle probes.

**Input:** `mdev x11 key|move|drag|wheel --display :N` (needs `xdotool`; the display you chose,
not an ambient one). It proves delivery to X11, not that Movian focused or acted: focus
semantics (`isFocused`, list cursor) are unverified, so confirm with `props` or `shot`.

## When there is no built core

`mdev` fails with a diagnosis naming the configured path and the fix. Building
is the core repo's business, not a plugin repo's; see `movian:locate`.
