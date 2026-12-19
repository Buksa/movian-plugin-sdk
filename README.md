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

`mdev` on PATH is a thin shim. Commands only the Go [DevKit](https://github.com/Buksa/movian-devkit)
has (`probe`, `prop`, `session`, `agent`, `diag`, `stpp`, `metadata`, `x11`, `legacy`, ...) run the
**pinned** DevKit binary (`lib/devkit.pin`), kept off PATH in `~/.local/lib/movian-sdk/devkit/mdev`.
Names both tools have (`run stop open key shot log props reload watch preview smoke lsp`) still
run the core's Python mdev, because the skills teach its `--name` syntax; the DevKit needs
`--binary` and `--config/--target` instead (DevKit `34ad205`: `cmd/mdev/runtime_session_unix.go:152`,
`cmd/mdev/runtime_attach.go:73-76`; the dev.2/dev.3 live reports show it on M7). Without an installed
DevKit every name, `--help` included, still goes to Python (`bin/mdev:235-240`, case "help and unknown
names still reach Python" in `tests/devkit_shim_selftest.py`). Reach either explicitly: `mdev py ...` (Python, frozen),
`mdev kit ...` (DevKit). `types` and `viewdoc` use the DevKit when installed and fill in the
core's artifacts (`bin/mdev:53-55`, `:112-113`; the fake-DevKit test checks `types` only, not a run against a real core). `mdev doctor` stays the SDK's; with `--config` it is the DevKit's.

Install the DevKit (private repo, no release assets yet; a public release with sha256-checked
download is future work, after parity and 0.2.0):

```
./install.sh --devkit /abs/path/to/mdev            # a binary of the pinned version
./install.sh --devkit-src /abs/path/to/movian-devkit   # builds the pinned commit itself (git archive, not your working tree; needs Go)
```

A rejected DevKit (wrong version, both flags, source without the pinned commit, failed build) is refused
before anything is installed: exit 1, shims and libraries untouched (`install.sh:67-97`; tested for an empty
and an existing installation). Giving the already installed binary to `--devkit` is a no-op (`install.sh:138`). The DevKit is optional until
the skills move to it.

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
