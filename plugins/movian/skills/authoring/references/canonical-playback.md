# Canonical playback identity and native resume

**Delivery:** `install.sh` installs the vendorable ES5 module, and this skill
explains how to use it. Copy the source into your plugin once (do not overwrite
an existing file without reviewing it), then ship it with the plugin ZIP.
It is not a new Movian API or a library that Movian loads from the SDK at runtime.

```sh
mkdir -p lib
# From the root of your plugin, with a normal SDK installation:
test ! -e lib/playback.js && test ! -L lib/playback.js &&
  cp "${MOVIAN_SDK_LIBDIR:-$HOME/.local/lib/movian-sdk}/playback.js" lib/playback.js
```

Alternatively copy `lib/playback.js` directly from the SDK checkout. Redistribute
it under the SDK's MIT license; retain the license notice in your distribution.

## Separate the three URLs

- **Canonical key**: stable content identity, used by native history. Include
  provider, server/profile where relevant, content ID, episode and actual edition
  if those should have independent progress. Never include passwords, access
  tokens, session IDs, expiring URLs, or quality/bitrate. The helper cannot tell
  whether a supplied identity part contains a secret: the caller must choose
  safe stable IDs.
- **Navigation route**: opens the plugin code that resolves the current stream.
  May be different from canonical; never bake a token into a list route either.
- **Stream URL**: current playback transport. It may change on every request.

Example (synthetic catalog, no provider-specific implementation):

```js
var playback = require('./lib/playback');

function identity(serverId, userId, episodeId) {
    return playback.key('mycatalog', [serverId, userId, episodeId]);
}

function appendEpisode(page, serverId, userId, episode) {
    var id = identity(serverId, userId, episode.id);
    var route = 'mycatalog:play:' + encodeURIComponent(episode.id);
    return playback.appendVideo(page, route, id, {
        title: episode.title,
        icon: episode.icon,
        duration: episode.durationSeconds
    });
}

// Call from the route handler after resolving the stream for the same
// authenticated server/profile and episode. Re-read the authoritative IDs,
// not a token passed in the navigation route.
function playEpisode(page, serverId, userId, episode, streamUrl) {
    page.type = 'video';
    page.source = playback.videoUrl(identity(serverId, userId, episode.id), {
        title: episode.title,
        sources: [{url: streamUrl}]
    });
    page.loading = false;
}
```

If the navigation route itself is the canonical key, pass that same key twice
to `appendVideo`. It creates a video row and binds the key once. When route
and identity differ, it creates the video row with the navigation route but
binds the canonical identity. Do not call it on an existing item or call
another `bindPlayInfo` on its return value. The route handler still has to
reconstruct the exact same key. Avoid changing deployed key formats without a migration
plan: existing history does not automatically move.

API:
- `key(namespace, parts)` — use your plugin id as the lowercase namespace +
  colon-separated percent-encoded **nonempty strings**. Encoding prevents
  collisions between components containing colons, slashes, or percent signs.
  Convert numeric IDs to strings at the provider boundary only when their
  representation is exact.
- `appendVideo(page, route, identity, metadata)` — returns the normal Item;
  uses exactly one native history binding. Does not modify the metadata.
- `videoUrl(identity, params)` — builds a `videoparams:` URL with that identity
  and preserves other serializable fields; rejects a conflicting canonical
  key. It does not validate codec, transport, or source availability.

## Evidence and limits

- C Movian6 at [08cbfc5](https://github.com/Buksa/movian/blob/08cbfc5fd9c9b8c0b7ac013c4dbc014df8b93f50/res/ecmascript/modules/movian/page.js#L311-L345):
  `appendItem` automatically binds only when its type argument is video, using
  the route or the canonical key parsed from videoparams.
  [video_playback.c](https://github.com/Buksa/movian/blob/08cbfc5fd9c9b8c0b7ac013c4dbc014df8b93f50/src/video/video_playback.c#L275-L315)
  reads the player's canonical key.
- Movian Go at [fac8b24](https://github.com/czz/movian-go/blob/fac8b24fb552a6fa25ffa090c0ac9548d40229bb/res/ecmascript/modules/movian/page.js#L263-L297)
  has the same automatic binding; [es_metadata.go](https://github.com/czz/movian-go/blob/fac8b24fb552a6fa25ffa090c0ac9548d40229bb/internal/ecmascript/es_metadata.go#L74-L88)
  delegates the explicit binding to native play information.
  [video_playback.go](https://github.com/czz/movian-go/blob/fac8b24fb552a6fa25ffa090c0ac9548d40229bb/internal/backend/core/video_playback.go#L820-L838)
  reads the canonical key.
- Adding a binding on top of a normal video row is not replacement. See
  [C playinfo.c](https://github.com/Buksa/movian/blob/08cbfc5fd9c9b8c0b7ac013c4dbc014df8b93f50/src/metadata/playinfo.c#L252-L289).
  `unbindVideoMetadata` is for descriptive metadata, not play history.
- Related discussion: [Movian Docs #1](https://github.com/Buksa/movian-docs/issues/1)
  and the [canonical URL developer guide](https://buksa.github.io/movian-docs/guides/canonical_url_developer_guide/).

This is an AI-assisted extraction of a pattern observed during plugin
development, not a promise of identical player behavior on every platform.
A live local-MP4 check on C M7 `5.0.1107.g6a1b1` and Movian Go
`8.4.6.290.g0b504` (built from `0b50419`) showed that an `appendVideo`
normal row and a matching `videoparams:` row both wrote `playcount` and
`restartposition` under their canonical keys. After restarting both runtimes,
reopening each play route showed a resume popup with its saved position. A
plain `appendItem` control wrote row `playcount` under its route key, while
playback stored `restartposition` under its different canonical key. Missing
and different `canonicalUrl` values on `videoparams:` routes threw before a row
was added. HLS, PS3, Android, and activating the row itself in the UI remain
unverified.
The SDK selftest verifies core-like automatic binding, explicit binding,
key stability and installed module delivery with a fake host. Optionally set
`MOVIAN_TEST_C_PAGE` and/or `MOVIAN_TEST_GO_PAGE` to the respective core
`res/ecmascript/modules/movian/page.js` file and run
`node tests/playback_selftest.js` to exercise the real JavaScript wrapper with
fake native bindings. Neither source inspection nor these tests is a live
Movian, M7 or PS3 test.

This helper neither writes `restartpos` nor implements a server watch-history
service (such as Jellyfin scrobbling). Native resume still depends on the
runtime reporting and persisting playback position. Before release, use a
disposable session in each supported runtime: play and stop, reopen the row,
check resume/watched state, change quality or refresh auth, and verify a different
episode/edition does not inherit progress. Test MP4 and HLS separately;
do not assume their progress persistence cadence is the same.
