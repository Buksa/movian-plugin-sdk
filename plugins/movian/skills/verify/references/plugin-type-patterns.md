# Test recipes by plugin type

What to actually exercise, and what counts as evidence, for each kind of Movian
plugin. Adapted from a Mimo-format skill that was tracked in no repository;
the rest of that skill duplicated the `movian:run` loop and was not carried over.

The recipes here say *what to exercise*. What the result then licenses you to
claim is `SKILL.md`'s evidence ladder — a recipe running clean is not by itself
a verdict.

Checked against core source; the compiled-plugin section had to be rewritten
(there is no `.so` plugin type) and the fabricated `mdev input` / `mdev resize`
subcommands removed. **The two network-backed types below fail from upstream
more often than from your change** — run the control described in `SKILL.md`
before calling a red run a plugin bug.

## Plugin-Type Testing Patterns

An agent adds `--display :N` to every `mdev run` below: `movian:run`, "Agents: use a private display".

### Media Source Plugins (e.g., anilibria, streaming services)

**Characteristics**: Fetch catalog/metadata from HTTP APIs, render item lists, play media via Movian's player.

**Test patterns**:
- **Catalog load**: Open start page → verify `model.items` populated, `metadata.title` present
- **Pagination/infinite scroll**: Scroll to bottom → `mdev props --name dev` shows new items appended
- **Search**: Open `plugin:search?query=X` → verify results, check error log for API failures
- **Playback**: Open item → `mdev open --name dev 'plugin:play:<id>'` → check `mdev log --name dev --errors` for player init
- **Artwork loading**: Screenshot → verify images render (no broken placeholders)

```sh
# Media plugin smoke
mdev stop --name dev 2>/dev/null
mdev run --name dev -p /path/to/plugin
mdev smoke run health --name dev         # gate: never trust a wedged instance
mdev log --name dev --errors
mdev open --name dev --timeout 15s 'plugin:start'
mdev log --name dev --errors
mdev open --name dev --timeout 15s 'plugin:search?query=test'
mdev log --name dev --errors
rm -f /tmp/plugin-media.png; mdev shot --name dev --out /tmp/plugin-media.png
mdev stop --name dev
```

The recipes below use the DevKit syntax (`movian:run`): every command carries `--name dev`, flags
go before the URL, `shot --out` needs a path that does not exist yet (hence `rm -f`),
and `mdev log --errors` **exits 1 when it matches**, so do not run these under `set -e`.

**Common failures**: API schema changes, auth token expiry, geo-blocking, rate limits, malformed metadata.

---

### Protocol Plugins (SMB2, NFS, WebDAV, etc.)

**Characteristics**: Implement filesystem/network protocols, expose as virtual filesystem, handle auth/signing/keepalive.

**Test patterns**:
- **Mount/share browse**: Open `protocol://server/share` → verify directory listing
- **File read**: Open a media file → verify playback starts, check seek/resume
- **Auth/signing**: Test with signed/unsigned server, verify negotiation (SMB2 signing)
- **Keepalive/idle**: Hold connection open >30s → issue second operation → verify no reconnect
- **Large file/transfer**: Copy large file → verify progress, no truncation
- **Unicode/international**: Filenames with UTF-8, CJK, emoji → verify listing/read

```sh
# SMB2 protocol test (requires running Samba/server)
mdev stop --name dev 2>/dev/null
mdev run --name dev -p /path/to/smb2-plugin
mdev smoke run health --name dev         # gate: never trust a wedged instance
mdev log --name dev --errors
# Browse share
mdev open --name dev --timeout 15s 'smb://server/share'
mdev log --name dev --errors
# Play a file
mdev open --name dev --timeout 30s 'smb://server/share/video.mkv'
mdev log --name dev --errors
mdev props --name dev --depth 2 global/media/current   # wait on the props, not the clock
rm -f /tmp/smb2-playback.png; mdev shot --name dev --out /tmp/smb2-playback.png
mdev stop --name dev
```

**Critical**: Protocol plugins **must** be tested with a persistent UI-backed Movian (`mdev run --name N`, never `--no-ui`; see `CONSTRAINTS.md`). One-shot `smbclient` proves nothing about idle/keepalive paths.

**Common failures**: Signing negotiation, dialect mismatch, keepalive timeout, credential handling, large file offsets, Unicode normalization.

---

### UI/Skin Plugins

**Characteristics**: Replace or extend `.view` files, skins, fonts, GLW widgets; no network logic.

**Test patterns**:
- **View rendering**: Open each modified route → screenshot → compare to baseline
- **Focus/navigation**: drive input, then screenshot — see the input caveat below
- **Skin variants**: Test with each skin (`mdev run --name dev --skin DIR`)
- **Animation/transition**: Screenshot mid-transition (hard) or verify final state

```sh
# Skin/view test
mdev stop --name dev 2>/dev/null
mdev run --name dev -p /path/to/skin-plugin --skin /path/to/skin
mdev smoke run health --name dev         # gate: never trust a wedged instance
mdev open --name dev --timeout 10s 'skin:home'
rm -f /tmp/skin-default.png; mdev shot --name dev --out /tmp/skin-default.png
mdev log --name dev --errors
# Drive focus (see caveat) then capture
mdev x11 key --display :N Down Down Activate   # real X11 keypresses (needs xdotool); :N is the display of the run above
rm -f /tmp/skin-focused.png; mdev shot --name dev --out /tmp/skin-focused.png
mdev stop --name dev
```

**Input caveat.** `mdev key --name N <Action>` sends an action over HTTP
(`/api/input/action/<Name>`, names from `src/event.c`) and reports
`"verified_delivery":false`; `mdev x11 key --display :N <Key>` sends real X11
keypresses through `xdotool` and reports `"application_effect_verified":false`
(both run on dev.8). Whether `x11 key` sets the keypress flag that `isFocused()`
needs, and whether the list cursor appears, is **unverified** on the DevKit (the retired Python
helper was the one that was tested): confirm with `props` or `shot`. Synthetic
`/api/input/action/...` calls do not set the keypress flag, so `isFocused()` and
the visible list cursor stay false. **For any smoke about visible focus, use X11
keypresses** (`CONSTRAINTS.md`, and the `isFocused` row in `movian:view`'s
`glw-view-language.md`).

**Use the `movian:view` skill** for isolated `.view` iteration with live reload.

**Common failures**: Missing view dependencies, font loading, skin variable references, focus traps, layout overflow.

---

### Service Integration Plugins (metadata, subtitles, etc.)

**Characteristics**: Call external APIs (TMDB, OpenSubtitles, etc.), augment media with metadata/subtitles.

**Test patterns**:
- **Metadata fetch**: Play known item → verify `metadata.*` props populated (title, year, plot, poster)
- **Subtitle search/download**: Trigger subtitle search → verify list → select → verify load
- **Rate limit/auth**: Test with/without API key, verify graceful degradation
- **Cache behavior**: Repeat request → verify cached (no network log entries)

```sh
# Metadata plugin test
mdev stop --name dev 2>/dev/null
mdev run --name dev -p /path/to/metadata-plugin
mdev smoke run health --name dev         # gate: never trust a wedged instance
mdev open --name dev --timeout 15s 'plugin:start'
mdev log --name dev --errors
# Open item with known metadata
mdev open --name dev --timeout 15s 'plugin:movie:tt1234567'
mdev props --name dev --depth 3 global/navigators/current/currentpage/model
mdev log --name dev --errors
mdev stop --name dev
```

**Common failures**: API key rotation, schema changes, missing fallbacks, timeout handling.

---

### Compiled Plugins (`"type": "bitcode"`)

Movian accepts exactly three plugin types — `views`, `ecmascript` and `bitcode`
(`src/plugins.c:674-702`). **There is no `.so` plugin type and nothing is ever
`dlopen`ed.** A compiled plugin is LLVM bitcode executed by the bundled VMIR
interpreter, so the usual native concerns — symbol resolution, ABI drift,
`LD_LIBRARY_PATH` — do not apply. Its manifest carries `file`, and optionally
`apiversion` (default 1), `memory-size` (default 4096 KB) and `stack-size`
(default 64 KB); those become the VM's fixed allocation
(`src/plugins.c:679-698`, `src/np/np.c:400`).

**Test patterns**:
- **Core support first**: bitcode loading is compile-time gated on
  `ENABLE_VMIR`. Confirm `CONFIG_VMIR=yes` in the core's `build.debug/config.mak` before
  reading a load failure as a plugin bug — an unsupported core does not even
  reach the `bitcode` branch, so the plugin looks inert with no error naming VMIR.
- **Load test**: `mdev run --name dev` → `mdev log --name dev --errors`. A failure here is reported
  through the plugin loader's error buffer, so it names the control file or the
  missing `file` element rather than a linker message.
- **Sandbox sizing**: the VM's memory and stack are fixed at load. Exhausting
  either is a plugin-side failure and a reason to raise `memory-size` /
  `stack-size` in the manifest — not a core bug.
- **Crash reproduction**: capture a backtrace as for any core crash
  (`debug-flags.md`); the trace runs through the VMIR interpreter frames, not
  through plugin symbols.

```sh
# Bitcode plugin smoke
grep -n CONFIG_VMIR "$(mdev core)/build.debug/config.mak"   # must be yes
mdev stop --name dev 2>/dev/null
mdev run --name dev -p /path/to/bitcode-plugin
mdev smoke run health --name dev         # gate: never trust a wedged instance
mdev log --name dev --errors
mdev open --name dev --timeout 15s 'plugin:start'
mdev log --name dev --errors
mdev stop --name dev
```

**Common failures**: core built without VMIR, missing or misnamed `file` in the
manifest, `apiversion` mismatch, memory/stack exhaustion at the configured size.
