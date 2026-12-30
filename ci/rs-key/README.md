# Test fido2-manage with a virtual USB key

The [Linux workflow](../../.github/workflows/rs-key.yml) builds this checkout's CLI
and runs it against [rsk-emu 0.1.0](https://github.com/RS-Key/rsk-emu/tree/v0.1.0)
with the Native backend and RS-Key 0.5.2. The builder downloads dependencies.
The test boots an offline x86_64 Linux guest under QEMU with no shared folders,
disks, network cards or USB passthrough. USB/IP stays on the guest's loopback
interface. The test needs neither KVM nor a USB driver on the host.

## Run locally

Use a clean checkout on x86_64 Linux with Docker, GNU timeout and
`qemu-system-x86_64` installed. If you got this example as a zip, unpack it at
the root of the checkout. Run these commands there.

```sh
out=$(mktemp -d)
docker run --rm --platform linux/amd64 \
  --mount "type=bind,src=$PWD,dst=/source,readonly" \
  --mount "type=bind,src=$out,dst=/out" \
  rust:1.99-bookworm bash /source/ci/rs-key/build.sh
bash ci/rs-key/run.sh "$out"
```

Look for `RSKEY_INVENTORY_OK` in `$out/console.log`. Run the last command
again for a fresh key. Keep `init` and `test.py` inside the guest. The latter
sets a disposable PIN, changes it and deletes a credential.

## What this checks

1. Require exactly one HID device in the CLI list, check the Linux virtual USB
   controller, USB ID and GetInfo for all eight algorithms.
2. Use python-fido2 to send eight CTAP makeCredential requests for
   `inventory.example`. Check the algorithm in each returned COSE key and keep
   its credential ID. The three ML-DSA and five experimental composite
   credentials have different users.
3. Use the CLI to set and change a PIN, list the passkeys and compare the IDs,
   users and key types. This revision prints numeric labels for the composites.
   Check the RP filter and the number of used slots.
4. Delete the ML-DSA-87-ES384 credential by ID. Check all seven remaining
   entries and the extra free slot. This exercises credential management.
   Signature verification is a separate test.

## Why the libfido2 flag?

The build applies the project's Token2 patch to libfido2 1.15.0. In this test,
enumerating the ML-DSA-65 credential produced a 2,060-byte CTAPHID payload.
With the [2,048-byte default](https://github.com/Yubico/libfido2/blob/f87c19c9487c0131531314d9ccb475ea5325794e/src/fido/param.h#L98-L101),
the CLI could list the RP but returned `creds_readable: false`.

Only this test build sets `FIDO_MAXMSG=7609` to fit a full message on a
64-byte HID transport. To reproduce the failure, add `-e FIDO_MAXMSG=2048`
after `docker run` and rebuild in a fresh directory. The inventory check
should fail. The release builds are unchanged.
