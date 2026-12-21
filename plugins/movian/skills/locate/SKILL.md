---
name: locate
description: Find the Movian core checkout and its built binary from inside a plugin repo, and diagnose the locator when mdev or movian-lsp fail. Use when asked where the Movian core is, when `mdev` or `movian-lsp` report an unresolved core, when setting up a machine for Movian plugin work, or when a plugin repo needs the core's devtools (mdev, movian-lsp, the .d.ts generator).
---

# Locating the Movian core from a plugin repo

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


A Movian plugin repo contains no build system and no devtools. Everything that
builds, launches, or inspects Movian lives in a checkout of the **core** repo
(`buksa/movian`), which is a separate repository. This skill is how you reach it.

**Sentinel for delivery checks: `MOVIAN_SDK_LOCATE_OK`.** If you can read this
line, the `movian` plugin is installed and its skills are reaching this session.

## The contract

One designated core per machine, resolved in this order:

1. `MOVIAN_CORE` — environment variable, overrides everything. Scoped to one
   session, so a single agent can target a different core without disturbing
   any other session running on the machine.
2. `~/.config/movian-sdk/config.json` — `{"core": "/abs/path/to/checkout"}`.
3. **Hard fail.** There is deliberately no search fallback: more than one built
   checkout usually exists, and worktree tooling keeps creating more, so a
   heuristic would silently guess wrong.

## Using it

`mdev` and `movian-lsp` on `PATH` are shims that apply the contract for you.
Run them from anywhere — a plugin repo, a subdirectory, any cwd:

```
mdev doctor          # what core resolved, how, and whether it is usable
mdev --help          # the DevKit's help; no usable DevKit -> "DevKit required"
movian-lsp --stdio   # the DevKit's LSP over plugin .js and .view
```

`mdev doctor` is the first thing to run when anything is wrong. It reports the
resolved core and how it resolved, the binary's build time and version, the
checkout's HEAD and how far it is behind `origin/movian6`, whether any C source
is newer than the binary, whether the artifacts that outlive the Python devtools are there
(analyzer, metadata, smoke and preview fixtures; the Python harness is only reported as
`legacy py:` present or absent), and the `devkit:`
line (path and version of the pinned Go DevKit, or `not installed`; a version or
sha256 that is not the pin is a failure) — then runs the DevKit's `lsp doctor`.
The `typefloor:` line is the SDK's own python3 check and is labelled as such. `mdev doctor --config FILE --target NAME` is the DevKit's own
target-registry doctor, a different command.

To point one session at a different core:

```
MOVIAN_CORE=/path/to/other/checkout mdev doctor
```

## Validation is presence, not freshness

The shim checks only that the core exists, carries the C-source markers
`support/configure.inc` and `src/prop/prop.h`, and has an executable
`build.debug/movian`. A core without `support/devtools/mdev` (no Python harness) is valid. It never gates on the binary being current
and never builds anything.

This is deliberate. Plugin work edits JavaScript, which never invalidates the
core's C build, so a freshness gate would fire on nearly every run and train
agents to ignore it. `mdev doctor` reports freshness on demand instead.

## When it fails

Every failure names the offending path and the fix. The common ones:

- **"no Movian core configured"** — neither `MOVIAN_CORE` nor the config file is
  set. Create `~/.config/movian-sdk/config.json` with the core path.
- **"has no support/configure.inc"** (or `src/prop/prop.h`) — causes differ, and the
  second line of the message says which. Read it rather than assuming the path is
  wrong:
  - **no explanatory line, only the generic `fix:`** — the path is not a git
    work tree, so there was nothing further to determine. Point somewhere
    else.
  - *"it is a git checkout, but not of Movian"* — it is version-controlled and
    is some other project. The markers are `support/configure.inc` **and**
    `src/prop/prop.h` in HEAD, together: a bare C project with `src/main.c`
    is not enough, and neither marker alone is. Point somewhere else.
  - *"this revision DOES carry it — the working-tree copy is missing"* — a
    deleted file, or a sparse checkout that excludes `support/`. Restore it
    with the command the message prints, **including its `cd`** — it names the
    checkout root, and running the rest from anywhere else hits a different
    repository:
    **Paste the locator's own command — do not retype it from here.** It
    chooses the source deliberately:
    `git checkout --ignore-skip-worktree-bits -- support/configure.inc`
    restores from the index and keeps a staged modification, while
    `git checkout HEAD --ignore-skip-worktree-bits -- ...` appears only when
    the index has lost the path (a `git rm --cached`). Adding `HEAD` yourself
    to the first form replaces the index too and **discards staged work
    silently**. The `--ignore-skip-worktree-bits` flag is always there: a
    sparse-checkout exclusion refuses the pathspec without it. Updating the
    checkout does nothing in any of these cases; if sparse-checkout is the
    cause, widen the patterns too or the next checkout drops it again.
  - *"that path is inside the Movian checkout at `<root>`"* — you pointed into
    the tree instead of at it. Point at `<root>`.
- **"has no executable build.debug/movian"** — the core is not built. Build it
  **from the checkout that owns its `build.debug`**:

  ```
  cd <core> && ./support/configure-linux-debug.sh && make BUILD=debug -j$(nproc)
  ```

  Never run `configure` from a worktree whose `build.debug` is shared or
  symlinked — it rewrites the shared `config.mak` with that worktree's `TOPDIR`
  and breaks every checkout that shares it, and the breakage surfaces elsewhere
  long after the command that caused it.

- **`mdev lsp doctor` or `mdev doctor` reports `movian-analyze` missing** (or `mdev check views|js` exits 2 naming it) — that target is not
  part of the default build. Add it: `make BUILD=debug -j$(nproc) movian-analyze`.

## Editor and agent intelligence

`movian-lsp` (the DevKit's LSP; `mdev lsp --stdio` is the same server) serves both `.view` and
plugin `.js`. Run in a core checkout it uses that checkout's analyzer; elsewhere, the designated
core. A plugin repo enables it with
one file at its root, `.lsp.json`:

```json
{
  "servers": {
    "movian-lsp": {
      "command": "movian-lsp",
      "args": ["--stdio"],
      "fileTypes": [".view", ".js"],
      "rootMarkers": ["plugin.json"]
    }
  }
}
```

`command` is the **shim on `PATH`**, not a path into the core — the shim resolves
the core itself, which is what makes one config work in every repo. `plugin.json`
as the root marker scopes it to plugin repos rather than any git checkout.

Confirm it took: an OMP session in the repo lists `movian-lsp .view .js` under
LSP Servers instead of `No LSP servers`.

Claude Code gets `.view` diagnostics only: the `movian` plugin's own `.lsp.json` runs
`mdev kit lsp --stdio` and maps `.view` alone (`.js` is deliberately not mapped, it would take
every JS project). Standalone `movian-lsp` covers `.view` **and** `.js`. Claude Code starts `mdev` by name, so the shim directory (default
`~/.local/bin`, or `MOVIAN_SDK_BINDIR`) must be on the `PATH` of the Claude Code process.
`./install.sh --fix-path` only edits `~/.bashrc`; it cannot change a process that is already
running, and a GUI or non-Bash launcher need not read that file. (Re)start Claude Code from
an environment whose `PATH` contains that directory. The right commands are
`mdev lsp --stdio`, `mdev kit lsp --stdio` or `movian-lsp --stdio`; all run the DevKit server.

## Installing the shims

The shims are executables on `PATH`, so the Claude Code plugin cannot deliver
them — a plugin ships skills, not binaries. Install them from the SDK repo:

```
git clone https://github.com/Buksa/movian-plugin-sdk
cd movian-plugin-sdk && ./install.sh /abs/path/to/movian/checkout
```

This writes `~/.local/bin/mdev`, `~/.local/bin/movian-lsp`,
`~/.local/lib/movian-sdk/locate.sh`, and the config file.

### The Go DevKit (`mdev run/open/shot/...`)

The skills' `mdev` commands run the **pinned Go DevKit** (`lib/devkit.pin`: version and commit), kept off `PATH` at
`~/.local/lib/movian-sdk/devkit/mdev`. A plain `./install.sh` downloads the pinned release
(sha256-checked) when the pin carries release digests; a pin without a release refuses and says so.
To use a local binary or a checkout instead:

```
./install.sh /abs/path/to/movian/checkout --devkit-src /abs/path/to/movian-devkit   # builds the pinned commit (needs Go; GOTOOLCHAIN=go1.23.12)
./install.sh /abs/path/to/movian/checkout --devkit /abs/path/to/mdev                # an already built binary of the pinned version
```

A wrong version is refused and installs nothing (`tests/devkit_shim_selftest.py`).
**The DevKit is a prerequisite.** Without a usable one `mdev run|stop|open|key|shot|log|props|reload|watch|preview|smoke`
exit 1 with the install command (`mdev lsp` and `--help` too; no Python fallback), and `mdev doctor` fails with
`devkit: NOT INSTALLED` (or the version mismatch). `types`/`viewdoc` fall back to the SDK's own python3 scripts without one and say so on stderr.
The core's Python devtools were removed in Buksa/movian #300 (`08cbfc5`); `mdev py` reaches them
only on an older core checkout that still has `support/devtools/mdev`, and fails clearly otherwise.
Use the DevKit commands. Named
sessions are Unix only (README, "Named background sessions"). `movian-lsp` needs the DevKit too.
