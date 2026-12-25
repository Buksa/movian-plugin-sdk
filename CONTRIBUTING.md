# Contributing to the canon

## The rule that decides where something goes

**Sort by audience. One home per line. Never duplicate.**

Content whose reader is a **plugin developer** lives here. Content whose reader
is a **core developer** lives in [buksa/movian](https://github.com/buksa/movian).
The core repo installs the `movian` plugin, so it keeps the shared half without a
second copy. This is the structural cure for drift — there is no sync step to
forget, because there is nothing to sync.

One deliberate exception: **documentation of the core's own API surface stays
beside the code it describes**, even though plugin developers read it. Moving
`PLUGIN_API_REFERENCE.md` away from the C it documents would trade one drift for
a worse one. It is *delivered* instead — the `movian:api` skill routes to it
through the locator.

## The channel rule

Every canon item must declare which of the two delivery channels it rides.

| channel | carries | how it reaches a repo |
|---|---|---|
| **Marketplace** | markdown skills | `plugins/movian/skills/<name>/SKILL.md`, auto-discovered, namespaced `movian:<name>`, user scope, **zero files added** to the target repo |
| **`install.sh`** | executables on `PATH` | `bin/`, `lib/` — a plugin ships skills, not binaries |

If you are adding something that must be *run* rather than *read*, it is the
second channel, and the marketplace cannot deliver it. That is not a limitation
to work around; it is why `install.sh` exists.

## Skills

```
plugins/movian/skills/<name>/
  SKILL.md
  references/*.md      # optional, loaded on demand
```

The `name` in the frontmatter becomes `movian:<name>`. Keep it short — the plugin
name is already a permanent prefix.

Write `description` so it names the **triggers**: what the user asks that should
pull this skill in. It is the only part loaded into every session, so it earns
its tokens by routing accurately, not by summarising.

Never assume the core checkout is the cwd. Anything reaching into the core goes
through `$(mdev core)`; anything runnable goes through `mdev`, which resolves the
core itself.

## Iterating

Installed plugins are served from a **versioned cache**, so editing this working
tree changes nothing a session sees. Iterate with:

```
claude --plugin-dir "$PWD/plugins/movian"
```

and install for real use. After pushing, `claude plugin update movian@movian-plugin-sdk`
picks the change up — every commit is a new version, which is why `version` is
deliberately absent from both manifests.

Validate before pushing:

```
claude plugin validate .
```

The warning about a missing `version` is expected.

## Review

**A claim about Movian behaviour must show where it comes from:** a core
`file:line` (name the branch or revision when it matters), or a run that shows
it (a commit, an issue, an `mdev` session). A reviewer rejects a claim with
neither, however plausible it reads. When the evidence is a run and the
mechanism was not traced in the core, say so in the text.

## `tests/`

Checks for the `install.sh` channel — the parts that are run rather than read.
Not installed; run from the checkout.

```
python3 tests/typefloor_selftest.py --dts "$(mdev core)/generated/movian-api.d.ts"
python3 tests/locate_selftest.py
python3 tests/reachable_selftest.py
python3 tests/devkit_shim_selftest.py
python3 tests/pagination_selftest.py
node tests/pagination_selftest.js
node tests/playback_selftest.js
(cd lib/i18n && npm ci) && node tests/i18n_extract_selftest.js
```

The first needs a core whose artifact currently passes, and says so if given one
that does not.

The second needs **no Movian core and no SDK configuration** — it builds each
kind of broken core on disk, requires the locator to name that cause and not
another's, and then RUNS the fix each message prints to check it actually works.
It does need `git`, `bash` and Python on PATH, and it writes synthetic
repositories under `TMPDIR`.

The third asks whether the installed shims are reachable from the shells that
will actually run them — including the case that used to pass **silently**, an
install run from a *login* shell on a machine whose `~/.bashrc` lacks the
directory. It builds Debian-shaped synthetic homes under `TMPDIR` and drives real
`bash -lc` / `-ic` / `-c`, and it runs the fix its own warning prints. One case explicitly
sources the fixture `.bashrc` from a noninteractive `bash -c`; that checks shell startup-file
semantics, not whether an SSH server sources the file. It needs `jq` and `awk` alongside the
rest. Behavioral cases always use vendored Debian-shaped dotfiles; if host `/etc/skel` exists,
one separate case compares the fixture against it, otherwise only that fidelity check is
reported unverifiable.

`devkit_shim_selftest.py` needs no Movian, Go or DevKit: a fake DevKit script (answers `--version`,
echoes argv) and a fake core. It checks, for the names it lists (not every
name, not `viewdoc` or `preview`): which reach the DevKit and which reach legacy Python
mdev only on older cores that still ship it, `--help`
and unknown names with no DevKit installed, the version pin, the `types` default `--dts`, and
`install.sh --devkit`/`--devkit-src` (rejections change nothing, a dirty source tree is not built, a failed build leaves no temp dir,
reinstalling the installed binary works), and the default download against a local fake release (`MOVIAN_DEVKIT_BASE_URL=file://...`, a copy of the SDK whose pin holds the fake asset's hash): good asset installs, wrong sha256 / missing asset / unsupported platform install nothing, `--no-devkit`. It does not check argument boundaries or a child's exit code. Bumping the DevKit pin: publish the DevKit release first, then in `lib/devkit.pin` set
`MOVIAN_DEVKIT_PIN_VERSION`, `MOVIAN_DEVKIT_PIN_COMMIT` and one `MOVIAN_DEVKIT_PIN_SHA256_<os>_<arch>` per asset
(linux/darwin, amd64/arm64) copied from the release's `SHA256SUMS` (verify by downloading the asset and running
`sha256sum`), rerun the selftest, then do a real `./install.sh` into a scratch HOME and `mdev doctor`.

The fourth checks `lib/i18n/extract.js` (see `lib/i18n/README.md`): one fixture
case per rule, and [STT for Movian (formerly SmartTwitchTV)](https://github.com/Buksa/movian-plugin-stt) as it was before its English/Russian
commit [48831a4](https://github.com/Buksa/movian-plugin-stt/commit/48831a4), where every string that commit translated must be found
(the fixture is a copy, so the test runs offline). The view half
needs the core's `movian-analyze`; without it the test says SKIPPED for views and
checks the JS half only.

Anything added here should be able to **fail** for a stated reason: this suite
exists because `mdev types` now makes a claim about the core's artifact, and a
claim nothing can falsify is the bug it was written to prevent. The reachability
half earns its place the same way, and states its limits. Three properties of
its probe each produce a confident *wrong answer* rather than an error when
omitted — an unscrubbed `PATH`, a missing `</dev/null`, an unresolved tool path —
and each has a case that fails when that property is removed, verified by
removing it. A fourth, `timeout -s KILL`, is **not** provable here: measured,
SIGTERM and SIGKILL give the same verdict, the same elapsed time and the same
orphaned grandchild. It is kept as defence against a bash that ignores SIGTERM,
and the case says so rather than claiming a green tick it has not earned.

## `salvage/`

Staging for content rescued from untracked machine state. It sits outside
`plugins/movian/`, so **nothing there is delivered**. Adapt it into a skill, then
delete it from `salvage/`.
