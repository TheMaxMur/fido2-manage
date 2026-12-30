#!/bin/bash
# Assemble a minimal, offline guest. No host USB devices or storage pass through.
set -euo pipefail
out=$1
cli=$2
emu=$3
kernel=$4
here=$(dirname "$(realpath "$0")")
root=$(mktemp -d)
version=$(basename "$kernel"/lib/modules/*)
mkdir -p "$out" "$root"/{dev,proc,sys,tmp,etc,bin,usr/bin,lib,usr/lib/python3/dist-packages}
cp /bin/busybox "$root/bin"
cp "$(command -v usbip)" "$root/bin"
cp "$cli" "$root/bin/fido2-manage"
cp "$emu" "$root/bin/rsk-emu"
cp -L /usr/bin/python3 "$root/usr/bin/"
cp -a /usr/lib/python3.11 "$root/usr/lib/"
cp -a /usr/lib/python3/dist-packages/{fido2,cryptography,_cffi_backend*.so,six.py} "$root/usr/lib/python3/dist-packages/"
find "$root/usr/lib" -name '*.so' -print0 | xargs -0 ldd > "$root/ldd"
ldd "$cli" "$emu" /usr/bin/python3 "$(command -v usbip)" >> "$root/ldd"
if grep 'not found' "$root/ldd"; then exit 1; fi
awk '$2 == "=>" && $3 ~ /^\// {print $3} $1 ~ /^\// && $2 ~ /^\(/ {print $1}' "$root/ldd" |
    sort -u | xargs cp -L --parents -t "$root"
depmod -b "$kernel" "$version"
for driver in vhci_hcd usbhid hid_generic; do
    modprobe --show-depends -d "$kernel" -S "$version" "$driver"
done | awk '$1=="insmod" && !seen[$2]++ {print $2}' |
    while read -r module; do
        cp "$module" "$root/lib/"
        echo "/lib/$(basename "$module")"
    done > "$root/modules"
cp "$here/test.py" "$root/test.py"
install -m 755 "$here/init" "$root/init"
cp "$kernel/boot/vmlinuz-$version" "$out/vmlinuz"
(cd "$root"; find . -print0 | cpio --null -o -H newc --quiet) > "$out/initramfs"
