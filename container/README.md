# Movian container

One image to test plugins and build the core (`Dockerfile`: Ubuntu 26.04, linux/amd64, rootless Podman): Movian M7
built from a pinned commit, the released Movian Go, this SDK with its pinned `mdev`, Xvfb and a silent PulseAudio
sink. It is not published to a registry: build it yourself. `compose` is not supported or tested.

Run this in bash, in this directory. `PLUGIN` (your plugin), `OUT` (an existing directory for screenshots and
reports) and `WT` (a core checkout) are absolute paths.

```sh
IMAGE=movian-dev-env
# DEV_UID/DEV_GID must be yours (not 0), or mounted directories are not writable; lower BUILD_JOBS if memory is short
podman build --build-arg BUILD_JOBS=4 --build-arg DEV_UID=$(id -u) --build-arg DEV_GID=$(id -g) -t $IMAGE .
# used by every mode
RUN="--userns=keep-id --cap-drop=all --security-opt=no-new-privileges --shm-size=512m"
# run after every `podman run -d`: waits up to 30 s for Xvfb and PulseAudio
ready() { podman exec "$1" timeout 30 sh -c 'until [ -f "$XDG_RUNTIME_DIR/ready" ]; do sleep 0.2; done'; }
```

The image installs the SDK commit `SDK_REF` from GitHub, not this checkout: local changes are not in it. To test
another commit, add `--build-arg SDK_REF=<full pushed SHA>`.

The commands here pass in no ports, host sockets, devices or $HOME, only the directories you mount. The container
can read and change everything under `PLUGIN`, `WT` and `OUT`, including files like `.env` or credentials in
`.git/config`; a common `.git` mounted `:ro` is still readable. `--network none` blocks the network, not access to
these files, and online mode can send them out.

Start `mdev` sessions through `podman exec`, stop them with `mdev stop`. `podman stop -t 45` also stops them (up to two sessions: the entrypoint allows
15 s each and 5 s for PulseAudio); plain `podman stop` kills after 10 s.

## lab: plugins without a network

```sh
podman run -d --name movian-lab $RUN --network none -v "$PLUGIN:/workspace" -v "$OUT:/artifacts" $IMAGE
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
podman run -d --name movian-lab $RUN --network none -v "$PLUGIN:$PLUGIN" -v "$GIT:$GIT:ro" -v "$OUT:/artifacts" -w "$PLUGIN" $IMAGE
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
  -e MOVIAN_CORE="$WT" -w "$WT" $IMAGE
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

Edit in a mounted checkout, as above: `make` in the image's own `/opt/movian/core` recompiles everything.

Build output is `$WT/build.debug` and stays owned by you. Keep a worktree either for host builds or for
container builds; remove `build.debug` when switching (CMake caches tool paths from the other system).

`gdb` attaches to `mdev`-launched M7 and can launch any program without extra permissions. Attaching to
another process needs a separate debug container started with `--cap-add=SYS_PTRACE`.

## Updating the versions

All versions are in the `Dockerfile`: `SDK_REF` and `CORE_REF` (full commit SHAs), the Movian Go URL with its sha256,
TypeScript, and the two base images by digest. apt packages are not pinned: a rebuild takes the current ones.

To refresh a base image, pull its tag and put a printed digest after `tag@` (either one works on amd64):

```sh
podman pull docker.io/library/ubuntu:26.04
podman image inspect --format '{{json .RepoDigests}}' docker.io/library/ubuntu:26.04
```

After any change, rebuild and repeat the smoke, plugin and preview checks above on both engines.
