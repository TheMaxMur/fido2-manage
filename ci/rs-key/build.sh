#!/bin/bash
# Run in the disposable Bookworm builder, with this checkout at /source.
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y --no-install-recommends \
    libpcsclite-dev libssl-dev pkg-config cmake build-essential libudev-dev libcbor-dev \
    zlib1g-dev check libgtk-3-dev libwebkit2gtk-4.1-dev libayatana-appindicator3-dev \
    librsvg2-dev kmod cpio busybox-static usbip python3-fido2

export CARGO_NET_GIT_FETCH_WITH_CLI=true CARGO_BUILD_JOBS=4
export CARGO_PROFILE_RELEASE_LTO=false CARGO_PROFILE_RELEASE_CODEGEN_UNITS=16
export CARGO_PROFILE_RELEASE_OPT_LEVEL=1

# Build the CLI from this checkout, using the same Token2 patch as the Linux release.
mkdir /tmp/fork
cd /tmp/fork
cp -R /source/{token2-piv-tool,token2-piv-gui,libfido2-token2.patch} .
cmake -S token2-piv-tool -B /tmp/t2build -DCMAKE_BUILD_TYPE=Release -DGENERATE_MAN_PAGES=OFF
cmake --build /tmp/t2build --target t2piv_shared -j4

git clone --branch 1.15.0 --depth 1 https://github.com/Yubico/libfido2 /tmp/libfido2
test "$(git -C /tmp/libfido2 rev-parse HEAD)" = f87c19c9487c0131531314d9ccb475ea5325794e
git -C /tmp/libfido2 apply --ignore-whitespace "$PWD/libfido2-token2.patch"
# A credential management response for ML-DSA-65 already exceeds the default 2048 bytes.
cmake -S /tmp/libfido2 -B /tmp/libfido2/build \
    "-DCMAKE_C_FLAGS=-DFIDO_MAXMSG=${FIDO_MAXMSG:-7609}" -DUSE_PCSC=ON \
    -DBUILD_TOOLS=OFF -DBUILD_EXAMPLES=OFF -DBUILD_STATIC_LIBS=ON -DBUILD_SHARED_LIBS=OFF
cmake --build /tmp/libfido2/build --target fido2 -j4
(
    cd token2-piv-gui/src-tauri
    mkdir -p libs
    touch libs/.keep
    T2PIV_LIB_DIR=/tmp/t2build/lib FIDO2_LIB_DIR=/tmp/libfido2/build/src \
        FIDO2_LINK_STATIC=1 FIDO2_LIB_NAME=fido2 cargo build --locked --release --bin fido2-manage
)

git clone --branch v0.1.0 --depth 1 https://github.com/RS-Key/rsk-emu /tmp/emu
test "$(git -C /tmp/emu rev-parse HEAD)" = 1e6e33ac9fa25c29b082cc551df6c0ada7136720
(
    cd /tmp/emu
    cargo build --locked --release --features advertise-pqc,composite-pqc,pqc-self-attestation
)

# Extract the kernel and matching modules without installing a kernel on the runner.
mkdir /tmp/kernel
cd /tmp/kernel
pkg=$(apt-cache depends linux-image-amd64 | awk '/Depends: linux-image-.*-amd64$/ {print $2}')
test -n "$pkg"
apt-get download "$pkg"
dpkg-deb -x linux-image-*.deb .
bash /source/ci/rs-key/guest.sh /out \
    /tmp/fork/token2-piv-gui/src-tauri/target/release/fido2-manage \
    /tmp/emu/target/release/rsk-emu /tmp/kernel
