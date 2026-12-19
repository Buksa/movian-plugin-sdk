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

## mdev and the Go DevKit

`mdev` on PATH is a thin shim. With the **pinned** DevKit installed (`lib/devkit.pin`, kept off PATH in
`~/.local/lib/movian-sdk/devkit/mdev`) it runs the DevKit for everything the skills use
(`run stop open key shot log props reload watch preview smoke`, `probe prop session agent diag stpp metadata x11 legacy ...`):
since DevKit 0.2.0-dev.5 an attached command takes `--name NAME` and finds the session, log and
witness itself (`docs/PYTHON-PORT.md`, "Changes (0.2.0-dev.5)"; README "Named background sessions").
**The DevKit is required for the skills' names** (`run stop open key shot log props reload watch preview smoke`):
without a usable pinned DevKit they exit 1 with the install command and the hint that the old harness is
`mdev py <cmd>` with Python syntax (`bin/mdev`, `devkit_require`; `tests/devkit_shim_selftest.py`, "REQUIRE the
DevKit"). `mdev doctor` fails (rc 1) when it is absent or stale. `lsp` always stays Python. Reach either explicitly:
`mdev py ...` (Python, frozen), `mdev kit ...` (DevKit). `types` and `viewdoc` go to the DevKit
unchanged, which resolves the core's artifacts itself (`cmd/mdev/core.go:18-31`; checked: same result
as the locator with `MOVIAN_CORE` and with the SDK config); the shim only adds `--refs` to `viewdoc`,
which the DevKit finds only through `MOVIAN_SDK_ROOT`. `mdev doctor` stays the SDK's; with `--config` it
is the DevKit's.

Install the DevKit (private repo, no release assets yet; a public release with sha256-checked
download is future work, after parity and 0.2.0):

```
./install.sh --devkit /abs/path/to/mdev            # a binary of the pinned version
./install.sh --devkit-src /abs/path/to/movian-devkit   # builds the pinned commit itself (git archive, not your working tree; needs Go)
```

A rejected DevKit (wrong version, both flags, source without the pinned commit, failed build) is refused
before anything is installed: exit 1, shims and libraries untouched (`install.sh:67-97`; tested for an empty
and an existing installation). Giving the already installed binary to `--devkit` is a no-op (`install.sh:138`). The skills require the DevKit
(owner decision 2026-12-19); a public release with downloadable assets is a later step.

Status: being charted. See the issue labelled `wayfinder:map`.

## Checks before a commit and a push

```
tests/check setup   # once: pinned betterleaks, agnix, shellcheck (sha256) + core.hooksPath=.githooks
tests/check fast    # pre-commit: secrets in the staged diff, agnix, ShellCheck on the staged snapshot
tests/check full    # pre-push: secrets in the whole history, agnix, ShellCheck, selftests, gate-test
```

`full` needs `(cd lib/i18n && npm ci)` once. A missing tool or one at another version exits 2;
the gate never fixes anything. `tests/gate-test.sh` proves each check fails on a bad input.
`tests/typefloor_selftest.py` is not in the gate: it needs a built Movian core.
