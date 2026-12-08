#!/usr/bin/env python3
"""Self-test of Scripts/update-agy-secret.py: codec parity, binary scan, verification rules, rendering, and no-leak guard."""
import hashlib
import importlib.util
import pathlib
import tempfile

spec = importlib.util.spec_from_file_location("upd", pathlib.Path(__file__).with_name("update-agy-secret.py"))
upd = importlib.util.module_from_spec(spec)
spec.loader.exec_module(upd)

# 1. Exact SplitMix64 + Fisher-Yates + XOR layered round-trip (matches ObfuscationRuntime.SI.v).
plain = b"GOCSPX-" + b"aB3_dE6-gH9_jK2-mN5_pQ8-rS1_"
assert len(plain) == 35
keys = [0x0123_4567_89AB_CDEF, 0xFEDC_BA98_7654_3210]
encoded = upd.encode_layered(plain, keys)
assert len(encoded) == len(plain)
assert encoded != plain
assert b"GOCSPX" not in encoded
assert upd.decode_layered(encoded, keys) == plain
assert upd.decode_layered(b"", keys) == b""

# Deterministic single-pass check against known key ensures Python math matches Swift 64-bit wrapping arithmetic.
single = upd.encode_pass(b"hello world", 0x42)
assert upd.decode_pass(single, 0x42) == b"hello world"

# 2. Candidate scanning: exact-length first, adjacent secrets never merged, chunk-boundary invariant.
real = "GOCSPX-" + "a" * 28
decoy = "GOCSPX-" + "Z" * 28
longer = "GOCSPX-" + "b" * 33
blob = b"\x00\xff" + (real + decoy).encode() + b"\x00" + longer.encode() + b"\x00"
found = upd.scan_candidates(blob)
assert found[:2] == [real, decoy], found[:4]
assert real + decoy not in found
assert longer in found and found.index(longer) >= 2

with tempfile.TemporaryDirectory() as directory:
    path = pathlib.Path(directory) / "fake-agy"
    path.write_bytes(b"X" * 37 + blob + b"Y" * 19)
    assert upd.scan_file(path, chunk_size=64) == found
    assert upd.scan_file(path, chunk_size=65) == found

# 3. Verification protocol: 400 invalid_grant accepts, 401 invalid_client skips, other status raises.
calls = []


def fake_probe(candidate):
    calls.append(candidate)
    if candidate == real:
        return 400, "invalid_grant"
    return 401, "invalid_client"


assert upd.verify_candidates([decoy, real], probe=fake_probe) == real
assert calls == [decoy, real]
assert upd.verify_candidates([decoy], probe=lambda _: (401, "invalid_client")) is None

try:
    upd.verify_candidates([decoy], probe=lambda _: (503, "backend_error"))
    raise AssertionError("expected inconclusive error")
except RuntimeError as err:
    assert "503" in str(err) and decoy not in str(err)

# 4. Cask metadata validation rejects untrusted URLs and bad digests.
ver, url, sha = upd.parse_cask_metadata(
    {
        "version": "1.5.26,5842117080252416",
        "url": "https://storage.googleapis.com/antigravity-public/antigravity-cli/1.5.26/cli_mac_arm64.tar.gz",
        "sha256": "a" * 64,
    }
)
assert (ver, sha) == ("1.5.26", "a" * 64) and url.startswith(upd.ALLOWED_DOWNLOAD_PREFIX)
for bad in [
    {"version": "1.5.26", "url": "https://evil.example/agy.tar.gz", "sha256": "a" * 64},
    {"version": "1.5.26", "url": url, "sha256": "not-a-sha"},
    {"version": "latest", "url": url, "sha256": "a" * 64},
]:
    try:
        upd.parse_cask_metadata(bad)
        raise AssertionError(f"should have rejected {bad}")
    except RuntimeError:
        pass

# 5. Swift rendering, parsing, and end-to-end offline CLI round-trip (no plaintext anywhere in rendered Swift).
rendered = upd.render_swift("1.5.26", encoded, keys)
assert "GOCSPX" not in rendered
assert "0x0123_4567_89AB_CDEF, 0xFEDC_BA98_7654_3210" in rendered
parsed_ver, parsed_payload, parsed_keys = upd.parse_bundled_swift(rendered)
assert parsed_ver == "1.5.26" and parsed_payload == encoded and parsed_keys == keys
assert upd.decode_layered(parsed_payload, parsed_keys) == plain

with tempfile.TemporaryDirectory() as directory:
    root = pathlib.Path(directory)
    binary = root / "agy"
    binary.write_bytes(b"\x00" + decoy.encode() + b"\x00" + real.encode() + b"\x00")
    out = root / "AgyBundledSecret.swift"
    real_prefix = hashlib.sha256(real.encode()).hexdigest()[:12]
    assert upd.main(["--binary", str(binary), "--version", "1.5.26", "--expected-sha256", real_prefix, "--output", str(out)]) == 0
    written = out.read_text(encoding="utf-8")
    assert "GOCSPX" not in written
    assert upd.existing_decoded_secret(out) == ("1.5.26", real)
    assert upd.main(["--binary", str(binary), "--version", "1.5.26", "--expected-sha256", real_prefix, "--output", str(out), "--check"]) == 0
    decoy_prefix = hashlib.sha256(decoy.encode()).hexdigest()[:12]
    assert upd.main(["--binary", str(binary), "--version", "1.5.26", "--expected-sha256", decoy_prefix, "--output", str(out), "--check"]) == 1

print("update-agy-secret self-test: ok")
