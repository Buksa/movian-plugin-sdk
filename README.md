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
