# Catalog pagination for Movian M7

For an M7 `raw` page with a GLW array. A stock directory or global search has no grid demand signal: use the manual contract in [Pagination](../SKILL.md#pagination) there. No Movian Go claim.

## Pick one starting point

Run the SDK shim, not `mdev kit`. `mdev pagination --help` should list both modes. If missing, update the SDK checkout and run `./install.sh --no-devkit` there to refresh the shim and templates without replacing the DevKit. The marketplace delivers this guide, not the executable. From a checkout, `./bin/mdev pagination` also works.

| Goal | Command | Files written under DIR |
| --- | --- | --- |
| New grid | `mdev pagination DIR` | `lib/pagination.js`, `views/catalog_demand.view`, `views/grid_video_switcher.view`, `views/catalog_grid.view` and four `views/grid_video_content_*.view` layouts |
| Existing design | `mdev pagination --custom-view DIR` | Only the JS and the GLW demand include; wire them below |
| Offline example | `mdev pagination --demo DIR` | New grid plus `plugin.json` and `main.js`. Requires a new or empty directory. |

Inspect the destination before copying. On a naming conflict, generate in a fresh directory and compare. These are local sources, not runtime links: ship them in the plugin ZIP. Updating the SDK does not change a plugin. The demo and default messages use Russian; adapt strings to the plugin's translations.

## Attach once per page

In the plugin entry point, keep the provider responsible for network access, caching, credentials, stable destination URLs and conversion to Movian metadata. Pass its page loader to this function. The complete offline provider is in `main.js` produced by `--demo`.

```js
var pagination = require('./lib/pagination');

function openCatalog(page, loadPage) {
    page.loading = true;
    page.type = 'raw';
    page.model.contents = 'grid';
    page.metadata.title = 'Catalog';
    page.metadata.glwview = Plugin.path + 'views/grid_video_switcher.view';
    pagination.attach(page, {loadPage: loadPage});
}
```

For a custom grid substitute its `.view` path. `attach` starts page 1, owns `page.asyncPaginator`, `page.haveMore`, `page.loading` and `page.entries`. Do not call the loader a second time. Create a new page on account or filter changes. `isZombie` detects destruction, not Back; M7 can keep a page alive for Forward. This module does not manage refresh-in-place or account isolation.

- `loadPage(number, done)` starts at **1**. Complete once, immediately from cache or later from an HTTP callback: `done(error)` or `done(null, {items: items, hasMore: boolean})`. Return data, never mutate the page in that callback. Use stable `{url, type, metadata}` records. Duplicate URLs are dropped within one listing. Set `hasMore` from the provider's next-page indication **before** filtering. An empty first page cannot trigger scrolling.
- For a cursor provider, map page numbers to cursors per opening. Keep the cursor for retries of the same number. Reject repeated cursors and untrusted next URLs at the provider. Never let a stale callback advance a shared cursor. Do not add a second prefetch loop.
- Optional `render(page, items)` appends the unique records and returns the number appended; it does **not** increment `page.entries`. By default the module calls `page.appendItem` for each record.
- The pager buffers at most one page. Scrolling joins a pending request. A 15-second watchdog retires the callback, not the HTTP transfer. A speculative failure permits a foreground attempt; a normal error stops pagination. A timeout allows retry of the same number. Three consecutive pages with no additions stop the listing.

## Built-in layouts

Use `mdev key --name pagerdemo ChangeView` to cycle through the native flat skin,
compact tiles, artwork with a separate title, and large tiles with a caption overlay.
The three custom layouts share `catalog_grid.view`. Change density in the layout
files, not by forcing a height on the artwork. Test with long titles, missing icons
and both landscape and portrait artwork. Leave horizontal wrapping off so edge
navigation reaches the menus.

## Custom grid

Keep the include **inside** the array. Put the hover delta in the existing clone, retain the plugin's own card body and fire `GridReady` once after the cloner, not inside each card. Paths below assume the grid lives in `views/`.

```text
widget(array, {
  #include "catalog_demand.view"
  cloner($self.model.nodes, container_z, {
    delta($parent.model.hoveredCard, select(isHovered(), cloneIndex() + 1, 0));
    focusable: 1;
    onEvent(activate, navOpen($self.url));
    widget(label, { caption: $self.metadata.title; });
  });
  fireEvent(deliverEvent($self.eventSink, "GridReady"));
});
```

Outside the clone, use `fmt("%d / %d", clamp($self.model.catalogPosition, 1, $self.entries), $self.entries)` when entries are nonzero. This is position / **loaded**, not total server results. Use `$self.model.loading` for the initial overlay, `$self.model.metadata.error` for an empty listing and `$self.model.metadata.notice` for a later failure that must leave earlier cards usable.

The demand include is tuned for batches of 25. With 15 or more cards remaining, wait. With 8–14, prefetch. With 0–7, allow M7 to request more. For smaller batches lower both thresholds below the batch size. `GridReady` re-arms actual demand after layout; it does not start another page by itself. Do not use an arbitrary delay to infer that the grid subscribed.

## Verify in M7

An agent adds `--display :N` to `mdev run`: `movian:run`, "Agents: use a private display".

```sh
mdev pagination --demo ./pagerdemo
mdev run --name pagerdemo -p ./pagerdemo
mdev open --name pagerdemo pagerdemo:start
mdev key --name pagerdemo Down Down Down Down Down
mdev props --name pagerdemo global/navigators/current/currentpage/model/nodes
mdev key --name pagerdemo Back
mdev open --name pagerdemo pagerdemo:start
# Scroll again to the last card, activate it, then stop the named session.
mdev stop --name pagerdemo
```

Expect 25 initial cards, 50 after scrolling, 25 on reopen and 63 at the end. Confirm the last card opens. Repeat on the target provider with a warm cache, keyboard and mouse. Check delayed responses and duplicate filtering separately with `node tests/pagination_selftest.js` in the SDK checkout.

Evidence: M7 `6a1b1f773`, `res/ecmascript/modules/movian/page.js:235-269` (async pagination and `haveMore`), `src/ui/glw/glw_view_eval.c:1262-1283,1748-1768` (cloner demand). The offline sequence above was observed with the AniLibria `cde2c1c1ef` pager and its 63-card example; `GridReady` is a plugin event, not a built-in M7 event.
