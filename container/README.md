# Movian containers

Four images from one `Dockerfile` (Ubuntu 26.04, linux/amd64, rootless Podman):

- `movian-dev-env` checks plugins: Movian M7 built from a pinned commit, the released Movian Go, `movian-analyze`,
  this SDK with its pinned `mdev`, Xvfb and a silent PulseAudio sink. No compilers.
- `movian-build` is the same plus what builds the M7 core and Movian Go for Linux: compilers, `gdb`, `-dev` packages, Go,
  `gopls`, GLFW and FFmpeg. A fresh build runs in the same container.
- `movian-gate` is `movian-build` plus what Movian Go's full check needs: MinGW for Windows, the libcec and Avahi headers, `rsync`,
  the libraries CEF links to.
  See [gate](#gate-movian-gos-full-check).
- `movian-android` builds the Movian Go APK: Go, a JDK, the Android NDK and SDK. It does not contain the other images, and
  no `adb` or emulator. See [android](#android-building-the-movian-go-apk).

They are not published to a registry: build them yourself. `compose` is not supported or tested.

Run this in bash, in this directory. `PLUGIN` (your plugin), `OUT` (an existing directory for screenshots and
reports), `WT` (a core checkout) and `GO` (a Movian Go checkout) are absolute paths.

```sh
# DEV_UID/DEV_GID must be yours (not 0), or mounted directories are not writable; lower BUILD_JOBS if memory is short
ARGS="--build-arg BUILD_JOBS=4 --build-arg DEV_UID=$(id -u) --build-arg DEV_GID=$(id -g)"
podman build $ARGS --target movian-dev-env -t movian-dev-env .
podman build $ARGS --target movian-build -t movian-build .        # only to build the core or Movian Go
# used by every mode
RUN="--userns=keep-id --cap-drop=all --security-opt=no-new-privileges --shm-size=512m"
# run after every `podman run -d`: waits up to 30 s for Xvfb and PulseAudio
ready() { podman exec "$1" timeout 30 sh -c 'until [ -f "$XDG_RUNTIME_DIR/ready" ]; do sleep 0.2; done'; }
```

**If you used the earlier single image:** plugin commands are the same with a rebuilt `movian-dev-env`. Building the core and
`gdb` moved to `movian-build`: use that name in the `core` commands. `movian-dev-env` keeps only the core files that M7,
`mdev` and the SDK read: no Git data and no build tree, so `mdev doctor` no longer prints the core's commit (it is
`CORE_REF` in the `Dockerfile`). A build without `--target` makes `movian-build`.

The images install the SDK commit `SDK_REF` from GitHub, not this checkout: local changes are not in it. To test
another commit, add `--build-arg SDK_REF=<full pushed SHA>`.

The commands here pass in no ports, host sockets, devices or $HOME, only the directories you mount. The container
can read and change everything under `PLUGIN`, `WT`, `GO` and `OUT`, including files like `.env` or credentials in
`.git/config`; a common `.git` mounted `:ro` is still readable. `--network none` blocks the network, not access to
these files, and online mode can send them out.

### One command, or a container that stays

`podman run --rm ... <image> <command>` starts Xvfb and PulseAudio, runs the command when they are ready and exits with its exit
code. Only the command writes to stdout; the start-up lines go to stderr. Add `-i` if it reads stdin, `-it` for a shell. The image's
own check, for example:

```sh
podman run --rm $RUN --network none -v "$OUT:/artifacts" movian-dev-env lab-smoke.sh c
```

When the command ends, its `mdev` sessions are stopped and the container is gone. For several commands that share a session or a
build, start the container without a command (`podman run -d`), wait with `ready` and use `podman exec`, as the sections below do.
An image built before this was added ignores the command and never exits: rebuild it. `movian-android` has no Xvfb or PulseAudio
and always needs a command.

In a container that stays, start `mdev` sessions through `podman exec`, stop them with `mdev stop`. `podman stop -t 45` also stops
them (up to two sessions: the entrypoint allows 15 s each and 5 s for PulseAudio); plain `podman stop` kills after 10 s.

## lab: plugins without a network

```sh
podman run -d --name movian-lab $RUN --network none -v "$PLUGIN:/workspace" -v "$OUT:/artifacts" movian-dev-env
ready movian-lab
podman exec movian-lab lab-smoke.sh c      # M7
podman exec movian-lab lab-smoke.sh go     # Movian Go
```

`lab-smoke.sh` checks the image with its own generated demo, not your plugin. It checks the route, the title and that
a screenshot was written, not what the picture shows: look at `ui.png` in the directory it prints.

Check the plugin (ROUTE is one of its routes) on each engine; the last line fails if either engine shows an error page (it also fails when
ROUTE is already on screen):

```sh
podman exec movian-lab mdev run --name dev -p /workspace                                                   # M7
podman exec movian-lab mdev run --name go --runtime movian-go --binary /opt/movian/movian-go --core none -p /workspace
podman exec movian-lab mdev open --name dev ROUTE && podman exec movian-lab mdev open --name go ROUTE
```

A page that opens is not yet a correct page: look at it (`mdev shot`). Do not pipe `mdev open`: a pipe hides
its exit code. When done:

```sh
podman stop -t 45 movian-lab && podman rm movian-lab
```

### Preview one view

Draws one `.view` with data from a JSON fixture, without your routes or a network. `VIEW` and `F` are
paths inside the plugin, for example `views/list.view` and `fixtures/list.json`:

```sh
podman exec movian-lab mdev run --name preview -p /workspace
podman exec movian-lab mdev preview --name preview --fixture F --shot --out /artifacts/x.png VIEW
```

Edit the view or the fixture and repeat the second line with a new `--out` name (an existing file is not
overwritten). For Movian Go, add the `--runtime`, `--binary` and `--core` options shown above to `mdev run`.
The fixture format is in the [view skill](../plugins/movian/skills/view/SKILL.md#isolated-single-view-preview).

### A plugin in a Git worktree

It needs its common `.git` too: mount both at their host paths instead of `/workspace`, and pass
`-p "$PLUGIN"` to `mdev run`:

```sh
GIT=$(git -C "$PLUGIN" rev-parse --path-format=absolute --git-common-dir)
podman run -d --name movian-lab $RUN --network none -v "$PLUGIN:$PLUGIN" -v "$GIT:$GIT:ro" -v "$OUT:/artifacts" -w "$PLUGIN" movian-dev-env
```

## online: real sources

Same commands without `--network none` (name it `movian-online`, then `ready movian-online`). The container can reach the LAN and
the host: run only plugins you trust to talk to their own sites. Play one engine at a time.

## core: editing the C core

Source and `.git` stay on the host (the common `.git` is read-only inside); fetch all four submodules there first.

```sh
git -C "$WT" submodule update --init --depth=1 ext/libav ext/libsmb2 ext/gumbo-parser ext/vmir
GIT=$(git -C "$WT" rev-parse --path-format=absolute --git-common-dir)
podman run -d --name movian-core $RUN --network none -v "$WT:$WT" -v "$GIT:$GIT:ro" -v "$OUT:/artifacts" \
  -e MOVIAN_CORE="$WT" -w "$WT" movian-build
ready movian-core
CC='gcc -Wno-error=discarded-qualifiers'
podman exec movian-core ./support/configure-linux-debug.sh --disable-avahi
podman exec movian-core make BUILD=debug -j4 CC="$CC"                  # repeat after each edit
podman exec movian-core make BUILD=debug -j4 CC="$CC" movian-analyze
podman exec movian-core lab-smoke.sh c
podman stop -t 45 movian-core && podman rm movian-core
```

With `.git` read-only, `configure` prints `could not lock config file ... Read-only file system` for each
submodule. It still finishes; update submodules on the host.

The compiler is newer than the one in the core's CI (Ubuntu 24.04), and `CC` above turns one of its errors into a
warning: a clean build here does not replace CI.

Build output is `$WT/build.debug` and stays owned by you. Keep a worktree either for host builds or for
container builds; remove `build.debug` when switching (CMake caches tool paths from the other system).

`gdb` attaches to `mdev`-launched M7 and can launch any program without extra permissions. Attaching to
another process needs a separate debug container started with `--cap-add=SYS_PTRACE`.

## go: building Movian Go

The checkout stays on the host. Go's build and module caches are in two named volumes, so the next container reuses them.
Go does not notice a rebuilt C library, and it keeps an existing `movian-go-bundle` even after its cache was cleaned. After
`movian-build` was built with a new `MOVIAN_GO_REF`, run `rm -f "$GO/movian-go-bundle"` and `podman exec movian-go go clean -cache`
between `ready` and `make` below. Downloaded modules stay.

```sh
podman run -d --name movian-go $RUN -v "$GO:$GO" -v "$OUT:/artifacts" \
  -v movian-go-build:/home/movian/.cache/go-build -v movian-go-mod:/home/movian/go/pkg/mod \
  -e CGO_CFLAGS="-g -O2 -I/opt/movian/ffmpeg/include" -e CGO_LDFLAGS="-L/opt/movian/ffmpeg/lib -L/usr/local/lib" \
  -e MOVIAN_GO_BINARY="$GO/movian-go-bundle" -w "$GO" movian-build
ready movian-go
podman exec movian-go make linux-bundle FFMPEG_PREFIX=/opt/movian/ffmpeg    # repeat after each edit
podman exec movian-go lab-smoke.sh go
```

`linux-bundle` puts the skins and fonts into the program, so it runs from any directory. If the checkout is a Git worktree, mount its
common `.git` as in the core section. This container has a network because the first build downloads modules; with full
caches `--network none` works too.

FFmpeg and GLFW come from the image, built by Movian Go's own scripts at `MOVIAN_GO_REF`; nothing is copied into the checkout.
`CGO_CFLAGS` (`-g -O2` is Go's default) and `CGO_LDFLAGS` put them before the headers and libraries of the checkout.

If your branch changes `scripts/build_ffmpeg.sh`, `scripts/deps.env` or anything in `ffmpeg`, use the checkout's own FFmpeg.
The first command deletes the old program and the unpacked FFmpeg source, which the script would reuse with its old patches: edits
made in that directory are lost, the tarball stays. The second one also rewrites tracked `.pc` files.

```sh
rm -rf "$GO/movian-go-bundle" "$GO"/ffmpeg/ffmpeg-*/
podman exec movian-go ./scripts/build_ffmpeg.sh --force
podman exec movian-go go clean -cache
podman exec -e CGO_CFLAGS= -e CGO_LDFLAGS= movian-go make linux-bundle
podman exec movian-go lab-smoke.sh go
```

When done:

```sh
podman stop -t 45 movian-go && podman rm movian-go
```

Movian Go's CI builds its releases on `ubuntu-latest`. This image is newer (Ubuntu 26.04), so a program built here may not start on
older systems: use it for development, not as a release. For the Windows and CEF variants use
[movian-gate](#gate-movian-gos-full-check).

## gate: Movian Go's full check

`movian-gate` has the tools to compile every Linux and Windows build variant of Movian Go (`make check-all-tags`), with CEF.
It is a check, not a release build. There is no Android NDK: the Android variants print `SKIP`, use
[movian-android](#android-building-the-movian-go-apk) for them.

```sh
podman build $ARGS --target movian-gate -t movian-gate .
```

`GO` is a clone made for this run, not your working copy: the scripts change tracked files. It is always mounted at `/src`,
because Go's cache depends on the path. The volumes keep Go's builds, Go's modules and Movian Go's own cache of downloads and
native libraries. Versions of Movian Go without that cache keep both in the checkout: move `.deps` (650 MB) to the next clone
to save the downloads; FFmpeg's archive is already in the clone. `/gotmp` is in memory, which saves disk writes.

With 16 parallel jobs the whole container took about 8 GB of memory at peak. Leaving out `--tmpfs ...` and `-e GOTMPDIR=/gotmp` saves
only 0.6 GB of that. On a small machine run fewer jobs: put `taskset -c 0-3` before `bash` in the long command below. The scripts and Go
then see 4 processors and start 4 jobs. 0-3 is an example: the numbers must be among those that
`podman exec movian-gate taskset -pc 1` prints. (`FFMPEG_JOBS` limits only the FFmpeg scripts, and `podman run --cpuset-cpus` often does
not work without root.)

```sh
podman run -d --name movian-gate $RUN -v "$GO:/src" -w /src --tmpfs /gotmp:mode=1777 -e GOTMPDIR=/gotmp \
  -v movian-gate-build:/home/movian/.cache/go-build -v movian-go-mod:/home/movian/go/pkg/mod \
  -v movian-gate-native:/home/movian/.cache/movian-go movian-gate
ready movian-gate
```

Do not set `CGO_CFLAGS` or `CGO_LDFLAGS` here, unlike in [go](#go-building-movian-go). The checkout's scripts build its own FFmpeg,
and without the variables headers and libraries both come from there. The image's FFmpeg is for Linux only, and the
variables would also reach the Windows builds, which then fail to link.

```sh
podman exec movian-gate bash -euc '
  ./scripts/build_glfw_linux.sh
  for p in linux64 windows64 windows32; do ./scripts/fetch_cef.sh $p; done
  for a in amd64 386; do ./scripts/build_windows_deps.sh $a; done
  ./scripts/build_ffmpeg.sh
  for a in amd64 386; do ./scripts/build_ffmpeg_windows.sh $a; done
  PKG_CONFIG_PATH=$PWD/third_party/cef/linux64 ANDROID_NDK= make check-all-tags
  for t in "amd64 x86_64 windows64" "386 i686 windows32"; do set -- $t
    export PKG_CONFIG_PATH=$PWD/third_party/cef/$3; pkg-config --exists --print-errors cef
    GOOS=windows GOARCH=$1 CGO_ENABLED=1 CC=$2-w64-mingw32-gcc go build -tags "glfw webpopup cef" ./internal/...
  done'
```

The loop at the end repeats two builds because `make` can lose their errors, skip a missing compiler or drop CEF without failing.
If `fetch_cef.sh` was interrupted, start again from a new clone: the script accepts a half-unpacked CEF.

`go test` needs `./scripts/build_ffmpeg.sh` first. `golangci-lint` is not in the image: run the version you need with `go run`,
it stays in the volumes. After one run with a network, this works without one:

```sh
podman exec -e GOPROXY=file:///home/movian/go/pkg/mod/cache/download movian-gate \
  go run github.com/golangci/golangci-lint/v2/cmd/golangci-lint@v2.15.0 run ./internal/event
```

When done, remove the container and the checkout:

```sh
podman stop -t 45 movian-gate && podman rm movian-gate
```

The volumes stay for the next run. Remove Go's builds before it if the image, FFmpeg or another native library has changed since:
Go does not notice that, as described in [go](#go-building-movian-go).

```sh
podman volume rm movian-gate-build
```

`podman volume rm movian-gate-native` clears Movian Go's own cache. `movian-go-mod` holds only downloaded modules and is shared with
the [go](#go-building-movian-go) and [android](#android-building-the-movian-go-apk) sections: `podman volume rm movian-go-mod` clears
it for all three, and the next build downloads them again.

## android: building the Movian Go APK

The image downloads the Android NDK and SDK from Google. Read their
[licence](https://developer.android.com/studio/terms): the build argument below says that **you** accept it, and
without it the build stops. Keep the image on your machine, do not push it to a registry.

```sh
podman build $ARGS --build-arg ACCEPT_ANDROID_SDK_LICENSE=yes --target movian-android -t movian-android .
```

`KEY` is the absolute path of the debug keystore that signs the APK, usually `~/.android/debug.keystore`. Android
installs an update only if it has the same key as the installed app, so use the same file everywhere. It is mounted
read-only and is never in the image; without it no container below starts. `GO` must not contain spaces, `KEY` no comma.
Each command runs in a new container:

```sh
android() {
  podman run --rm $RUN -v "$GO:$GO" -w "$GO" \
    -v movian-android-cache:/home/movian/.cache -v movian-go-mod:/home/movian/go/pkg/mod \
    --mount "type=bind,src=$KEY,dst=/home/movian/.android/debug.keystore,ro" movian-android "$@"
}
# SHA-256 of the key's certificate, written the way apksigner writes it; empty if KEY is wrong or Podman failed
CERT=$(set -o pipefail; android keytool -list -keystore /home/movian/.android/debug.keystore -storepass android |
  sed -n 's/^Certificate fingerprint (SHA-256): //p' | tr -d : | tr A-F a-f) || CERT=; echo "$CERT"
```

Build FFmpeg and libxml2 with the checkout's own scripts. They stay in the checkout as ignored files. Run this block
before the first build, even if the checkout was already built elsewhere, and again when the image has another NDK or Go,
or when a change or branch switch touched `go.mod`, `scripts/` or `ffmpeg/patches`: neither the scripts nor Go notice
all of that. If unsure, run it; with the next APK it takes 2 to 3 minutes on 16 threads.

```sh
[ -f "$GO/scripts/build_ffmpeg_android.sh" ] && git -C "$GO" diff --exit-code --stat -- 'ffmpeg/android/*.pc' &&
  { [ ! -d "$GO/build" ] || chmod -R u+w "$GO/build"; } &&
  rm -rf "$GO"/build "$GO"/libcore_*.so "$GO"/ffmpeg/android/*/lib/*.a "$GO"/third_party/libxml2/android &&
  android go clean -cache && android ./scripts/build_libxml2_android.sh && android ./scripts/build_ffmpeg_android.sh &&
  git -C "$GO" restore 'ffmpeg/android/*.pc'
```

The FFmpeg script rewrites these tracked `.pc` files, and the last line restores them, or the APK's version would end in
`-dirty`. If the block only lists `.pc` files and stops, they have changes: stage or commit yours, or restore them if a
failed build left them. If it stops without a message, `GO` is not a Movian Go checkout.

Then, after each edit, build `movian-go.apk` (arm64-v8a and armeabi-v7a). The last command prints the SHA-256 of the
certificate that signed it, and fails if that is not your key's:

```sh
[ -n "$CERT" ] && android make apk && (set -o pipefail
  android apksigner verify --print-certs "$GO/movian-go.apk" | grep "certificate SHA-256 digest: $CERT")
```

To compile only the Android part of `make check-all-tags`. It fails if something was skipped or that part was not
found, and overwrites `movian-go` in the checkout:

```sh
android bash -o pipefail -c 'make -n check-all-tags | sed -n "/^for ATAGS/,/^done/p" | bash |
  awk "{print} /SKIP/ {bad=1} /cmd link/ {ok=1} END {exit bad || !ok}"'
```

If the checkout is a Git worktree, mount its common `.git` as in the core section.

## Updating the versions

All versions are in the `Dockerfile`: `SDK_REF`, `CORE_REF` and `MOVIAN_GO_REF` (full commit SHAs; the last one only
for FFmpeg and GLFW), the Movian Go and Go downloads with their sha256 (Go is in two places: `go-deps` and
`movian-android`), gopls by version (checked by Go's checksum database), TypeScript and the Android packages with
their sha256, and the base image by digest. apt packages are not pinned: a rebuild takes the current ones.

To refresh the base image, pull its tag and put a printed digest after `tag@` (either one works on amd64):

```sh
podman pull docker.io/library/ubuntu:26.04
podman image inspect --format '{{json .RepoDigests}}' docker.io/library/ubuntu:26.04
```

After any change, rebuild and repeat the smoke, plugin and preview checks above on both engines.
