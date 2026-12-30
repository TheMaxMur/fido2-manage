"""Exercise the CLI in a booted Linux guest with only the emulated key."""
import base64
import hashlib
import json
import os
from pathlib import Path
import subprocess
import time

from fido2 import cbor
from fido2.hid import CtapHidDevice, CTAPHID

RP = "inventory.example"
ALGORITHMS = {
    -48: "ML-DSA-44", -49: "ML-DSA-65", -50: "ML-DSA-87",
    -54: "alg -54", -55: "alg -55", -56: "alg -56", -57: "alg -57", -58: "alg -58",
}


def cli(command, *args, answer=None):
    device = [] if command == "-list" else ["-device", "1"]
    result = subprocess.run(
        ["fido2-manage", "-json", command, *device, *args],
        input=answer, text=True, stdout=subprocess.PIPE, timeout=40,
    )
    if result.returncode:
        raise RuntimeError(f"{command}: {result.stdout}")
    return json.loads(result.stdout)


def wait_for_key():
    for _ in range(100):
        devices = cli("-list")
        if devices:
            break
        time.sleep(0.1)
    if len(devices) != 1:
        raise RuntimeError(f"Expected one virtual authenticator, got {devices!r}")
    key = devices[0]
    sysfs = Path("/sys/class/hidraw", Path(key["path"]).name).resolve(strict=True)
    if ("vhci_hcd.0" not in sysfs.parts or key["transport"] != "hid"
            or (key["vendor_id"], key["product_id"]) != (0x1209, 0xF1D2)):
        raise RuntimeError(f"Unexpected device: {key!r}")
    return key["path"]


def register(device, alg):
    # The manager inventories credentials. Use CTAP directly to create each one.
    username = f"case{alg}"
    request = {
        1: os.urandom(32), 2: {"id": RP},
        3: {"id": username.encode(), "name": username},
        4: [{"alg": alg, "type": "public-key"}], 7: {"rk": True},
    }
    raw = device.call(CTAPHID.CBOR, b"\x01" + cbor.encode(request))
    if raw[0] != 0:
        raise RuntimeError(f"makeCredential({alg}) returned {raw[0]:#x}")
    data = cbor.decode(raw[1:])[2]
    assert data[:32] == hashlib.sha256(RP.encode()).digest() and data[32] & 0x40
    end = 55 + int.from_bytes(data[53:55], "big")
    assert cbor.decode(data[end:])[3] == alg
    return data[55:end].hex(), (username, ALGORITHMS[alg])


def main():
    if "rskey.inventory=1" not in Path("/proc/cmdline").read_text().split() or not __debug__:
        raise RuntimeError("Run using the isolated QEMU test, with assertions enabled")
    path = wait_for_key()
    info = cli("-info")
    assert info["path"] == path and info["is_fido2"] and not info["has_pin"]
    assert info["supports_credman"] and info["supports_pin"]
    for alg in ALGORITHMS:
        assert f"public-key (COSE {alg})" in info["algorithms"], info["algorithms"]
    print("GetInfo:", info["algorithms"])
    device, = CtapHidDevice.list_devices()
    try:
        assert os.fsdecode(device.descriptor.path) == path
        expected = dict(register(device, alg) for alg in ALGORITHMS)
    finally:
        device.close()
    assert len(expected) == len(ALGORITHMS)
    pin = "48362917"
    assert cli("-setPIN", "-pin", "17592846")["ok"]
    assert cli("-changePIN", "-pin", "17592846", "-newpin", pin)["ok"]
    assert cli("-info")["has_pin"]

    def inventory():
        rps = cli("-residentKeys", "-domain", RP, "-pin", pin)
        assert len(rps) == 1 and rps[0]["id"] == RP and rps[0]["creds_readable"], rps
        rows = rps[0]["credentials"]
        assert len(rows) == len(expected)
        actual = {c["cred_id"]: (c["user_name"], c["key_type"]) for c in rows}
        assert actual == expected, list(actual.values())
        print("Inventory:", sorted(actual.values()))

    inventory()
    before = cli("-storage", "-pin", pin)
    assert before["existing"] == len(expected)
    assert cli("-residentKeys", "-domain", "other.example", "-pin", pin) == []
    target = next(cid for cid, (name, _) in expected.items() if name == "case-57")
    encoded = base64.b64encode(bytes.fromhex(target)).decode()
    print("Deleting case-57")
    assert cli("-delete", "-credential", encoded, "-pin", pin, answer="YES\n")["ok"]
    print()
    del expected[target]
    inventory()
    after = cli("-storage", "-pin", pin)
    assert after["existing"] == len(expected)
    assert after["remaining"] == before["remaining"] + 1, (before, after)
    print("Storage:", before, "->", after)


if __name__ == "__main__":
    main()
