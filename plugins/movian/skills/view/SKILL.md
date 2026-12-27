---
name: view
description: Iterate on GLW `.view` files in a Movian plugin — live reload, isolated single-view preview against a fixture, turning a mockup into a view, widget-local debug tracing, focus/event tracing, and skin overrides. Use when asked to edit or debug a `.view` file, fix GLW layout or focus or rendering, preview a view outside the full app, or iterate on a skin.
---

# GLW view work in a plugin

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


Plugins ship `.view` files, and they are parsed by the same GLW engine as the
built-in skin — so everything here applies whether the file lives in your plugin
or in the core's `glwskins/`.

All commands work from your plugin repo; `mdev` resolves the core itself. Where
a path into the core checkout is needed, `$(mdev core)` supplies it. Command syntax
is the DevKit's (`movian:run`): every attached command takes `--name SESSION`, and
flags go **before** the path or URL. An agent adds `--display :N` to every `mdev run` below:
`movian:run`, "Agents: use a private display".

## Where to iterate: order of work

For a paged M7 catalog, missing cards after Back, or an eager second page, use
[the catalog pager's custom grid wiring](../authoring/references/catalog-pagination.md#custom-grid).
Preserve the existing card layout; `mdev pagination --custom-view DIR` adds only the pager and its demand include.

0. **Static check first, offline:** `mdev check views` (below) — no session, a fraction of a second.
1. **Layout first, in `mdev preview`** on a fixture: one view, no navbar or real data,
   a second per render, and a broken view exits 1 (below). Put the fixture next to the view.
2. **Focus, real data and JS in the live plugin**: `mdev run --name dev -p .`, then
   `open` / `key` / `shot` / `props` (`movian:run`). A fixture cannot show real focus
   order, key handling, or what the plugin JS actually puts in the props.

## The DSL reference set

- `references/glw-view-language.md` — the `.view` language: lexical elements, all
  five assignment operators (`=`, `?=`, `:=`, `<-`, `_=_`), the complete
  expression-function table (90 entries), prop scopes
  (`$self`/`$args`/`$parent`/`$view`/`$clone`/`$ui`/`$core`/`$nav`), event maps,
  and the preprocessor (`#define`/`#import`/`#include`).
  **Read this before writing a `.view` from scratch.**
- `references/glw-widget-catalog.md` — all 51 registered widget classes with
  flags, layout behaviour and class-specific attributes, plus the 116-entry
  global attribute table.
- `references/glw-patterns.md` — worked recipes: page skeleton with a preview
  fixture, list and grid pages, focus highlight, popups, settings rows, plugin
  data binding, debug moves.

`mdev viewdoc --check` diffs those reference docs against the core's C source
tables and exits nonzero on drift. It compares names only, in both directions:
an attribute or expression function present in the core but undocumented here
(`missing-from-doc`), and one documented here that this core does not implement
(`gone-from-source`). The core side comes from `generated/movian-metadata.json`,
so run the core's `support/devtools/metadata/gen.py --check` (the metadata producer, which stays) first before
reading `gone-from-source` as a doc bug — a stale artifact looks the same.

## Fast static check: `mdev check views`

```
mdev check views                       # every .view under the current directory (exclusions below)
mdev check views views/list.view       # or named files; options (--json, --core, --skin) go BEFORE files
```

**Bare `mdev check views` searches the whole current directory, recursively, so `extra/x.view` is checked too.**
It skips, at any depth and without saying so, directories named `node_modules`, `test` or `tests` or starting with `.`,
and symlinks; pass those files explicitly. With no `.view` found it exits 2, or 0 with `--allow-empty` (measured, dev.28).

Run it at the plugin root before every `preview` or `run`; it needs no Movian process, only the
core's `build.debug/movian-analyze` (found through the same core lookup as `mdev lsp`; override with
`--core DIR` or `--analyzer FILE`). Exit 0 = every file `OK`; exit 1 = a diagnostic as
`file:line: message` (an error inside an `#include`d view is reported against that file); exit 2 =
usage or no analyzer (`make BUILD=debug movian-analyze` in the core). `--json` gives one JSON record per file.

It **catches**: an unreadable file, lexer errors (unterminated quote), `#include`/`#define`
errors, parser errors, and — on the analyzer built here — an unknown widget class
(`widget: No such widget: ...`; the DevKit docs call that last one unreliable, so do not lean on it).
It **does not**: evaluate expressions, check props, assets or paths, or show how the skin renders.
A pass is "this parses", not "this looks right"; layout and focus still need `preview` or the live plugin.
(dev.10; measured on a scratch plugin: valid view `OK` exit 0, unterminated quote `view:4: Unterminated quote` exit 1.)

## The edit/reload loop

```
mdev run --name dev -p .                          # once, if not already running
mdev reload --name dev                            # after each edit
mdev shot   --name dev --out /abs/new-path.png    # reload has no --shot in the DevKit
mdev watch  --name dev --dir . --shot --out /abs/watch.png   # or auto-reload on every save
```

`reload`/`watch` send the `ReloadUI` action (handled at `src/ui/glw/glw.c:2522`),
which is a **full view-cache flush** (`glw_load_universe()`,
`src/ui/glw/glw.c:404-423`): the whole widget tree is destroyed and
`universe.view` is rebuilt from scratch. Every `.view` under the active skin is re-parsed on every reload, not
just the file you edited — so an unrelated view with a pre-existing error will
surface on every reload. That also makes reload a full-fidelity replay of a fresh
launch's view loading.

### Known false green

Plain `reload` reports `"evidence":"observed fresh log for GLW errors (ReloadUI emits
no per-plugin results)"` — it looks for `GLW [ERROR]: View error` and `Error FILE:LINE:`
lines (`runtime_reload.go:24`); `preview` adds the helper's own error line
(`runtime_views.go:195`). The Python mdev's same check missed a `.view` **lexer**
error (an unterminated string literal) and a failure to open the target file: it
exited 0 while the view did not load. The DevKit's patterns were **not** tried against
those two cases, so keep the rule:

never treat a green reload as full proof for a change that could fail at
lexer level or on a path typo. Follow with `mdev log --name dev --tail 40` or a
screenshot, and look for any `GLW` line near the reload.

## Reloading plugin JS is a different command

Without `--js`, `mdev reload` and `mdev watch` are **views-only** — they never reload a
dev plugin's JS. For `.js` changes use `--js`, which sends `ReloadData`: it
force-reloads every `-p` plugin's ECMAScript **and** reopens the current page as
a side effect, so page state does not survive. Unlike the view reload it checks the
log per plugin and exits 1 unless each says `reloaded` (`movian:run`, "Reloading
without restarting"; a JS syntax error gave `failed` + exit 1 in the live check).

## Isolated single-view preview

```
mdev run --name preview -p .                       # once; the viewpreview helper is loaded for you
mdev preview --name preview [--fixture fixture.json] [--shot --out /abs/new.png] views/list.view
```

`preview` attaches to a running named session; it does not start one. `mdev run --name N`
loads the `viewpreview` helper automatically (`--no-preview-helper` turns that off),
so no `-p .../viewpreview` is needed. The helper is embedded in the DevKit (dev.10): no core
checkout is looked up, and it works on **C Movian and Movian Go** alike. An explicit `-p DIR` helper still wins. Options go **before** the view path (`mdev preview -h`).
It renders one view with no navbar, sidebar or directory chrome around it, through a
`page.type = "raw"` page whose `metadata.glwview` points at a staged `#include` wrapper that references your original view. Without
`--shot` it prints the `viewpreview:show:...` route it opened; `--shot --out` also saves a PNG.

**The view and the `--fixture` file must each be inside one of the session's `-p` directories**
(the helper's own directory also counts). Otherwise it
refuses with exit 1: `mdev: preview input "../other/list.view" is outside this session's
dev plugin directories; start it with -p DIR`. The core's demo (`support/devtools/viewpreview/views/demo-list.view`) is **not** inside the embedded helper
(which carries only its manifest, JS and `views/error.view`), so it needs the session started with
`-p "$(mdev core)/support/devtools/viewpreview"`; without that, preview refuses it as outside the session. Relative view and `--fixture` paths resolve against your cwd.
A plugin's own view with a relative `source: "../fixtures/pic.png"` rendered the image
(dev.9, screenshot inspected).
`--name preview` is only this skill's convention; any owned session name works.

**`preview` also works on Movian Go** (dev.10; DevKit live report: rendered fixture, include and
image on Go 8.4.6). Behaviour you can rely on: each successful preview prunes the earlier render
directories; a second `preview` while one is running in the same session is refused
(`another preview is running in this session`); options after the view path exit 2 with a usage line
instead of failing silently.

**The fixture is JSON, not a view.** It supplies the page model your view binds
against, so you can iterate on markup without a live data source. Fixtures belong
in your plugin repo next to the views they feed — nothing scaffolds them for you,
so the first one is written by hand.

Schema v1, all three top-level keys optional (an empty `{}` is valid):

```json
{
  "metadata": { "title": "Episodes", "subtitle": "Season 2" },
  "args":     { "id": "42" },
  "nodes": [
    { "type": "item", "url": "x:1",
      "metadata": { "title": "Episode 1", "icon": "../fixtures/img/ep1.png" } }
  ]
}
```

- `metadata` lands on `$self.model.metadata.*`, `args` on `$self.args.*`.
- Each `nodes[]` entry becomes one `page.appendItem(url, type, metadata)`, i.e.
  one child of `$self.model.nodes`. Extra keys on a node are copied onto that
  node's own prop root verbatim — that is how a cloner reaches `$self.episode`.
- Any other top-level key is copied onto `$self.model.*` verbatim.
- Unknown keys are **never rejected**; they simply become props.

Full schema and worked examples: `$(mdev core)/support/devtools/viewpreview/`
— `README.md`, plus `fixtures/minimal.json` (metadata only),
`fixtures/directory-nodes.json` (12 items) and `views/demo-list.view`, the target
view that consumes both.

**A broken preview is never a silent black screen.** Two kinds of error. `mdev` checks the
input paths itself before opening the route: a missing view or fixture, or one outside the
session's `-p` dirs, fails with `mdev: ...` on stderr and exit 1, and **no helper page is
opened**. Past that, malformed fixture JSON or any exception applying it is caught: the page
switches to the preview plugin's own `error.view`, the message appears on screen
in `page.metadata.viewpreviewError` **and** in the log as
`viewpreview: ERROR: <message>`. A GLW parse error in the target view cannot be
caught in JS, but is logged as `GLW [ERROR]: Error <file>:<line>: <message>`.
`mdev preview` looks in the fresh log for the helper's `viewpreview: ERROR:` line and for a
`GLW [ERROR]` line that names your view file, and **exits 1** with `mdev: preview error: <line>`
on stderr if either appears (`runtime_views.go:192-195`). Run on dev.9 (dev.10 adds only the cleanups above): an unclosed `{` gave
`Unexpected end of file`, an unterminated string gave `Unterminated quote`, a missing
`--fixture` file gave `mdev: read preview input ...`; each exit 1. That is `preview`
only: plain `reload` is still not proven for lexer errors (see Known false green).

Worth restating:

- Target views must bind through `$self.model.*` / `$self.args.*`, **not**
  `$page.*`. Some third-party plugin views use `$page.*` by convention, but it
  has no scope root in this core (`src/ui/glw/glw_scope.c:54-61`,
  `src/ui/glw/glw.h:290-297`) and will silently bind nothing.
- Views can be referenced by a plain absolute filesystem path — no scheme prefix
  or symlink needed (`fa_resolve_proto`, `src/fileaccess/fileaccess.c:99-113`: no
  `scheme://` means "assume a plain file").
- `preview` needs a named session started by `mdev run --name N` (that loads the helper).
  A session started with `--no-preview-helper` cannot resolve the preview route; use a
  dedicated `--name`, or `mdev stop --name preview` and start it again.

## Mockup → view

Turning a reference image into a working `.view`. This sequence converged in 7
rounds on the pilot page; follow it in order.

1. **Fixture first.** Extract every piece of visible text and data into a
   schema-v1 fixture (`metadata` for page-level fields, extra top-level keys land
   on `$self.model.*`, `nodes[]` for list rows, per-node extra keys on the node
   root). Generate placeholder art — never commit third-party images. Relative
   `source:` paths resolve against the *view file's* directory
   (`glw_resolve_path` -> `fa_absolute_path`, `src/ui/glw/glw_view_attrib.c:36-59`),
   so `"../fixtures/" + $self.metadata.icon` works from `views/`.
2. **Write convergence criteria before the first render.** Must match: element
   presence and nesting, column proportions, alignment, focus state. Accepted
   deltas: fonts and antialiasing, exact colours, placeholder art, icon glyphs.
   Without this list you will chase pixels forever.
3. **Static gate before every render:**
   `mdev check views <view>` — instant, catches parse errors without touching the instance. Macro note: GLW `#define` bodies
   must be `{ ... }` blocks; expression-shaped macros do not parse.
4. **Render and screenshot:** `mdev preview --name preview --fixture <json> --shot --out /abs/new.png <view>`
   (view and fixture must be inside a `-p` dir of the session), then
   iterate with `mdev reload --name preview` (view edits only: each `mdev preview` stages the
   fixture afresh and reload does not, so after a fixture edit rerun `mdev preview`) + `mdev shot --name preview --out /abs/next.png`. If the
   page never opens or the screenshot endpoint times out, the instance is wedged
   — `mdev stop --name preview` and relaunch (see
   `movian:verify` → `references/CONSTRAINTS.md`).
5. **Compare multimodally**, fix the worst structural delta first, repeat.
   Layout gotchas that each cost a round:
   - In a `container_x`, a child column with its own content constraint ignores
     `weight:` — set `filterConstraintX: true;` on the column so weights govern.
   - To right-align a trailing label, interpose `widget(dummy, { });` and make
     the row's parent column `filterConstraintX: true;`.
   - Progress bars: a `container_z` of a dim full-width quad plus a `container_x`
     of `quad(weight: $self.progress)` / `dummy(weight: 1 - $self.progress)`.
   - `backdrop` border-scaling draws only the vertical border bands — top and
     bottom never render, with skin or custom 9-slice PNGs alike. Build outline
     frames from four quads instead.
6. **Focus states:** the *first* arrow sent to a fresh instance is consumed by the
   mouse→keyboard mode switch, and initial focus lands by weight at page load.
   Drive focus with a few `/api/input/action/up|down` calls before the comparison
   shot, and verify it visually.

## Widget-local debug tracing

Add `debug: true` to one widget for layout-box, texture-size, text-layout and
prop-subscription tracing scoped to **that widget only** — far lower noise than
global tracing for a single-widget investigation:

```view
widget(container_x, {
  debug: true;
  ...
});
```

Anchor: `src/ui/glw/glw_view_attrib.c:1382` — `{"debug", mod_flag, GLW2_DEBUG,
mod_flags2}`. `GLW2_DEBUG` also enables `PROP_SUB_DEBUG` in `glw_view_eval.c`,
and the widget-local prints live in `glw_image.c`, `glw_text_bitmap.c` and
`glw_container.c`.

Remove it before shipping unless the task explicitly wants it kept.

## `--debug-glw` and its two limits

Global event/focus routing logs for the whole UI. Not an `mdev run` flag — see
`movian:verify` → `references/debug-flags.md` for the launch form and
runtime-verified log examples. Two documented limits:

- it does **not** draw layout boxes on every widget — use `debug: true` for that;
- it does **not** make the visual list cursor appear. The row highlight needs real
  GLW keyboard mode, which `/api/input/action/<Action>` does not enable because
  those events are not keypresses. A screenshot that must show the cursor needs a
  real X11 keypress — `mdev x11 key --display :N <Key>` (needs `xdotool`; focus semantics unverified, check with `props` or `shot`).

## Skin overrides

`mdev run --name N --skin <dir>` (core flag, parsed at `src/main.c:733-735`) points GLW at
an alternate skin directory instead of the default. Iterate on a copy rather than the tracked tree:

```
cp -r "$(mdev core)/glwskins/flat" /tmp/skin-experiment
mdev run --name skin-test --skin /tmp/skin-experiment
mdev watch --name skin-test --dir /tmp/skin-experiment --shot --out /tmp/skin-watch.png
```

`--dir` defaults to `.` and resolves against your cwd in the DevKit (`mdev watch -h`); an absolute path is safest. (`--skin` has not been run here; it is in `mdev run -h`.)

## Views from another fork may use builtins this core lacks

A plugin view written against a different Movian fork can call JS builtins this
core does not implement. Observed: `movian-plugin-tmdb/views/posters.view` calls
`isReady()`, which is unimplemented here and renders as the literal text
`Unknown function` in the UI. It is **not** a load failure — the view loads and
reload/preview report clean, while another view in the same plugin works fine.

Treat any view sourced from outside as a candidate for this. A green reload plus
a visibly broken screenshot together mean "unsupported builtin", not "GLW error".
