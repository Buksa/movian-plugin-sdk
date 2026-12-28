# movian-plugin-sdk

Portable development layer for Movian plugins: the agent-facing knowledge
(skills, templates, verification rules) that lets an AI agent take a plugin
change from edit through build, launch, and proven verification.

The layer splits in two:

- **Knowledge** — skills, plugin templates, typing and verification rules.
  Fully portable; lives here.
- **Execution** — `mdev` and the Movian build. Bound to a checkout of the
  [core repo](https://github.com/buksa/movian); reached from here through an
  explicit locator contract, not vendored.

Delivery targets: Claude Code (plugin marketplace), Codex (`AGENTS.md`
fragment), OMP (`.lsp.json` / `.omp/lsp.json`).

## ⚠️ Disclaimer

This is a personal, experimental hobby project created
for educational and research purposes.

I am not a professional software developer.
This project is developed with extensive assistance
from AI coding tools and agents.

The software may contain bugs, incomplete features,
security vulnerabilities, and unexpected behavior.

- Provided "AS IS", without any warranties.
- Use at your own risk.
- No guarantees of stability, security, or compatibility.
- No obligation to provide support, maintenance, or updates.
- Always back up your data before using this software.

To the fullest extent permitted by applicable law,
the author accepts no liability for any damages or
data loss resulting from the use of this software.

Contributions, improvements, and feedback are welcome.

## mdev and the Go DevKit

`mdev` on PATH is a thin shim. With the **pinned** DevKit installed (`lib/devkit.pin`, kept off PATH in
`~/.local/lib/movian-sdk/devkit/mdev`) it runs the DevKit for everything the skills use
(`run stop open key shot log props reload watch preview smoke`, `probe prop session agent diag stpp metadata x11 legacy ...`):
since DevKit 0.2.0-dev.5 an attached command takes `--name NAME` and finds the session, log and
witness itself (`docs/PYTHON-PORT.md`, "Changes (0.2.0-dev.5)"; README "Named background sessions").
**The DevKit is required** for the skills' names, `lsp`, `--help` and every other name:
without a usable pinned DevKit they exit 1 with the install command (`bin/mdev`, `devkit_require`;
`tests/devkit_shim_selftest.py`, "REQUIRE the DevKit"). `mdev doctor` fails (rc 1) when it is absent or
stale. A core needs no Python devtools: it is recognised by `support/configure.inc` + `src/prop/prop.h`
(`tests/no_core_python_selftest.py`). The core's Python devtools were removed in
Buksa/movian #300 (`08cbfc5`); `mdev py ...` reaches them only in an older core
checkout that still has `support/devtools/mdev`, and fails clearly otherwise. Use the
DevKit commands; `mdev kit ...` runs the DevKit explicitly.
`movian-lsp` runs the DevKit's LSP. `types` and `viewdoc` go to the DevKit
unchanged, which resolves the core's artifacts itself (`cmd/mdev/core.go:18-31`; checked: same result
as the locator with `MOVIAN_CORE` and with the SDK config); the shim only adds `--refs` to `viewdoc`,
which the DevKit finds only through `MOVIAN_SDK_ROOT`. `mdev doctor` stays the SDK's; with `--config` it
is the DevKit's.

Install the DevKit. A plain `./install.sh` downloads the pinned release asset for your OS/arch
([movian-devkit](https://github.com/Buksa/movian-devkit) releases; Linux/macOS, amd64/arm64; needs curl or wget),
checks its sha256 against `lib/devkit.pin`, and only then installs anything. A pin without release digests makes this default refuse clearly: use `--devkit` or `--devkit-src`. A mismatch, no network or an
unsupported platform exits 1 and installs nothing, naming the alternatives:

```
./install.sh                                       # download + sha256-check the pinned release
./install.sh --devkit /abs/path/to/mdev            # a binary of the pinned version
./install.sh --devkit-src /abs/path/to/movian-devkit   # builds the pinned commit itself (git archive, not your working tree; needs Go)
./install.sh --no-devkit                           # do not install or replace a DevKit (an installed one is kept); with none, the skills say it is missing
```

A downloaded binary is marked (`devkit/mdev.release`) and `mdev` re-checks its sha256 on every run; a `--devkit` or
`--devkit-src` binary has another hash and is checked by version only. A rejected DevKit (wrong version, both flags, source without the pinned commit, failed build, bad sha256, failed
download) is refused before anything is installed: exit 1, shims and libraries untouched. The DevKit is installed
before the shims, so a DevKit install failure (for example a directory where `devkit/mdev.new` goes) also leaves the
previous shims; there is no full rollback, and a later failure such as an invalid core path leaves what was already
installed. `--no-devkit` only skips installing a DevKit: it never removes or replaces one that is already installed.
Giving the already installed binary to `--devkit` is a no-op. The skills require the
DevKit (owner decision 2026-12-19).

Status: being charted. See the issue labelled `wayfinder:map`.

## Paginated M7 catalogs

`mdev pagination` copies ES5 and GLW sources into a plugin. It runs in the SDK shim
without a core or DevKit. Use `./bin/mdev` instead of `mdev` from this checkout.

```sh
mdev pagination --demo ./pagerdemo       # offline, 63 cards; new or empty directory
mdev run --name pagerdemo -p ./pagerdemo
mdev open --name pagerdemo pagerdemo:start
mdev stop --name pagerdemo
```

For a plugin, choose **one**: `mdev pagination ./my-plugin` for the four layouts,
or `mdev pagination --custom-view ./my-plugin` to keep an existing grid. Neither
edits the entry point or replaces existing files. [Attach the pager and wire grid events](plugins/movian/skills/authoring/references/catalog-pagination.md).

## Stable playback history

Vendor the ES5 [playback helper](lib/playback.js) into your plugin to keep its
catalog rows and playback on one canonical key, independent of stream URLs,
quality changes and token refreshes. It also comes with `install.sh`; no core,
DevKit or additional runtime dependency is required to copy it. See the
[canonical playback guide](plugins/movian/skills/authoring/references/canonical-playback.md)
for examples, limitations and verification.

## Container

[`container/`](container/README.md) builds four Podman images: one with both Movian engines and this SDK for
plugin checks and view previews without a network or a local core, one that also builds the C core and Movian Go,
one for Movian Go's full check with its Windows variants, and one that builds the Movian Go APK for Android.

## Checks before a commit and a push

```
tests/check setup   # once: pinned betterleaks, agnix, shellcheck (sha256) + core.hooksPath=.githooks
tests/check fast    # pre-commit: secrets in the staged diff, agnix, ShellCheck on the staged snapshot
tests/check full    # pre-push: secrets in the whole history, agnix, ShellCheck, selftests, gate-test
```

`full` needs `(cd lib/i18n && npm ci)` once. A missing tool or one at another version exits 2;
the gate never fixes anything. `tests/gate-test.sh` proves each check fails on a bad input.
`tests/typefloor_selftest.py` is not in the gate: it needs a built Movian core.

## License

MIT, see [LICENSE](LICENSE).
