#!/bin/bash
set -euo pipefail
image=$1
timeout 240 qemu-system-x86_64 -accel tcg -cpu max -smp 2 -m 1024 \
    -nodefaults -no-reboot -display none -serial stdio -nic none \
    -kernel "$image/vmlinuz" -initrd "$image/initramfs" \
    -append 'console=ttyS0 quiet panic=-1 rskey.inventory=1' |
    tr -d '\r' | tee "$image/console.log"
grep -Fxq RSKEY_INVENTORY_OK "$image/console.log"
