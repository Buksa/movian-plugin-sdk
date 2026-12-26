---
name: authoring
description: >-
  How a Movian plugin is written — the idioms, dialect and mechanism choices that no
  artifact carries. Use before writing or changing plugin JS — the entry point and its
  scope, service and route registration, page items and metadata, pagination, search,
  HTTP and caching, settings. What the API *is* comes from movian:api and the generated
  .d.ts; this is what to do with it.
---

# Authoring a Movian plugin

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


Derived from the nine plugins that exist — HDRezka, trakt, m7-jellyfin, anilibria,
youtube, qobuz, tmdb, dailymotion, soap4.me — and from the core that runs them.
**No authoring documentation ever existed**, so this does not codify common practice;
it records where independent authors converged (the API led them there) and chooses
where they diverged (it did not).

## Reading the evidence tags

Every rule carries one. **The tag is your permission to deviate.**

| tag | means | deviate |
|---|---|---|
| `[CORE]` | read out of the core's own source | never — it is how the C behaves |
| `[9/9]` | all nine do it because the API offers nothing else | never |
| `[n/9]` | measured convergence among independent authors | with a reason |
| `[AUTHOR]` | andoma's youtube — the only evidence of *intended* use | with a reason |
| `[COPIED]` | one author did it, others took it verbatim | freely — it is one decision, not N |

`[COPIED]` exists because counting is dishonest on its own: trakt's `src/auth.js` is a
near-verbatim descendant of youtube's `api.js`, three comments word-for-word, and
anilibria's `lib/pagination.js` is HDRezka's loop extracted by the same author.

### What `[n/9]` is not

**Nine plugins are not nine authors.** Original authorship, from the first commit of each
checkout:

| author | plugins | first commit |
|---|---|---|
| Andreas Smas (andoma, the core's author) | youtube | 2016-05-01 |
| Anton Ignatov | soap4.me | 2016-03-06 |
| Fábio Ferreira | trakt, dailymotion | 2016-06-15, 2016-08-25 |
| Louis Marotta | m7-jellyfin | 2025-11-29 |
| this repo's owner | HDRezka, anilibria, qobuz | 2026-05-03, 2026-07-17, 2026-08-02 |
| unknown — no git history | tmdb | — |

So `[9/9]` is nine plugins and **at most six** independent decisions, and any `[n/9]`
that leans on the 2026 trio is one author, not three. Two consequences that matter more
than the arithmetic:

- **`[9/9]` still means "never deviate"** — not because nine authors agreed, but because
  a claim that holds across every plugin regardless of authorship is usually a claim
  about what the API makes possible. Read a full count as evidence about the *API*, and
  the tag as the only evidence about the *authors*.
- **The 2026 trio is not independent of this canon.** HDRezka, anilibria and qobuz were
  written recently, in this workspace, with agent assistance. Where they agree with a
  rule here, that agreement may be an echo of the tooling rather than a discovery. Treat
  convergence that rests only on those three as `[COPIED]`-strength, and prefer evidence
  from the 2016 plugins and m7-jellyfin, which were written with no knowledge of any of
  this.

`[COPIED]` also covers descent: trakt's `src/auth.js` from youtube's `api.js`, and
anilibria's `lib/pagination.js` from HDRezka's loop.

When editing a `.view` file, load `movian:view`.

## The dialect

**Duktape runs ES5.1 and nothing later.** `[CORE]` No `let`/`const`, no arrow functions,
no template literals, no `class`, no `Promise`, no `Object.entries`. That is the
never-deviate part.

**So write ES5.1 by hand, and do not add a build step for a new plugin.** `[6/9]` Six of
nine write ES5 directly — proven by parsing every shipped file with acorn at
`ecmaVersion: 5`. This is the corpus majority and the recommended default, not a core
constraint: three plugins do build, and the guidance for an existing build tree is below.

- Take types from the generated `.d.ts` with `"noEmit": true`. Three plugins already do
  exactly that; it is not a build step. The working config:

  ```json
  {
    "compilerOptions": {
      "allowJs": true, "checkJs": true, "noEmit": true,
      "target": "ES5", "lib": ["ES5"], "moduleResolution": "node", "types": []
    },
    "include": ["<entry>.js", "lib/**/*.js", "types/**/*.d.ts"]
  }
  ```

  **Make `include` cover every file you ship.** A file outside it is not checked and
  reports nothing — which reads exactly like a clean pass.
  `require('movian/page')` resolves to the declared module in the entry file as well as
  in `require`d ones, so the entry is checked too.

### Check the artifact before you trust it

**Everything this skill says about type checking depends on the core your `.d.ts` came
from, and a checkout can be months behind without saying so.** Two things arrived in the
core during 2026-08 that the typing rules here require:

```sh
grep -c 'interface Page'   "$(mdev core)/generated/movian-api.d.ts"   # need >= 1
grep -c 'declare const Plugin' "$(mdev core)/generated/movian-api.d.ts"   # need >= 1
```

- **No `interface Page`** → `movian/page` exports only `Route` and `Searcher` as
  `new(…): any`, so the handler parameter is `any`, the JSDoc `import(…).Page` form
  fails with TS2694, and **no invented member is caught anywhere**.
- **No `declare const Plugin`** → the config above reports TS2304 on `Plugin`,
  `console` and `setTimeout` before you have written anything unusual.

Those two greps are a **minimum-version gate, not a freshness check** — they pass as soon
as the artifact contains the declarations, so a core whose sources moved after the last
generation still reads green and any unrelated addition or signature change stays
invisible. The complementary check regenerates and diffs:

```sh
python3 "$(mdev core)/support/devtools/metadata/gen.py" --check
```

**Neither one subsumes the other, and for the failure above it is the greps that answer.**
Measured on the very checkout that produced it: `--check` reported `METADATA OK`, `DTS
OK`, `coverage OK (missing 0, phantom 0)` and exited 0, while both greps returned `0`.
`--check` asks "is the artifact consistent with the source beside it", and a merely-old
checkout satisfies that completely — the artifact is not stale relative to its own
sources; the sources are old. `--check` catches an artifact someone forgot to regenerate;
the greps catch a core that predates the declarations. Run both.

The grep half is mechanised — and asked as a question about behaviour rather than about
text, so a declaration that is present but no longer load-bearing cannot satisfy it:

```sh
mdev types            # materialises the .d.ts AND compiles a deliberately-wrong probe
```

It prints `typefloor: OK` or `typefloor: FAILED`, naming the member that went unchecked;
`mdev doctor` runs the same thing. (Both come from the SDK's `install.sh`; re-run it if
your shim predates the check.) It does **not** replace `--check` — nothing there
regenerates or diffs. See `movian:api` for the same ground in its own context.

Keep the manual habit anyway, for any gate you build yourself: **mutation-test it. Write
`page.searchable = true` and confirm it reddens before believing a green one.**

Measured the hard way (movian#183): a from-scratch author on a checkout four merges behind
had to hand-transcribe `Page` and `Item` out of `res/ecmascript/modules/movian/page.js` to
get any checking at all, and the clean `tsc` run before that was **vacuous**.
- **A compiler that emits ES5 accepts ES6 in silence.** `tsc --target ES5` downlevels a
  template literal instead of rejecting it, so the check goes green and Duktape throws
  `SyntaxError: invalid token` at load. That is the mechanism that hid a real dialect
  error rather than catching it.
- **`mdev check js` is the offline syntax check that does not have that hole** (DevKit dev.10): it
  compiles with Duktape itself, so ES6 syntax fails (measured: an arrow function plus template literal
  gave `es6.js:1: SyntaxError: invalid token`, exit 1; `let` gave `unterminated statement`). It compiles
  but **never executes**: a missing API or bad `require` still passes. Run it at the plugin root; options go before files.
  Bare `mdev check js` covers every `.js` under the current directory except in `node_modules`, `test`, `tests` and dot-directories; pass those explicitly (measured, dev.28).
- **Verify by loading, never by compiling.** `mdev run --name dev -p .` — see `movian:run`.
- Where a build already exists, edit the **source**, never the artifact (HDRezka ships
  both). None of the three build-requiring trees in the corpus loads as checked out.
- A transpiler never supplies the *library*: m7-jellyfin still hand-writes
  `Object.entries` in `src/polyfill.js`.

## Identity comes from the manifest

```js
var manifest = JSON.parse(Plugin.manifest);   // the raw text of plugin.json
var PREFIX   = manifest.id;
var LOGO     = Plugin.path + manifest.icon;
```

`[5/9]` — the corpus's clearest consensus and wholly undocumented (HDRezka, trakt,
anilibria, m7-jellyfin, soap4.me). Five plugins, **four** authors: HDRezka and anilibria
are the same owner's, and the other three — Fábio Ferreira, Louis Marotta, Anton Ignatov
— are unconnected to each other and to this repo, which is what makes it the strongest
convergence here. `[CORE]` `ecmascript.c:900` pushes
the manifest **text** onto the global `Plugin` for every plugin, so every consumer must
`JSON.parse` it.

`[AUTHOR]` youtube hardcodes `"Youtube"` and `"youtube"` instead, duplicating its own
manifest. **Here the community is right and the author is not** — nothing stopped him,
and this is the clearest case where *intended* and *good* diverge.

## The entry file, and the scope trap

The entry registers what the plugin offers and returns. It does not loop or block.

`[CORE]` `ecmascript.c:839` compiles the entry with `duk_pcompile(ctx, 0)` — **program
code**, so a top-level `var` in the entry file becomes a global. Files reached by
`require()` go through Duktape's CommonJS wrapper and are function-scoped. That
asymmetry is why youtube's `browse.js` can read `PREFIX` without importing it.

**Do not rely on it.** Pass values explicitly. The corpus's module-using plugins all do,
and the alternative is an invisible dependency between two files.

**`require()` inside route handlers, not only at the top.** `[AUTHOR]` with the author's
stated reason at `youtube.js:8-9` — *"keep the main youtube.js file small for faster
loading on slower devices"* — and independently converged on by HDRezka (63 sites) and
trakt (7).

**`require('native/*')` is a smell.** `[AUTHOR]` The author flags his own lines:
`youtube.js:45` and `api.js:4` both carry `// XXX: Bad to require('native/')`. Use the
`movian/*` wrapper when one exists; when none does (`native/io.httpInspectorCreate`),
say so in a comment.

## The service — how the plugin appears at all

```js
service.create(manifest.title, PREFIX + ':start', 'video', true, LOGO);
```

`[9/9]` — five arguments in that order, identical `:start` URL convention, exactly one
service per plugin, `enabled` truthy. Only the *third* argument varies, and the section
on it below says how. The call itself differs in one plugin: tmdb reaches it as
`plugin.createService` (`tmdb.js:24`), the apiversion-1 spelling of the same function.
`[CORE]` `service.c:116-124` filters on `enabled`,
and that is the only gate — there is no separate "register on home" call.

**The home screen clones `$core.services.stable`, not `.enabled`.** `[CORE]`
`glwskins/flat/pages/home.view:111`. `stable` is a `prop_reorder` over the same
enabled-filtered set (`service.c:126-138`), so the rule is unchanged — but debugging the
home screen against `services/enabled` inspects the wrong node.

**Always pass a real `icon`, because `type` doubles as an icon key.** `[CORE]`
`home.view:129-140` falls back to `"skin://icons/" + translate($self.type, …)` when
`$self.icon` is unset, and its table covers only `tv`, `usb`, `cd`, `dvd`, `bluray`,
`network`, `setting`, `storage`, `plugin`, `movian` — **`video` and `music` are not in
it**, so the two types the whole corpus uses would render as a generic folder. All nine
pass an icon, which is why nobody has noticed.

`type` is `'video'` for eight of nine; qobuz uses `'music'`. Verified including the two
that do not write the literal: dailymotion's and soap4.me's manifests both declare
`"category": "video"`, so they resolve to `'video'` at runtime. dailymotion and soap4.me
read it from the manifest's `category` — `[2/9]`, and it inherits the hazard above:
`category: "other"` is in no icon table either.

## Routes

```js
new page.Route(PREFIX + ':release:([0-9]+)', function(page, id) { ... });
```

`[9/9]` — `new page.Route(pattern, handler)`, and the handler receives
**`(Page, ...captureGroups)`**. `[CORE]` `page.js:384-406` offers no options object, no
named parameters and no query-string parsing: positional regex captures are the only
channel from URL to handler. **Seven** capture groups reach the handler: the array is
`hts_regmatch_t matches[8]` (`es_route.c:171`, `:191`) but `matches[0]` is the full match,
and the forwarding loop is `for(int i = 1; i < 8; i++)` (`es_route.c:231`). An eighth
group is silently dropped, which shifts nothing — the handler simply never sees it.

`[CORE]` A pattern not starting with `^` is silently anchored at the front
(`es_route.c:109-115`) and **is not anchored at the end**. Registering a pattern string
twice throws `"Route %s already exist"`.

### The priority rule, and the tie it creates

`[CORE]` `es_route.c:145`:

```c
er->er_prio = strcspn(str, "()[]*?+$") ?: INT32_MAX;
```

**Read that line together with the one above it.** `es_route.c:108-114` prepends `^`
when the pattern lacks one, so the string scored at `:145` always begins with `^` — which
is **not** in `"()[]*?+$"`. `strcspn` therefore always returns at least 1, always truthy,
and **the `?: INT32_MAX` fallback is unreachable**. Do not reason from it.

What is left is simple: **priority is the length of the literal prefix** — the offset of
the first metacharacter, or the whole length when there is none. The list is sorted
descending and the first match wins (`es_route.c:95-98`, `:189-199`).

So **the longer literal prefix wins, and nothing else matters.** A literal route does not
automatically outrank a pattern route: `foo:x` scores 6 and loses to
`foo:catalog:(.*)`, which scores 12.

**This ties for the most common overlapping pair.** `foo:(.*)` and `foo:(.*):bar` both
stop at the same `(`, so they get equal priority and registration order decides. On C
Movian the route registered **last** is tried first: `er_cmp` returns 0 and
`LIST_INSERT_SORTED` puts the newcomer in front of its equals (`src/misc/queue.h:136-137`).
Movian Go does the **opposite**, first registered first (`internal/ecmascript/es_route.go:125`
inserts only on `< 0`; read at 29a650b, not run). `(.*)` is greedy and unanchored, so
when the shorter pattern is tried first it swallows the longer URL. The tie is present in
m7-jellyfin (`src/view.js:32-39`) and dailymotion (`dailymotion.ts:53/61`, `:77/81`).

**Rules you can follow without knowing `strcspn`:**

1. Constrain captures — `([0-9]+)`, `([^:]+)` — never bare `(.*)` in a pattern that has
   a longer sibling. `[1/9]` soap4.me is the only plugin that does this, and it is right.
2. End-anchor with `$` where the URL is complete — **for matching, never for
   precedence.** `$` is itself in the metacharacter set, so a trailing one is scanned
   past nothing and leaves the score unchanged; it can never raise priority. It stops
   `(.*)` from over-matching, which is the real problem.
3. Where a tie remains, register the most specific pattern **last** — that wins on C
   Movian only. No order works on both cores, so rule 1 is the real protection.

**Exception: the search route takes everything.** `[CORE]` The search bar concatenates
raw — `theme.view:227` is `navOpen(URLPREFIX + $view.searchQuery)`, no escaping — and
captures reach the handler **undecoded**: `es_route.c:236-240` pushes the raw byte range.
So a query arrives with its spaces, colons, parens and non-ASCII intact. Write
`:search:(.+)$` and decode nothing. `([^:]+)` there truncates silently, though **not on
spaces** — a space is not a colon, so `two words` captures whole. What it loses is every
`subject:x` link you emit yourself, which is the harder case to notice precisely because
ordinary queries keep working. Only dailymotion runs
`decodeURIComponent` on a capture, and it does so only on its own route — its Searcher
path passes the query through undecoded, so the two disagree.

### Keep pattern and handler together

Register from a table or a map, not from a scattered list of inline calls.

```js
var routes = { START: PREFIX + ':start', RELEASE: PREFIX + ':release:([0-9]+)' };
var handlers = {};

/** @param {import('movian/page').Page} page */
handlers[routes.START] = function(page) { ... };

/** @param {import('movian/page').Page} page @param {string} id */
handlers[routes.RELEASE] = function(page, id) { ... };

[routes.RELEASE, routes.START].forEach(function(pattern) {
  new page.Route(pattern, handlers[pattern]);
});
```

`[2/9]` — m7-jellyfin's `{path, view}` table and soap4.me's pattern/handler maps. It is
the only shape where the pattern string cannot drift from its handler, and it puts
registration order (which decides ties, above) in one inspectable place. Seven of nine
use scattered inline calls; trakt has forty in one file.

**The JSDoc line is not decoration — the table form costs you the type check without
it.** Measured: `new page.Route(pat, function(p) { p.contents = 'x'; })` reports
TS2339 because the declared callback signature contextually types `p` as `Page`; the
same body stored in a table and registered by reference reports nothing, because the
function expression is written where nothing types it. Route handlers are where almost
all plugin code lives, and invented members are the largest failure class, so a shape
that silently un-types them is only worth it annotated.

If a handler is a method, `.bind(this)` it — the Page-first contract gives the handler
no receiver.

### Claiming a URL space

`[AUTHOR]` youtube is the only plugin reachable from a URL that is not its own:
`plugin.json:14-22` declares `control.uriprefixes`, paired with routes for raw
`youtube.com` / `youtu.be` URLs. `[CORE]` `plugins.c:2211-2221` feeds that list to the
on-demand plugin-install trigger. The design it expresses: **a plugin is a handler for a
URL space, not an app behind an icon.** Every other plugin is reachable only through its
home-screen icon.

## Items and metadata

`[9/9]` `page.appendItem(url, type, metadataObject)`. `[CORE]` `page.js:263-297` assigns
`root.metadata = metadata` wholesale and deep-copies it into the prop tree. **There is no
schema and no validation** — an unread key is silently inert.

- **For content and navigation items the floor is `title` + `icon`.** Every plugin in the
  corpus sets exactly those two at minimum. Separators are the exception and take
  `{title}` alone — they have their own stock view and no icon slot to fill.
- The keys the flat skin actually reads, by frequency: `title`, `icon`, `duration`,
  `start`/`events`/`stop` (EPG), `episode`, `year`, `tagline`, `rating`, `glwview`,
  `description`, `backdrop(s)`, `artist`, `season`, `subtitle`, `synopsis`, `track`.
  Anything else needs your own `.view`.
- **`metadata.icon` renders; `metadata.logo` does not — it feeds bookmarks.** `[CORE]`
  `theme.view:167` and the item views read `icon`; `navigator.c:707` subscribes to
  `page/model/metadata/logo` and routes it to the bookmark icon, under
  `#if ENABLE_BOOKMARKS`. Four plugins write `logo`; they are setting a different thing,
  and probably not on purpose.
- **`subtype` on an item is a Material icon name.** `[AUTHOR]` `youtube.js:234`
  `'subscriptions'`, `browse.js:211` `'thumb_up'`. `[CORE]`
  `glwskins/flat/items/list/default.view:19-20` resolves it as
  `"ic_" + $self.subtype + "_48px"`; 82 icons exist in that directory. Nobody else found
  this.
- Separators are `page.appendItem('', 'separator', {title: ...})` — `[4/9]` (HDRezka,
  anilibria, m7-jellyfin, soap4.me), three authors, converged without documentation.
- **The layout hint is `page.model.contents`, not `page.contents`.** `[CORE]`
  `glwskins/flat/pages/directory.view:47,58` reads `$self.model.contents`; `Page` has no
  `contents` accessor, so the shorter spelling is inert. Four plugins write the real one;
  tmdb writes only the inert one; m7-jellyfin and soap4.me write **both, with different
  values** on the same page (`model.contents = 'grid'` beside `contents = 'list'`).
  Values the core itself sets: `grid`, `plugins`, `searchresults`.
- **Watched state binds for every `'video'` item, whether you want it or not.** `[CORE]`
  `page.js:275` sets `metabind_url = url` and `:292` calls `bindPlayInfo(root,
  metabind_url)` **unconditionally** for `type === 'video'`. The `videoparams:` branch at
  `:276-291` only *refines* the key from `canonicalUrl` or the first source. So an item
  whose URL is your own plugin route gets watched state and resume keyed on **that
  route** — which breaks the moment your payload format changes.

  **Binding a second time does not replace the first.** `[CORE]`
  `playinfo.c:252-289` allocates a fresh record, takes the same `playcount` /
  `lastplayed` / `restartpos` props via `prop_create_r`, and `LIST_INSERT_HEAD`s it — it
  never looks for an existing binding on that prop. Worse, its `mip_set` writes with
  `prop_set_int_ex(…, mip_playcount_sub, …)` (`:158`), which excludes only *its own*
  subscription: the first binding's callback still fires and writes the new value into
  the **old** URL's kvstore row (`:241-243`).

  Use one stable key for both the list row and the player's
  `videoparams.canonicalUrl`. When the navigation route differs from the key,
  append a `directory` item, set `item.root.type = 'video'`, then explicitly
  call `native/metadata.bindPlayInfo` once. The SDK provides a vendorable ES5
  helper for this pattern; see [canonical playback](references/canonical-playback.md)
  for installation, examples, source evidence and verification boundaries.
  Do not add a second binding to an already-created video row.

  **`Item.unbindVideoMetadata` is not the escape hatch it looks like.** It exists
  (`page.js:28-33`) and the natural reading is "unbind, then rebind on a stable URL".
  `[CORE]` It only destroys `this.mlv`, the handle *`bindVideoMetadata`* stores — and
  the automatic binding is a different mechanism: `page.js:292` calls
  `bindPlayInfo(root, metabind_url)` and **discards the return value**, so JS never
  holds it. On a freshly appended item `this.mlv` is `undefined` and the whole method
  body is skipped. Calling it changes nothing; the two bindings stay.

## What actually renders, and clearing the spinner

**Which item views apply depends on `page.model.contents`, and there are two sets.**
`[CORE]` `directory.view:58` maps `contents` to a page view, and each page view picks a
different item directory:

| `contents` | page view | item views |
|---|---|---|
| unset, most values — including `plugins`, which the core sets itself at `plugins.c:1049`, `:1150` and which has **no** dedicated page | `list.view:33` | `items/list/<type>.view` → `list/default.view` |
| `grid`, `images` | `grid.view:34` | `items/rect/<type>.view` → `rect/default.view` |
| `searchresults` | `searchresults.view:36` | `items/rect/…` |

`items/list/` has 23 views — `separator`, `info`, `video`, `audio`, `image`, `person`,
`event`, `tvchannel`, `tvepisode`, `action`, `station`, `plugin`, `location`, `network`,
`font`, `add`, `search`, `default`, plus the five settings widgets `bool`, `string`,
`integer`, `multiopt` and `settings` (see the warning below — naming one of those from a
content page gives the user an input, not a label). **`items/rect/` has 8** — `audio`,
`image`, `plugin`, `search`, `separator`, `station`, `video`, `default`. So on a grid page most types you
can name fall through to `rect/default.view`, including `info`.

The two defaults do not draw the same things either: `list/default.view` reads
`metadata.icon` and `metadata.title`; `rect/default.view` reads `metadata.backdrop`,
`metadata.icon` and `metadata.title`. Everything else in your metadata object is inert
until you name a type whose view reads it, or ship your own `.view`. Fold the author, the
year or the rating into the title string if you want them on a stock list. An item with
no `metadata.icon` draws a placeholder glyph, not nothing.

**Check the pair you are actually rendering.** A plugin whose landing page is a grid and
whose detail page is a list is using both sets at once — which is easy to write without
noticing.

**Set `page.loading = false` when your data arrives.** Nothing does it for you on an
async page, and the page spins forever otherwise. `page.error(msg)` clears it as a side
effect, which is why an error path can look like it works while the success path hangs.

`page.entries` is what the search-results header counts ("20 hits"). Set it to the
result total when you know it.

An unknown type falls back to `default.view` — which is why
`appendPassiveItem('label', …)` works for HDRezka and qobuz despite there being no
`label.view` in either set.

**`string`, `bool`, `integer` and `multiopt` are settings widgets, not text.**
`string.view` is a focusable text *input* bound to `$self.value`. Passing prose to it
gives the user an edit box.

**Detail pages: `appendPassiveItem` does not put your text where a view reads it.**
`[CORE]` `page.js:320-331` writes the second argument to `root.data`, while
`items/list/info.view:10` renders `$self.description` — a top-level item prop that no
`appendPassiveItem` argument reaches. Assign it through the returned item:

```js
var it = page.appendPassiveItem('info', '', {icon: cover});
it.root.description = synopsis;
```

`[7/9]` use `appendPassiveItem`, but almost entirely for `separator` and for
icon+title rows through the `default` fallback. The three plugins with rich detail pages
(HDRezka, tmdb, trakt — the only three shipping `.view` files) bypass all of this and set
`page.metadata.glwview` instead.

## Pagination

**New M7 raw catalog, or a cached grid that stops after Back?** Use the SDK's
[reusable catalog pager](references/catalog-pagination.md) before writing a loader.
`mdev pagination --demo DIR` gives a runnable example. The following manual contracts
still apply to directories, global search and plugins with their own paginator.

**`paginator` and `asyncPaginator` are not two spellings of one idea.** `[CORE]`
`page.js:202-235` — both are served by one `wantmorechilds` subscription, and:

- `asyncPaginator` short-circuits and returns (`:208-211`). **You own `haveMore`
  entirely.**
- `paginator` is synchronous; its **return value** is the more-items flag and the core
  sets `haveMore` for you (`:213-225`). Merely assigning `.paginator` implicitly calls
  `haveMore(true)` via the accessor at `:186-192`.
- If both are set, `asyncPaginator` wins and `paginator` is dead code.

**Use `asyncPaginator`.** `[6/9]` and the reason is structural: it composes with
callback HTTP, while `paginator` must return its answer, so it is viable only where
requests are synchronous. Its one correct user is qobuz; its other user, tmdb, got it
wrong — `tmdb.js:263-300` drains the entire result set in a `while(true)` on first call,
and a second copy of the same function has the assignment commented out.

**Install, then call:**

```js
page.type = 'directory';
page.asyncPaginator = loader;
loader();
```

`[4/9]` — four of the six `asyncPaginator` users assign then call, in that order; it is a
sub-count of the `[6/9]` above, not a competing one. Matched by the `async_page_load`
example. **Order decides whether the first load counts as pagination.** Assigning `asyncPaginator` and then calling `loader()`, as
above, means the first batch runs through the same path as every later one. youtube does
the reverse — loads once, *then* assigns (`browse.js:274-275`) — so its first page is not
pagination and a re-filter can reset the cursor without racing the paginator. Pick
deliberately; both appear in the corpus.

**What the example under-teaches:** a load mutex, a monotonic cancellation token, and a
watchdog that releases the mutex if the fetch hangs (HDRezka
`pages/catalog.js:26-27,68-69,115-126`; anilibria `lib/pagination.js:44-45,71-88`).
`[2/9]`, and both by the same author — so read this as one considered answer to a real
hazard, not as something the corpus converged on. The other four `asyncPaginator` users
ship without any of it.

`setTimeout` / `clearTimeout` / `setInterval` / `clearInterval` are globals `[CORE]`
`es_timer.c:239-241` — no `require`. Use a timer for the watchdog, not as proof
that GLW subscribed.

**Manual pagination without a grid demand signal:** test a warm cache with every
card visible. If `haveMore(true)` immediately triggers another request without
scrolling, defer it with `setTimeout` as a workaround `[2/9]` (HDRezka: 1200 ms
on first load, 50 ms on a cache hit; m7-jellyfin: 125 ms).

**For a grid you control**, signal readiness after `cloner` and gate further
loads on actual demand. See the [M7 example and evidence](references/catalog-pagination.md).

## Search — three mechanisms

1. **An item of type `'search'` on your own page**, plus your own `:search:(.+)$` route.
   `[CORE]` `glwskins/flat/items/list/search.view` renders an inline search box that
   navigates to `<url><query>` on Enter.
2. **`new page.Searcher(title, iconPath, callback)`** — a global hook contributing one
   titled section to the aggregated search page.
3. Your own route alone, reached some other way.

**Canon: (1) is primary; (2) is an optional extra contribution.** `[AUTHOR]` youtube
registers **no** Searcher and uses the `'search'` item — `youtube.js:224` plus the route
at `:117` — and `Searcher` had existed since 2014, so that is a choice, not an absence.

If you also register a Searcher:

- **Use `new`.** anilibria calls `page.Searcher(...)` without it; it works by accident
  (non-strict `this`) and loses the `destroy()` handle.
- **Pass a real icon path.** HDRezka passes the bare string `'search'`, which
  `page.js:425` assigns straight to `metadata.icon`.
- **A Searcher page is `flat`, so it has no `page.options`.** `[CORE]`
  `page.js:429` → `:196-200`. Any view function shared between a route and a Searcher
  must guard `if(page.options)`.
- **Wrap the body in try/catch.** It is a shared page; a throwing Searcher damages
  everyone's results. qobuz is the only plugin that guards this.
- One Searcher emits one section — dailymotion needs two registrations for users and
  videos.

## HTTP

The wrapper is thin; the semantics are in `es_io.c`. `[CORE]` `movian/http.js:93-104`:
passing a third argument makes the call **async with an error-first callback**
`function(err, res)`; omitting it makes the call **synchronous and throwing**.

### Building the request, and reading the reply

`[CORE]` The fields that *build* the request, all read in `es_io.c:303-410` (the cache
and failure fields are covered by the rules below):

| field | line | effect |
|---|---|---|
| `args` | `:394` | **query string**, escaped by the core. An object, or an array of objects merged left to right |
| `headers` | `:319` | request headers |
| `postdata` | `:341` | buffer, or object (form-encoded), or string |
| `method` | `:404` | verb; defaults to GET, or POST when `postdata` is set |
| `compression` | `:307` | sends `Accept-Encoding: gzip` — `[6/9]`, set it |
| `noFollow` | `:306` | do not follow redirects (how you read a `Set-Cookie` off a 302) |
| `verifySSL` | `:310` | verify certificates |
| `headRequest` | `:312` | HEAD |
| `noAuth` | `:308` | skip auth — **also skips your inspectors** |
| `debug` | `:305` | log the exchange |

`args` is what a REST API needs and it is easy to miss: build query strings with it, not
by string concatenation, or you will escape wrong.

The reply carries `res.statuscode`, `res.buffer`, `res.responseheaders`. **Get the body
with `res.toString()`** — `movian/http.js`'s `HttpResponse` also offers `bytes`,
`headers_lc`, `contenttype` and `convertFromEncoding(charset)` for sources that are not
UTF-8.

**1. A synchronous request blocks its caller, not the plugin.** `[CORE]` `es_io.c:425-430`
suspends the context around the request, and `es_context_suspend` unlocks `ec_mutex`
(`ecmascript.c:692-696`). Other route handlers, paginators and timers of the same plugin
run while it waits, so shared state (a session, a token, a cache) can change across any
sync request: read it again after the request returns before you write it back.

**2. Set `noFail: true`.** `[5/9]` `[CORE]` `es_io.c:309` → `FA_CONTENT_ON_ERROR`.
Without it an API's own error body is unreachable, and the message you show the user
becomes "HTTP 400".

  *On 401, the one status that has not always honoured `noFail`:* in this core it does —
  `fa_http.c:3206-3211` returns the body when `FA_CONTENT_ON_ERROR` is set. On older
  cores 401 went to `authenticate()` regardless, which is what qobuz's
  `lib/qobuz.js:85-90` records. Note also that `noAuth` skips your inspectors along with
  the auth.

> **`noFail: true` and inspector-driven 401 recovery are mutually exclusive. Pick one
> per request.** `[CORE]` The 401 branch is
> `if(hra->flags & FA_CONTENT_ON_ERROR && hf->hf_rsize >= 0 && code > 0) break;`
> (`fa_http.c:3206-3211`) — it returns the body **instead of** falling through to
> `authenticate()`, and `authenticate()` is what takes the external-inspector path via
> `hf_ext_auth`. So on any 401 that carries a body — which is every JSON API — `noFail`
> means your inspector's `ctrl.authFailed` branch **never runs**, and the caller gets a
> 401 body to parse rather than a refreshed token and a retry.
>
> This is live in the corpus, in the plugin that otherwise does auth best: trakt sets
> `opts.noFail = true` at `src/api.js:74` on the same API calls its `authFailed`
> inspector at `src/api.js:11-43` is registered to rescue. A 401 with a body short-circuits
> the inspector it was written for.
>
> **So:** omit `noFail` on requests you want the inspector to authenticate, and keep it
> for the ones where you need the API's error body. A 401 with **no** body still reaches
> `authenticate()` — `hf_rsize >= 0` is part of the condition — which is why this can look
> like it works until the API starts returning error JSON.

**3. Then check `statuscode` — and exempt `0` *and* `304`.** `[CORE]` A cache hit does
not arrive as 200, and it arrives two different ways:

- **`0` — fresh from the blob cache.** `fileaccess.c:1621` sets the protocol code to 0
  and the fresh-from-cache early return never assigns it, so the response arrives with
  `statuscode === 0` and `err === null`. Three plugins found this without documentation
  — `[3/9]`, but HDRezka and anilibria share an author, so **two** independent
  discoveries: this repo's owner and dailymotion's Fábio Ferreira, who has no connection
  to the others. Two unconnected authors both having to learn an undocumented sentinel is
  still the strongest convergence in the corpus, and it is convergence on working around
  a defect.
- **`304` — a cached entry the core revalidated.** `fileaccess.c:1701-1709` returns the
  **cached body** while `fa_http.c:3187` has already put 304 in the protocol code, which
  `es_io.c:243` passes straight through as `res.statuscode`. So you get a complete,
  correct body under a status every naive check rejects.

Accept the endpoint's whole success contract, not just 200 — a POST that answers 201 or
a ranged request that answers 206 is not a failure:

```js
if(err) return cb(err);
var ok = (res.statuscode >= 200 && res.statuscode < 300) ||
         res.statuscode === 0 || res.statuscode === 304;
if(!ok) return cb('HTTP ' + res.statuscode);
```

The 304 case is not theoretical. A plugin that exempts only `0` works on first run and
shows an error page on the second, once the entry is old enough for the core to
revalidate rather than serve outright — observed while building a plugin from this
canon, in both directions. **`[0/9]`** handle it: the literal `304` appears in no `.js`
or `.ts` file of any of the nine, excluding `node_modules/`, `dist/`, `build*/`,
`releases/` and `tests/`. That search would not have seen a check written as a range
(`>= 400`, `< 300`), which would handle the case without naming it.

**4. To cache, pass `cacheTime`. Do not rely on `caching` alone.** It is not inert —
youtube and dailymotion cache successfully with it, because neither sets a request
header. It is *conditional*, and the conditions are invisible: `[CORE]` `es_io.c:414-415`:
when `cacheTime` is 0, `caching: true` is silently vetoed by **any** request header whose
name is not `user-agent` — `Accept` is enough. And even if it survives, `fileaccess.c:1742`
stores nothing unless the origin permitted it. `cacheTime: N` (`es_io.c:313`) skips the
veto and forces a minimum lifetime even against `Cache-Control: no-store`
(`fileaccess.c:1741`).

The naming is backwards from the behaviour: `cacheTime` is the switch, `caching` is a
request the core may decline. Measured: **five of nine set a cache flag at all, and two
of those found the deterministic spelling.**
trakt sets `caching: true` four times, comments that it caches, and does not cache —
three unconditional headers veto it. tmdb tried it and commented it out, probably
because its `Accept` header made it do nothing.

```js
opts.caching = true;
opts.cacheTime = CACHE_CATALOG;   // SECONDS, not milliseconds. e.g. 120 = two minutes
```

**5. Never cache an authenticated or per-user endpoint.** `[CORE]`
`fileaccess.c:1658-1659` keys on the URL alone — not headers, not cookies, not
`Authorization`, not method. qobuz's total abstention is the model.

**6. A cached 200 is not a valid 200.** `[CORE]` `fileaccess.c:1742` stores anything
under 300, including anti-bot interstitials and login walls. If your source can serve
those, validate the *body* and re-issue bypassing the cache.

**Bypassing means deleting `cacheTime`, not setting `caching: false`.** `[CORE]`
`es_io.c:314` is `ehr_cache = es_prop_is_true("caching") || ehr_min_expire` — a non-zero
`cacheTime` turns caching back on by itself, so a retry that flips only `caching` is
served the same poisoned entry:

```js
var retry = {};
for(var k in opts) retry[k] = opts[k];
delete retry.cacheTime;               // deleting this is what disables the cache
retry.caching = false;
```

**7. The API cache caches bytes, not meaning.** It only caches GET with no body
(`es_io.c:163-166`), so POST results are structurally uncacheable, and a hit still costs
you the full parse. Add your own TTL map for parsed objects and for anything keyed by a
domain identity rather than a URL. A ~110-line factory with expire-on-read and size
eviction is enough.

**8. Return cache provenance to your callers.** `[COPIED]` — HDRezka and anilibria both
do it, but they share an author, so this is one decision, not two. UI pacing depends on it — see
the `haveMore` delay above.

**9. Back off on 429.** One plugin in nine implements a backoff (trakt, additive on the
device-code poll); one more names 429 in an error message without backing off (qobuz);
the remaining seven ignore it.

### Inspectors — auth, and headers the player needs

`io.httpInspectorCreate(pattern, callback, async)` is on `native/io`, not on
`movian/http`. `[5/9]` — five plugins register one (youtube, trakt, HDRezka, anilibria,
qobuz), for OAuth 401s, anti-bot cookies and Cloudflare impersonation. Read the count with
the authorship table above: that is **three** authors, and of the four who reached past
the documented module rather than being handed it, only Fábio Ferreira (trakt) is outside
the 2026 trio.

Use it for anything that must reach requests **you do not make** — the media URLs the
player opens directly never pass through your `http.request` calls.

**The two modes have different protocols. Do not mix them.** `[CORE]`

| mode | third arg | how you signal |
|---|---|---|
| sync | `false` / omitted | **`return 1`** means "I did nothing"; **`0` or falsy** means "I handled it" (`es_io.c:796-801`, and the function's own contract comment at `:810-812`, *"Return 1 if we didn't do any processing"*) |
| async | `true` | **`ctrl.proceed()` / `ctrl.fail()`** (`es_io.c:635-645`) |

**The dangerous value is a truthy return after you have modified the request.** If you
set a header and then `return 1` — or `return true`, or return any object — the core is
told nothing happened and your change may be discarded. Say `return 0` explicitly.

`proceed()` **does nothing in sync mode.** `[AUTHOR]` youtube is the only plugin that
uses both modes and states the verdict deliberately: `youtube.js:48-51` sets `User-Agent`
and then `return 0;`. trakt gets async right (`src/api.js:43` passes `true`, and every
branch ends in `ctrl.proceed()` or `ctrl.ignore()`).

The three sync users all end up signalling correctly, none of them on purpose. HDRezka
(`utils/httpInspector.js:142`, `:222`) and qobuz (`lib/inspector.js:71`, `:97`) call
`proceed()`, which is a no-op here, then fall off the end; anilibria
(`lib/transport.js:22-34`) just falls off the end. In every case the function returns
`undefined`, which `duk_get_boolean` reads as `0` — "I handled it" — and since all three
do set headers, that is the right answer. `[COPIED]` HDRezka and qobuz are the same
author's, so the `proceed()` habit is one decision made twice. **They are one `return`
statement away from breaking**, and nothing would tell them: the failure would appear as
headers intermittently not applied. anilibria (`lib/transport.js:22-34`) calls neither and is
accidentally correct. **No plugin in the corpus signals sync mode deliberately except
youtube's own `return 0` (`youtube.js:50`).**

**Credentials belong on the 401, not on a login button.** `[AUTHOR]` youtube puts the
entire device flow inside an async inspector gated on `ctrl.authFailed`, and resumes the
request that triggered it with `proceed()` rather than re-issuing. `authFailed` and async
mode landed in the same core commit — the feature exists for this shape.

trakt, whose `src/auth.js` is a near-verbatim descendant of youtube's `api.js`, kept the
mechanism as well as the popup: `src/api.js:11-43` is the same async-inspector shape,
refreshing the token and falling back to device login on `ctrl.authFailed`. `[COPIED]`
Its `settings.createAction("login", ...)` button (`trakt.js:57-59`) is a *second* entry
point for switching accounts, not the primary auth path — which is the right way to
offer one. Do the same: inspector first, button as an extra.

Do not set `noAuth` on a request you want an inspector to see.

## Settings

**Prefer `page.options` over a global settings page.** `[CORE]` `page.js:197-199` backs
`page.options` with `kvstoreSettings` keyed on **the page's URL**, so a choice persists
for that page and not globally. `[AUTHOR]` youtube is the only plugin of the nine with no
global settings page at all, using `page.options.createMultiOpt(...)` for sort order and
duration filter instead.

The strongly-supported claim is *"a plugin does not need a settings page to be
complete"*; three other plugins found `page.options` independently. A global settings
page is right for credentials and for anything that is not about one page.

## Checking a claim before you act on it

This corpus has produced wrong findings repeatedly, always the same two ways.

- **Take identifiers from the source that consumes them.** Grepping `cachetime` for
  `cacheTime` produced "no plugin uses the HTTP cache"; the truth is six of nine.
- **A claim of absence names its search surface and what it could not have seen.**
  `page.metadata.logo` was declared to have no consumer by a search over `glwskins/` and
  rendering code — it is read in `navigator.c` under `#if ENABLE_BOOKMARKS`.
- Plain `grep -r` under-reports on these repos — it returned nothing for a plugin that a
  `find`-driven traversal found two hits in. Use a real exclusion expression, or an
  author's intent gets counted twice out of a bundle:

  ```sh
  find <repo> \( -name node_modules -o -name .git -o -name .codegraph \
    -o -name dist -o -name 'build*' -o -name releases -o -name tests \) -prune \
    -o -type f \( -name '*.js' -o -name '*.ts' \) -print0 | xargs -0 grep -n -e '<pattern>'
  ```
- **Before "N plugins agree", check whether the N share a lineage.** `[COPIED]`

Use codegraph before grep — **eight of the nine plugins are indexed; `soap4.me` is not**,
and must be read directly.

## Where the type system stops seeing

Invented members are caught where you write them — `Item.onSelect`, `Page.searchable`,
`DB.row`, `popup.web` are all errors at the line. **But only where the object carries a
type.** Two escapes, both measured:

**1. A handler parameter that nothing types.** Covered above: annotate every route and
Searcher handler you do not write inline as the `new page.Route(...)` argument.

**2. An element of a returned array.**

```js
doc.root.getAttribute('href');                                // caught
doc.root.getElementsByTagName('a')[0].getAttribute('href');   // silent
```

A method returning an **array** of a known shape is emitted as `any`, so everything
reached through its elements is unchecked. Core issue #179.

Assigning the element to a plain local does **not** fix it — a local inferred from an
`any` expression is itself `any`. The annotation is what restores checking:

```js
var el = doc.root.getElementsByTagName('a')[0];
el.getAttribte('href');            // silent

/** @type {import('movian/html').Node} */
var el2 = doc.root.getElementsByTagName('a')[0];
el2.getAttribte('href');           // TS2339
```

Annotate, or check that call by running it.

## What this skill does not cover

| question | go to |
|---|---|
| what exists, what its signature is | `movian:api` and the generated `.d.ts` |
| where a file belongs, manifest fields | `movian:shape` |
| launching, opening a route, screenshots, logs | `movian:run` |
| whether a result proves anything | `movian:verify` |
| `.view` files, GLW layout and focus | `movian:view` |
| finding the core checkout | `movian:locate` |
