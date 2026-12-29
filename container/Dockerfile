# syntax=docker/dockerfile:1
# what movian-build adds to compile the core (first block) and Movian Go (second block, from its CI workflow; GLFW comes
# from its own script, not from apt, and libxml2-dev is what its FFmpeg script needs)
ARG BUILD_PACKAGES="build-essential pkg-config cmake yasm gdb \
    libsqlite3-dev libfreetype-dev libfontconfig1-dev libx11-dev libxext-dev libgl1-mesa-dev \
    libpulse-dev libssl-dev libxss-dev libxxf86vm-dev libgmp-dev libgnutls28-dev zlib1g-dev \
    nasm libxml2-dev libegl-dev libwayland-dev libwayland-bin wayland-protocols libasound2-dev \
    libva-dev libvulkan-dev libdrm-dev libbz2-dev liblzma-dev libglib2.0-dev \
    libxkbcommon-dev libxrandr-dev libxinerama-dev libxcursor-dev libxi-dev"

# run-time packages, the user and the environment: the common part of all stages
FROM docker.io/library/ubuntu:26.04@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd AS base
ARG TARGETARCH
ENV DEBIAN_FRONTEND=noninteractive LANG=C.UTF-8
RUN test "$TARGETARCH" = amd64 && apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates git curl bash util-linux coreutils findutils grep sed gawk ripgrep jq zip unzip xz-utils \
    python3 python-is-python3 xvfb xauth x11-utils xdotool libgl1-mesa-dri iproute2 procps \
    libsqlite3-0 libfreetype6 libfontconfig1 libx11-6 libxext6 libxss1 libxxf86vm1 libpulse0 libgmp10 libgnutls30t64 zlib1g \
    libegl1 libgl1 libwayland-client0 libva2 libva-drm2 libdrm2 libasound2t64 libxml2-16 libbz2-1.0 liblzma5 \
    nodejs fonts-dejavu-core pulseaudio pulseaudio-utils libasound2-plugins tini \
    && rm -rf /var/lib/apt/lists/* \
    && printf 'pcm.!default pulse\nctl.!default pulse\n' > /etc/asound.conf

ARG DEV_UID=1000
ARG DEV_GID=1000
RUN test "$DEV_UID" -gt 0 && test "$DEV_GID" -gt 0 && \
    if id ubuntu >/dev/null 2>&1; then userdel -r ubuntu; fi && \
    (getent group "$DEV_GID" >/dev/null || groupadd -g "$DEV_GID" movian) && \
    useradd -m -u "$DEV_UID" -g "$DEV_GID" -s /bin/bash movian && \
    install -d -m 1777 /tmp/.X11-unix && \
    mkdir -p /opt/movian /workspace /artifacts && \
    chown movian:"$DEV_GID" /opt/movian /workspace /artifacts

ENV HOME=/home/movian \
    PATH=/home/movian/.local/bin:/usr/local/bin:/usr/bin:/bin \
    MOVIAN_SDK_ROOT=/opt/movian/sdk MOVIAN_SDK_CONFIG=/home/movian/.config/movian-sdk/config.json \
    MOVIAN_CORE=/opt/movian/core MOVIAN_GO_BINARY=/opt/movian/movian-go \
    DISPLAY=:91 XAUTHORITY=/home/movian/.Xauthority LIBGL_ALWAYS_SOFTWARE=1 GLFW_PLATFORM=x11 \
    XDG_RUNTIME_DIR=/tmp/run-dev PULSE_SERVER=unix:/tmp/run-dev/pulse/native
COPY --chmod=755 scripts/checkout-pinned.sh /usr/local/bin/

FROM base AS toolchain
ARG BUILD_PACKAGES
RUN apt-get update && apt-get install -y --no-install-recommends $BUILD_PACKAGES && rm -rf /var/lib/apt/lists/*

FROM toolchain AS core
ARG CORE_REF=179507b929a3fe68d88753e8dc989f90acf93652
ARG BUILD_JOBS=4
# --disable-avahi: Movian aborts without an Avahi daemon (Buksa/movian#305).
# -Wno-error=discarded-qualifiers: src/misc/str.c does not build with gcc 15 otherwise.
RUN checkout-pinned.sh https://github.com/Buksa/movian.git "$CORE_REF" "$MOVIAN_CORE" && \
    cd "$MOVIAN_CORE" && git submodule update --init --depth=1 ext/libav ext/libsmb2 && \
    ./support/configure-linux-debug.sh --disable-avahi && \
    make BUILD=debug -j"$BUILD_JOBS" CC="gcc -Wno-error=discarded-qualifiers" && \
    make BUILD=debug -j"$BUILD_JOBS" movian-analyze CC="gcc -Wno-error=discarded-qualifiers"
# M7 reads res, glwskins and lang; mdev and the SDK's skills read the rest. `mdev lsp doctor` compares the analyzer
# with its sources, found through the .d files.
RUN cd "$MOVIAN_CORE" && mkdir /out && cp -a --parents -t /out LICENSE licenses res glwskins lang generated docs plugin_examples \
      Makefile src ext/duktape support/configure.inc support/devtools \
      build.debug/movian build.debug/movian-analyze build.debug/config.h build.debug/config.mak && \
    find build.debug -name '*.d' -exec cp -a --parents -t /out {} +

FROM toolchain AS go-deps
ARG MOVIAN_GO_REF=fac8b24fb552a6fa25ffa090c0ac9548d40229bb
ARG BUILD_JOBS=4
RUN curl -fsSL -o /tmp/go.tgz https://go.dev/dl/go1.27.5.linux-amd64.tar.gz && \
    echo '174b28eaedab04ef98bf14ee72d24122d14f66fcde618c76028b61d9f88fff91  /tmp/go.tgz' | sha256sum -c && \
    tar -xzf /tmp/go.tgz -C /usr/local && \
    GOBIN=/out/bin /usr/local/go/bin/go install golang.org/x/tools/gopls@v0.25.0
# GLFW goes to /usr/local, as in Movian Go's CI. FFmpeg gets its own prefix, so a core build cannot pick it up.
RUN checkout-pinned.sh https://github.com/czz/movian-go.git "$MOVIAN_GO_REF" /src && cd /src && \
    ./scripts/build_glfw_linux.sh && \
    cp -a third_party/glfw/linux/include third_party/glfw/linux/lib /out/ && \
    sed -i 's|/src/third_party/glfw/linux|/usr/local|' /out/lib/pkgconfig/glfw3.pc && \
    FFMPEG_JOBS="$BUILD_JOBS" FFMPEG_PREFIX=/opt/movian/ffmpeg \
      FFMPEG_SRC_TAR=/src/ffmpeg/ffmpeg-9.0.1.tar.xz ./scripts/build_ffmpeg.sh && \
    rm -rf /opt/movian/ffmpeg/ffmpeg-* /opt/movian/ffmpeg/share

FROM base AS movian-dev-env
RUN curl -fsSL -o /tmp/ts.tgz https://registry.npmjs.org/typescript/-/typescript-5.7.3.tgz && \
    echo '80cfca1254bab8e81d639178e42d6406d856fba6e34cad60d1ab50ee6e5f7ebb  /tmp/ts.tgz' | sha256sum -c && \
    mkdir /usr/local/lib/typescript && tar -xzf /tmp/ts.tgz -C /usr/local/lib/typescript --strip-components=1 && \
    ln -s ../lib/typescript/bin/tsc /usr/local/bin/tsc && rm /tmp/ts.tgz
USER movian
WORKDIR /opt/movian
COPY --from=core /out core
RUN curl -fsSL -o "$MOVIAN_GO_BINARY" \
      https://github.com/czz/movian-go/releases/download/8.4.6/movian-go-linux-amd64 && \
    echo '8a35cec5928dc6e5cebb468d939034e170aeef36d2eb25d7e5b6023a04ace658  /opt/movian/movian-go' | sha256sum -c && \
    chmod 755 "$MOVIAN_GO_BINARY" && \
    ! ldd "$MOVIAN_GO_BINARY" core/build.debug/movian core/build.debug/movian-analyze | grep 'not found'
# last: the version that changes most often, so an update reuses the layers above
ARG SDK_REF=b36f5df7f4a1a4f9055562b202a39ea1a9cd5d74
RUN checkout-pinned.sh https://github.com/Buksa/movian-plugin-sdk.git "$SDK_REF" /opt/movian/sdk && \
    /opt/movian/sdk/install.sh --fix-path "$MOVIAN_CORE" && \
    mdev --version && node --version && tsc --version && mdev lsp doctor

COPY --chmod=755 scripts/lab-entrypoint.sh scripts/lab-smoke.sh /usr/local/bin/
WORKDIR /workspace
ENTRYPOINT ["/usr/bin/tini", "--", "/usr/local/bin/lab-entrypoint.sh"]

# Android builds of Movian Go. From `base`: it needs none of the Linux libraries, engines or tools of the other images.
FROM base AS movian-android
ARG ACCEPT_ANDROID_SDK_LICENSE=no
RUN test "$ACCEPT_ANDROID_SDK_LICENSE" = yes || { echo 'movian-android downloads the Android SDK and NDK. Read \
https://developer.android.com/studio/terms and, if you accept it, add --build-arg ACCEPT_ANDROID_SDK_LICENSE=yes' >&2; exit 1; }
# patch: without it Movian Go's FFmpeg script skips its patches and still succeeds
RUN apt-get update && apt-get install -y --no-install-recommends \
    gcc libc6-dev make patch pkg-config openjdk-17-jdk-headless && rm -rf /var/lib/apt/lists/*
# the same Go as in go-deps
RUN curl -fsSL -o /tmp/go.tgz https://go.dev/dl/go1.27.5.linux-amd64.tar.gz && \
    echo '174b28eaedab04ef98bf14ee72d24122d14f66fcde618c76028b61d9f88fff91  /tmp/go.tgz' | sha256sum -c && \
    tar -xzf /tmp/go.tgz -C /usr/local && rm /tmp/go.tgz
# NDK 23.1.7779620, platform android-28 r06, build-tools 35.0.0. Google's index,
# https://dl.google.com/android/repository/repository2-3.xml, has only sizes and SHA-1; the SHA-256 were computed from
# files that matched both. chmod: the platform zip is readable by root only.
RUN mkdir -p /opt/android/platforms /opt/android/build-tools /tmp/sdk && cd /tmp/sdk && \
    for f in android-ndk-r23b-linux.zip platform-28_r06.zip build-tools_r35_linux.zip; do \
      curl -fsSLO "https://dl.google.com/android/repository/$f" || exit 1; done && \
    printf '%s  %s\n' \
      c6e97f9c8cfe5b7be0a9e6c15af8e7a179475b7ded23e2d1c1fa0945d6fb4382 android-ndk-r23b-linux.zip \
      8452dbbf9668a428abb243c4f02a943b7aa83af3cca627629a15c4c09f28e7bd platform-28_r06.zip \
      bd3a4966912eb8b30ed0d00b0cda6b6543b949d5ffe00bea54c04c81e1561d88 build-tools_r35_linux.zip | sha256sum -c --strict && \
    unzip -q android-ndk-r23b-linux.zip -d /opt/android && \
    unzip -q platform-28_r06.zip -d p && mv p/* /opt/android/platforms/android-28 && \
    unzip -q build-tools_r35_linux.zip -d b && mv b/* /opt/android/build-tools/35.0.0 && \
    chmod -R a+rX /opt/android && cd / && rm -rf /tmp/sdk
# ANDROID_GO_TC: Movian Go's arm build patches the runtime of this Go; by default it makes a copy that is never updated.
# GOTOOLCHAIN=local: another Go, downloaded because go.mod asks for it, would silently miss that patch.
ENV ANDROID_HOME=/opt/android ANDROID_NDK=/opt/android/android-ndk-r23b ANDROID_GO_TC=/usr/local/go GOTOOLCHAIN=local \
    PATH=/usr/local/go/bin:/opt/android/build-tools/35.0.0:$PATH
# owned by root: build_apk.sh cannot create a signing key when none is mounted
RUN mkdir /home/movian/.android
USER movian
# a new named volume takes the owner of the directory it covers
RUN mkdir -p ~/.cache ~/go/pkg/mod && go version && javac -version && aapt2 version && \
    test -r "$ANDROID_HOME/platforms/android-28/android.jar" && \
    "$ANDROID_NDK"/toolchains/llvm/prebuilt/linux-x86_64/bin/clang --version
WORKDIR /workspace
ENTRYPOINT ["/usr/bin/tini", "--"]

FROM movian-dev-env AS movian-build
USER root
ARG BUILD_PACKAGES
RUN apt-get update && apt-get install -y --no-install-recommends $BUILD_PACKAGES && rm -rf /var/lib/apt/lists/*
COPY --from=go-deps /usr/local/go /usr/local/go
COPY --from=go-deps /out/ /usr/local/
COPY --from=go-deps /opt/movian/ffmpeg /opt/movian/ffmpeg
ENV PATH=/usr/local/go/bin:$PATH
USER movian
# a new named volume takes the owner of the directory it covers
RUN mkdir -p ~/.cache/go-build ~/go/pkg/mod && go version && gopls version && gdb --version && \
    pkg-config --cflags --libs glfw3 && ! pkg-config --cflags --libs glfw3 | grep /src

# movian-build plus what Movian Go's full check needs. Only the C compilers: nothing in it is C++ for Windows. win32 is the
# thread variant that the plain gcc-mingw-w64 package makes the default; it does not change the program's DLLs.
# The last package line is what the linker needs for CEF's libcef.so.
FROM movian-build AS movian-gate
USER root
RUN apt-get update && apt-get install -y --no-install-recommends \
    gcc-mingw-w64-x86-64-win32 gcc-mingw-w64-i686-win32 \
    libcec-dev libavahi-client-dev rsync \
    libnss3 libcups2t64 libatk1.0-0t64 libatk-bridge2.0-0t64 libatspi2.0-0t64 libxdamage1 && rm -rf /var/lib/apt/lists/*
USER movian

# last stage: what a build without --target makes
FROM movian-build
