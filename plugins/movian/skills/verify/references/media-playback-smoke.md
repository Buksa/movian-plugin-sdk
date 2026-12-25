# Movian Media Playback Smoke

Read this reference for Movian media playback, protocol, FFmpeg, HLS,
RTMP-family, screenshot, audio, or video smoke tests.

## Workflow

1. Define the smallest pass/fail criteria: scheme/input, expected backend,
   expected container, audio/video stream presence, playback start,
   screenshot state, and disallowed log patterns.
2. Confirm build flags before runtime when the feature is compile-time
   gated. For FFmpeg protocol work, inspect the generated FFmpeg `config.h`
   symbols and final linkage.
3. Probe the input outside Movian when possible. Direct FFmpeg probes are
   useful for distinguishing server/input failure from Movian playback
   failure.
4. Launch Movian with an isolated profile and cache (`mdev run --name N`, see
   `movian:run`), then read the actual HTTP port with `mdev session --name N`.
5. Open the media through the same path a user would use (`mdev open --name N URL`), then
   collect props, log anchors, and a screenshot (`mdev shot --name N`) for video.
6. Stop only the test-owned instance (`mdev stop --name N`) and confirm no test
   Movian or publisher process remains.

## Evidence Levels

- `routed`: the URL reaches the expected backend or protocol handler.
- `probed`: the demuxer reports the expected container and streams.
- `decoded`: Movian creates audio/video codecs and packets continue after
  playback start.
- `rendered`: video screenshot shows the expected frame, or audio-only props
  prove active playback.

Audio-only `rendered`: `global/media/current/currenttime` grows between two
reads a few seconds apart. Two other signals mislead:
- `playstatus = play` alone: the video player (a direct `/api/open` of a
  stream) reports `play` while `currenttime` stays at 0.
- The RMS of the PulseAudio monitor: in WSLg the monitor is shared with
  Windows, so the owner's own sound shows up as signal.

A station opened from its list item goes through the audio player
(`playTrackFromSource`). Opened directly, the same URL goes through the video
player. Test the path users take.

When a stream works on one core and fails on another, and the server binds
something to request headers (a session id tied to the User-Agent, a cookie),
log the headers before guessing which client fetches what. Serve the playlist
chain from a local HTTP server that prints each request's path and
User-Agent, and open it through the plugin. On 2026-12-13 this showed that
Movian Go fetches HLS variants with its own HTTP client, not FFmpeg's, which
the guess had missed.

Give each playback case its own media address (`video.mp4?c=case1`). The player
remembers the position per address, and its "Resume from" question then blocks
playback and subtitle loading in the next case, which looks like a failure of
the file under test. When the route redirects to a video, `mdev open` can run
into its deadline (20 s by default) and exit 1 although the video plays: pass a
shorter deadline (`mdev open --timeout 8s URL`) and judge by the log and props.

Do not report a protocol as fully proven when only routing or probing
passed. Leave proof gaps explicit in issue/PR notes.

## RTMP-Family Notes

- MediaMTX is a good local baseline for `rtmp` and `rtmps`; it does not
  cover the full legacy RTMP family.
- Red5 2.x can be a useful local positive `rtmpe` source when a live app is
  available.
- Red5 1.0.x and MonaServer2 were useful comparison candidates, but were not
  reliable positive `rtmpe` sources in local smoke.
- `rtmpte` needs a server that actually supports encrypted HTTP tunneling.
  Treat `Input/output error` from a local test server as a proof gap unless
  another server proves playback.
- For encrypted/tunneled FFmpeg protocols, prefer a direct
  `avformat_open_input()` path when testing Movian core behavior. A generic
  fileaccess wrapper can connect but still starve the demuxer of video
  packets.

## Artifact Pattern

Use predictable directories and keep enough data for handoff. When using
`mdev`, the session directory (`mdev session --name N`: `log`, `profile`; named
shots land beside the log) already covers most of this — add a sibling directory for probe/server-side artifacts:

```text
/tmp/movian-<feature>-smoke/
  command.txt or summary.txt
  probe.log
  publisher.log or server.log
  props.json
```

(`movian.log` is the `log` path from `mdev session --name N`, `screenshot.png`
the `--out` you gave `mdev shot`.)

For video, inspect the screenshot. For audio-only streams, collect media
props and log anchors proving active playback. If sound continues after a
test, first check for stacked Movian instances or reused profiles before
changing code.
