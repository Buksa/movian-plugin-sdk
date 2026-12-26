# syntax=docker/dockerfile:1
# only used to fetch the pinned TypeScript; node itself is the distribution package
FROM docker.io/library/node:22-bookworm-slim@sha256:c88745c2d38bc82ba20d2bdfdb18423b1d2b8968dbcfc6dbae140044ed14b31e AS tsc
RUN npm install -g typescript@5.7.3

FROM docker.io/library/ubuntu:26.04@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd
ARG TARGETARCH
ENV DEBIAN_FRONTEND=noninteractive LANG=C.UTF-8
SHELL ["/bin/bash", "-o", "pipefail", "-c"]

RUN test "$TARGETARCH" = amd64 && apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates git curl bash util-linux coreutils findutils grep sed gawk ripgrep jq zip unzip xz-utils \
    python3 python-is-python3 build-essential pkg-config cmake yasm \
    xvfb xauth x11-utils xdotool libgl1-mesa-dri gdb iproute2 procps \
    libsqlite3-dev libfreetype-dev libfontconfig1-dev libx11-dev libxext-dev libgl1-mesa-dev \
    libpulse-dev libssl-dev libxss-dev libxxf86vm-dev libgmp-dev libgnutls28-dev zlib1g-dev \
    libegl1 libgl1 libwayland-client0 libva2 libva-drm2 libdrm2 libasound2t64 libxml2-16 libbz2-1.0 liblzma5 \
    nodejs fonts-dejavu-core pulseaudio pulseaudio-utils libasound2-plugins tini \
    && rm -rf /var/lib/apt/lists/* \
    && printf 'pcm.!default pulse\nctl.!default pulse\n' > /etc/asound.conf
COPY --from=tsc /usr/local/lib/node_modules/typescript /usr/local/lib/node_modules/typescript
RUN ln -s ../lib/node_modules/typescript/bin/tsc /usr/local/bin/tsc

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
USER movian
WORKDIR /opt/movian
ARG CORE_REF=179507b929a3fe68d88753e8dc989f90acf93652
ARG BUILD_JOBS=4
# --disable-avahi: Movian aborts without an Avahi daemon (Buksa/movian#305).
# -Wno-error=discarded-qualifiers: src/misc/str.c does not build with gcc 15 otherwise.
RUN checkout-pinned.sh https://github.com/Buksa/movian.git "$CORE_REF" "$MOVIAN_CORE" && \
    cd "$MOVIAN_CORE" && git submodule update --init --depth=1 ext/libav ext/libsmb2 && \
    ./support/configure-linux-debug.sh --disable-avahi && \
    make BUILD=debug -j"$BUILD_JOBS" CC="gcc -Wno-error=discarded-qualifiers" && \
    make BUILD=debug -j"$BUILD_JOBS" movian-analyze CC="gcc -Wno-error=discarded-qualifiers" && \
    test -x build.debug/movian && test -x build.debug/movian-analyze && \
    find build.debug -name "*.[oa]" -delete
RUN curl -fsSL -o "$MOVIAN_GO_BINARY" \
      https://github.com/czz/movian-go/releases/download/8.4.6/movian-go-linux-amd64 && \
    echo '8a35cec5928dc6e5cebb468d939034e170aeef36d2eb25d7e5b6023a04ace658  /opt/movian/movian-go' | sha256sum -c && \
    chmod 755 "$MOVIAN_GO_BINARY" && ldd "$MOVIAN_GO_BINARY" | tee /tmp/movian-go-ldd.txt && \
    ! grep -q 'not found' /tmp/movian-go-ldd.txt

# last: the version that changes most often, so an update reuses the layers above
ARG SDK_REF=727607935f772da74f88854dc067d14686cc3d82
RUN checkout-pinned.sh https://github.com/Buksa/movian-plugin-sdk.git "$SDK_REF" /opt/movian/sdk && \
    /opt/movian/sdk/install.sh --fix-path "$MOVIAN_CORE" && \
    mdev --version && node --version && tsc --version && gdb --version

COPY --chmod=755 scripts/lab-entrypoint.sh scripts/lab-smoke.sh /usr/local/bin/
WORKDIR /workspace
ENTRYPOINT ["/usr/bin/tini", "--", "/usr/local/bin/lab-entrypoint.sh"]
