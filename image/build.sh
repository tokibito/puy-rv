#!/bin/sh
# Builds the kernel image of the public version with Buildroot, and gathers what a release needs:
#
#   build/release/linux.Image         the kernel with BusyBox in its initramfs
#   build/release/linux.Image.json    the versions and licenses the page shows
#   build/release/linux-sources.tar   the sources and the licenses (make legal-info)
#
# About an hour with 4 cores; it needs the packages Buildroot asks for (gcc, make, cpio, rsync, bc,
# unzip, file, wget, perl) and about 10 GB. BUILDROOT may name an unpacked Buildroot.
set -eu
cd "$(dirname "$0")/.."
ROOT=$PWD
VERSION=2026.11
SHA=55ca95e9c864403ebd87e346110a68d8c079644e9922cd886872674e4797d616
BUILDROOT=${BUILDROOT:-$ROOT/build/buildroot-$VERSION}
if [ ! -d "$BUILDROOT" ]; then
    mkdir -p build
    curl -fsSL --retry 3 -o build/buildroot.tar.xz "https://buildroot.org/downloads/buildroot-$VERSION.tar.xz"
    echo "$SHA  build/buildroot.tar.xz" | sha256sum -c -
    tar -xJf build/buildroot.tar.xz -C build
fi
make -C "$BUILDROOT" BR2_EXTERNAL="$ROOT/image" puyrv_defconfig
make -C "$BUILDROOT"
make -C "$BUILDROOT" legal-info
OUT=$ROOT/build/release
mkdir -p "$OUT" images
cp "$BUILDROOT/output/images/Image" "$OUT/linux.Image"
tar -cf "$OUT/linux-sources.tar" -C "$BUILDROOT/output" legal-info
kernel=$(sed -n 's/^BR2_LINUX_KERNEL_VERSION="\(.*\)"/\1/p' "$BUILDROOT/.config")
busybox=$(sed -n 's/^BUSYBOX_VERSION = //p' "$BUILDROOT/package/busybox/busybox.mk")
uclibc=$(sed -n 's/^UCLIBC_VERSION = //p' "$BUILDROOT/package/uclibc/uclibc.mk")
cat > "$OUT/linux.Image.json" <<J
[
 {"name": "Linux", "version": "$kernel", "license": "GPL-2.0-only", "url": "https://www.kernel.org/"},
 {"name": "BusyBox", "version": "$busybox", "license": "GPL-2.0-only", "url": "https://busybox.net/"},
 {"name": "uClibc-ng", "version": "$uclibc", "license": "LGPL-2.1-or-later", "url": "https://uclibc-ng.org/"}
]
J
cp "$OUT/linux.Image" "$OUT/linux.Image.json" images/
(cd "$OUT" && sha256sum linux.Image linux.Image.json linux-sources.tar | tee SHA256SUMS)
