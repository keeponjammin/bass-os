# Builds programs for Bass OS. Debian trixie on purpose: a program linked against
# a newer glibc than its 2.41 does not start on Bass OS.
FROM debian:trixie-slim
RUN dpkg --add-architecture arm64 && apt-get update -qq \
 && apt-get install -y -qq --no-install-recommends make pkgconf file \
    gcc-aarch64-linux-gnu g++-aarch64-linux-gnu libc6-dev-arm64-cross \
    libsdl2-dev:arm64 libsdl2-image-dev:arm64 libsdl2-ttf-dev:arm64 \
    libsdl2-mixer-dev:arm64 libsdl2-gfx-dev:arm64 \
    libdrm-dev:arm64 libgbm-dev:arm64 libgles-dev:arm64 libegl-dev:arm64 \
 && rm -rf /var/lib/apt/lists/*
ENV CC=aarch64-linux-gnu-gcc CXX=aarch64-linux-gnu-g++ \
    PKG_CONFIG_LIBDIR=/usr/lib/aarch64-linux-gnu/pkgconfig:/usr/share/pkgconfig
WORKDIR /src
