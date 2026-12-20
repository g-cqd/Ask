#!/usr/bin/env python3
"""Refreshes Sources/AskAI/Agy/AgyBundledSecret.swift from the latest published Antigravity CLI.

    python3 Scripts/update-agy-secret.py                 fetch latest agy cask, verify with Google, update if changed
    python3 Scripts/update-agy-secret.py --check         verify the bundled secret still matches latest agy (exit 1 if stale)
    python3 Scripts/update-agy-secret.py --binary PATH   extract from a local agy binary instead of downloading
    python3 Scripts/update-agy-secret.py --rekey         regenerate random layered keys even when the secret is unchanged

The plaintext desktop OAuth client secret is never printed, logged, or stored in the repository: only its length,
an 8-hex-character SHA-256 prefix, and the two-pass `ObfuscationRuntime` (`SI.v`) byte payload + keys are written.
Exit: 0 up-to-date or updated, 1 check failed or verification refused, 2 invalid arguments or fetch failure.
"""
import argparse
import gzip
import hashlib
import json
import pathlib
import re
import secrets
import shutil
import sys
import tarfile
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

sys.dont_write_bytecode = True

REPO_ROOT = pathlib.Path(__file__).resolve().parents[1]
DEFAULT_OUTPUT = REPO_ROOT / "Sources" / "AskAI" / "Agy" / "AgyBundledSecret.swift"

CASK_API_URL = "https://formulae.brew.sh/api/cask/antigravity-cli.json"
ALLOWED_DOWNLOAD_PREFIX = "https://storage.googleapis.com/antigravity-public/antigravity-cli/"

OAUTH_TOKEN_URL = "https://oauth2.googleapis.com/token"
OAUTH_CLIENT_ID = "1071006060591-tmhssin2h21lcre235vtolojh4g403ep.apps.googleusercontent.com"
OAUTH_REDIRECT_URI = "https://antigravity.google/oauth-callback"
GO_USER_AGENT = "Go-http-client/2.0"

SECRET_PREFIX = b"GOCSPX-"
EXACT_LENGTH = 35
BODY_MIN = 24
BODY_MAX = 40
LONGEST = len(SECRET_PREFIX) + BODY_MAX
ATTEMPT_LIMIT = 16

MASK64 = (1 << 64) - 1
SHUFFLE_MASK = 0xA5A5_A5A5_A5A5_A5A5
STREAM_MASK = 0x5A5A_5A5A_5A5A_5A5A

HEX_BYTE_RE = re.compile(r"0x([0-9A-Fa-f]{2})\b")
HEX_U64_RE = re.compile(r"0x([0-9A-Fa-f_]+)\b")
SOURCE_VERSION_RE = re.compile(r'sourceVersion\s*=\s*"([^"]+)"')
PAYLOAD_BLOCK_RE = re.compile(r"payload:\s*\[UInt8\]\s*=\s*\[([^\]]*)\]", re.S)
KEYS_BLOCK_RE = re.compile(r"keys:\s*\[UInt64\]\s*=\s*\[([^\]]*)\]", re.S)
PLAIN_VERSION_RE = re.compile(r"^\d+(?:\.\d+){1,3}$")


def splitmix64_next(state: int) -> tuple[int, int]:
    """Exact 64-bit SplitMix64 step matching `ObfuscationRuntime._SIGen.n()`."""
    state = (state + 0x9E37_79B9_7F4A_7C15) & MASK64
    z = state
    z = ((z ^ (z >> 30)) * 0xBF58_476D_1CE4_E5B9) & MASK64
    z = ((z ^ (z >> 27)) * 0x94D0_49BB_1331_11EB) & MASK64
    return state, (z ^ (z >> 31)) & MASK64


def permutation_for(length: int, key: int) -> list[int]:
    """Fisher-Yates permutation matching `ObfuscationRuntime.SI._decodedBytes`."""
    state = (key ^ SHUFFLE_MASK) & MASK64
    perm = list(range(length))
    for i in range(length - 1, 0, -1):
        state, value = splitmix64_next(state)
        j = value % (i + 1)
        perm[i], perm[j] = perm[j], perm[i]
    return perm


def encode_pass(data: bytes, key: int) -> bytes:
    """Single-pass forward transform matching `ObfuscationMacros.InternedObfuscation`."""
    n = len(data)
    if n == 0:
        return b""
    perm = permutation_for(n, key)
    stream_state = (key ^ STREAM_MASK) & MASK64
    out = bytearray(n)
    for i in range(n):
        stream_state, value = splitmix64_next(stream_state)
        out[i] = data[perm[i]] ^ (value & 0xFF)
    return bytes(out)


def decode_pass(data: bytes, key: int) -> bytes:
    """Single-pass inverse transform matching `ObfuscationRuntime.SI._decodedBytes`."""
    n = len(data)
    if n == 0:
        return b""
    perm = permutation_for(n, key)
    stream_state = (key ^ STREAM_MASK) & MASK64
    out = bytearray(n)
    for i, byte in enumerate(data):
        stream_state, value = splitmix64_next(stream_state)
        out[perm[i]] = byte ^ (value & 0xFF)
    return bytes(out)


def encode_layered(plaintext: bytes, keys: list[int]) -> bytes:
    """Applies `keys` in order; decoded by `SI.v(payload, keys)` in reverse order."""
    result = plaintext
    for key in keys:
        result = encode_pass(result, key)
    return result


def decode_layered(payload: bytes, keys: list[int]) -> bytes:
    """Reconstructs plaintext from `payload` and `keys`, matching `SI.v(_:_:)`."""
    if not payload:
        return b""
    result = payload
    for key in reversed(keys):
        result = decode_pass(result, key)
    return result


def is_secret_byte(byte: int) -> bool:
    return (
        0x30 <= byte <= 0x39
        or 0x41 <= byte <= 0x5A
        or 0x61 <= byte <= 0x7A
        or byte in (0x2D, 0x5F)
    )


def scan_candidates(image: bytes) -> list[str]:
    """Extracts `GOCSPX-` candidates matching `AgyClientSecret.candidates(in:)`, exact 35-byte length first."""
    exact: list[str] = []
    other: list[str] = []
    seen: set[str] = set()
    start = 0
    prefix_len = len(SECRET_PREFIX)
    total = len(image)
    while True:
        idx = image.find(SECRET_PREFIX, start)
        if idx < 0:
            break
        body_start = idx + prefix_len
        run = 0
        while run < BODY_MAX and body_start + run < total and is_secret_byte(image[body_start + run]):
            run += 1
        for width in range(BODY_MIN, min(run, BODY_MAX) + 1):
            candidate = image[idx : body_start + width].decode("ascii")
            if candidate in seen:
                continue
            seen.add(candidate)
            if len(candidate) == EXACT_LENGTH:
                exact.append(candidate)
            else:
                other.append(candidate)
        start = idx + 1
    return exact + other


def scan_file(path: pathlib.Path, chunk_size: int = 4 << 20) -> list[str]:
    """Streaming binary scan matching `AgyClientSecret.candidates(inFileAt:chunkSize:)`."""
    exact: list[str] = []
    other: list[str] = []
    seen: set[str] = set()
    carry = b""
    overlap = LONGEST - 1
    prefix_len = len(SECRET_PREFIX)
    with path.open("rb") as handle:
        while True:
            piece = handle.read(max(chunk_size, 1))
            final = not piece
            buf = carry + piece
            limit = len(buf) if final else max(0, len(buf) - overlap)
            pos = 0
            while pos < limit:
                idx = buf.find(SECRET_PREFIX, pos, limit + prefix_len - 1)
                if idx < 0 or idx >= limit:
                    break
                body_start = idx + prefix_len
                run = 0
                while run < BODY_MAX and body_start + run < len(buf) and is_secret_byte(buf[body_start + run]):
                    run += 1
                for width in range(BODY_MIN, min(run, BODY_MAX) + 1):
                    candidate = buf[idx : body_start + width].decode("ascii")
                    if candidate in seen:
                        continue
                    seen.add(candidate)
                    if len(candidate) == EXACT_LENGTH:
                        exact.append(candidate)
                    else:
                        other.append(candidate)
                pos = idx + 1
            carry = buf[limit:]
            if final:
                break
    return exact + other


def sha256_prefix(secret: str, length: int = 8) -> str:
    return hashlib.sha256(secret.encode("utf-8")).hexdigest()[:length]


def decode_http_body(body: bytes, encoding: str | None) -> bytes:
    if encoding and "gzip" in encoding.lower():
        return gzip.decompress(body)
    return body


MAX_TOKEN_BODY_BYTES = 64 * 1024
MAX_META_BODY_BYTES = 1024 * 1024
MAX_ARCHIVE_BYTES = 512 * 1024 * 1024


class _NoRedirectHandler(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        raise urllib.error.HTTPError(req.full_url, code, f"redirect refused ({code})", headers, fp)


_SAFE_OPENER = urllib.request.build_opener(_NoRedirectHandler())


def _read_bounded(stream, limit: int) -> bytes:
    data = stream.read(limit + 1)
    if len(data) > limit:
        raise RuntimeError(f"HTTP response exceeded {limit} bytes")
    return data


def _require_https(request_or_url) -> None:
    target = request_or_url.full_url if isinstance(request_or_url, urllib.request.Request) else str(request_or_url)
    parsed = urllib.parse.urlparse(target)
    if parsed.scheme != "https" or not parsed.netloc:
        raise RuntimeError(f"refusing non-HTTPS URL: {target!r}")


def probe_google(candidate: str, timeout: float = 15.0) -> tuple[int, str | None]:
    """Probes Google's OAuth token endpoint identically to `AgyClientSecret.verified`."""
    form = urllib.parse.urlencode(
        [
            ("client_id", OAUTH_CLIENT_ID),
            ("client_secret", candidate),
            ("grant_type", "authorization_code"),
            ("code", "not-a-real-code"),
            ("redirect_uri", OAUTH_REDIRECT_URI),
        ]
    ).encode("utf-8")
    req = urllib.request.Request(
        OAUTH_TOKEN_URL,
        data=form,
        method="POST",
        headers={
            "User-Agent": GO_USER_AGENT,
            "Content-Type": "application/x-www-form-urlencoded",
            "Accept-Encoding": "gzip",
        },
    )
    _require_https(req)
    try:
        with _SAFE_OPENER.open(req, timeout=timeout) as resp:
            status = resp.status
            raw = decode_http_body(_read_bounded(resp, MAX_TOKEN_BODY_BYTES), resp.headers.get("Content-Encoding"))
    except urllib.error.HTTPError as err:
        status = err.code
        raw = decode_http_body(_read_bounded(err, MAX_TOKEN_BODY_BYTES), err.headers.get("Content-Encoding"))
    try:
        parsed = json.loads(raw.decode("utf-8"))
        error = parsed.get("error") if isinstance(parsed, dict) and isinstance(parsed.get("error"), str) else None
    except (UnicodeDecodeError, json.JSONDecodeError):
        error = None
    return status, error


def verify_candidates(candidates: list[str], probe=probe_google) -> str | None:
    """Returns the first candidate accepted by Google (`400` + `invalid_grant`), else None."""
    for candidate in candidates[:ATTEMPT_LIMIT]:
        status, error = probe(candidate)
        if status == 400 and error == "invalid_grant":
            return candidate
        if error != "invalid_client":
            raise RuntimeError(f"inconclusive response from Google token endpoint: HTTP {status}")
    return None


def parse_cask_metadata(payload: dict) -> tuple[str, str, str]:
    """Extracts `(plain_version, download_url, sha256)` from Homebrew's `antigravity-cli.json`."""
    raw_version = str(payload.get("version", "")).split(",", 1)[0].strip()
    if not PLAIN_VERSION_RE.match(raw_version):
        raise RuntimeError(f"unexpected antigravity-cli cask version: {raw_version!r}")
    url = str(payload.get("url", "")).strip()
    if not url.startswith(ALLOWED_DOWNLOAD_PREFIX):
        raise RuntimeError(f"unexpected download URL outside official bucket: {url!r}")
    digest = str(payload.get("sha256", "")).strip().lower()
    if not re.fullmatch(r"[0-9a-f]{64}", digest):
        raise RuntimeError("missing or malformed SHA-256 in antigravity-cli cask metadata")
    return raw_version, url, digest


def _download_with_retry(
    request_or_url,
    destination: pathlib.Path | None = None,
    timeout: float = 60.0,
    attempts: int = 3,
    max_bytes: int | None = None,
):
    _require_https(request_or_url)
    limit = max_bytes if max_bytes is not None else (MAX_META_BODY_BYTES if destination is None else MAX_ARCHIVE_BYTES)
    last_error: Exception | None = None
    for attempt in range(attempts):
        try:
            with _SAFE_OPENER.open(request_or_url, timeout=timeout) as resp:
                if destination is None:
                    return _read_bounded(resp, limit)
                hasher = hashlib.sha256()
                total = 0
                with destination.open("wb") as out:
                    while True:
                        chunk = resp.read(1 << 20)
                        if not chunk:
                            break
                        total += len(chunk)
                        if total > limit:
                            raise RuntimeError(f"archive download exceeded {limit} bytes")
                        hasher.update(chunk)
                        out.write(chunk)
                return hasher.hexdigest()
        except (urllib.error.URLError, TimeoutError, OSError) as err:
            last_error = err
            if attempt + 1 < attempts:
                time.sleep(2 * (attempt + 1))
    raise RuntimeError(f"download failed after {attempts} attempts: {last_error}")


def fetch_latest_binary(destination_dir: pathlib.Path, timeout: float = 60.0) -> tuple[str, pathlib.Path]:
    """Downloads and SHA-256-verifies the latest `antigravity-cli` archive, returning `(version, binary_path)`."""
    meta_req = urllib.request.Request(CASK_API_URL, headers={"Accept": "application/json"})
    metadata = json.loads(_download_with_retry(meta_req, timeout=30.0).decode("utf-8"))
    version, url, expected_sha = parse_cask_metadata(metadata)
    archive = destination_dir / "antigravity-cli.tar.gz"
    actual_sha = _download_with_retry(url, destination=archive, timeout=timeout)
    if actual_sha != expected_sha:
        raise RuntimeError(f"antigravity-cli archive SHA-256 mismatch: expected {expected_sha[:12]}, got {actual_sha[:12]}")
    binary_out = destination_dir / "antigravity"
    with tarfile.open(archive, "r:gz") as tar:
        member = next(
            (
                m
                for m in tar.getmembers()
                if m.isfile() and pathlib.PurePosixPath(m.name).name in ("antigravity", "agy")
            ),
            None,
        )
        if member is None:
            raise RuntimeError("downloaded antigravity-cli archive contains no antigravity binary")
        src = tar.extractfile(member)
        if src is None:
            raise RuntimeError("could not extract antigravity binary from archive")
        with src, binary_out.open("wb") as dst:
            shutil.copyfileobj(src, dst, length=1 << 20)
    return version, binary_out


def format_u64_hex(value: int) -> str:
    raw = f"{value & MASK64:016X}"
    return "0x" + "_".join(raw[i : i + 4] for i in range(0, 16, 4))


def render_swift(version: str, payload: bytes, keys: list[int]) -> str:
    """Renders `Sources/AskAI/Agy/AgyBundledSecret.swift` matching `.swift-format` and `.swiftlint.yml`."""
    byte_tokens = [f"0x{b:02X}" for b in payload]
    lines: list[str] = []
    for idx in range(0, len(byte_tokens), 12):
        chunk = ", ".join(byte_tokens[idx : idx + 12])
        suffix = "," if idx + 12 < len(byte_tokens) else ""
        lines.append(f"        {chunk}{suffix}")
    payload_body = "\n".join(lines)
    keys_body = ", ".join(format_u64_hex(k) for k in keys)
    return (
        "internal import ObfuscationRuntime\n"
        "\n"
        "/// Obfuscated Antigravity Desktop OAuth client secret decoded at runtime via `ObfuscationRuntime` (`SI.v`).\n"
        "///\n"
        "/// Generated by `Scripts/update-agy-secret.py` from the published `antigravity-cli` binary and verified against\n"
        "/// Google's OAuth token endpoint. Never stored in plaintext.\n"
        "public enum AgyBundledSecret {\n"
        "    /// `antigravity-cli` version from which the bundled payload was extracted and verified.\n"
        f'    public static let sourceVersion = "{version}"\n'
        "\n"
        "    // @dl:accept -- generated obfuscated byte payload shares token shape only with other numeric array literals\n"
        "    private static let payload: [UInt8] = [\n"
        f"{payload_body}\n"
        "    ]\n"
        "\n"
        f"    private static let keys: [UInt64] = [{keys_body}]\n"
        "\n"
        "    /// Decodes the bundled Desktop OAuth client secret at runtime.\n"
        "    public static func decode() -> String { SI.v(payload, keys) }\n"
        "}\n"
    )


def parse_bundled_swift(text: str) -> tuple[str, bytes, list[int]]:
    """Parses `(sourceVersion, payload, keys)` from an existing `AgyBundledSecret.swift`."""
    ver_match = SOURCE_VERSION_RE.search(text)
    pay_match = PAYLOAD_BLOCK_RE.search(text)
    key_match = KEYS_BLOCK_RE.search(text)
    if not (ver_match and pay_match and key_match):
        raise ValueError("could not parse AgyBundledSecret.swift")
    payload = bytes(int(h, 16) for h in HEX_BYTE_RE.findall(pay_match.group(1)))
    keys = [int(h.replace("_", ""), 16) for h in HEX_U64_RE.findall(key_match.group(1))]
    if not payload or not keys:
        raise ValueError("empty payload or keys in AgyBundledSecret.swift")
    return ver_match.group(1), payload, keys


def existing_decoded_secret(output_path: pathlib.Path) -> tuple[str, str] | None:
    if not output_path.exists():
        return None
    version, payload, keys = parse_bundled_swift(output_path.read_text(encoding="utf-8"))
    decoded = decode_layered(payload, keys).decode("utf-8")
    return version, decoded


def resolve_secret(args: argparse.Namespace) -> tuple[str, str]:
    scratch = pathlib.Path(tempfile.mkdtemp(prefix="ask-agy-secret-"))
    scratch.chmod(0o700)
    try:
        if args.binary:
            binary_path = pathlib.Path(args.binary)
            version = args.version or "unknown"
        else:
            version, binary_path = fetch_latest_binary(scratch)
        candidates = scan_file(binary_path)
        if not candidates:
            raise RuntimeError("no GOCSPX- candidates found in binary")
        if args.expected_sha256:
            prefix = args.expected_sha256.lower()
            matched = [c for c in candidates if hashlib.sha256(c.encode("utf-8")).hexdigest().startswith(prefix)]
            if len(matched) != 1:
                raise RuntimeError(f"expected exactly 1 candidate matching sha256 prefix {prefix}, found {len(matched)}")
            secret = matched[0]
        else:
            secret = verify_candidates(candidates)
            if secret is None:
                raise RuntimeError("Google token endpoint rejected all extracted candidates")
        return version, secret
    finally:
        shutil.rmtree(scratch, ignore_errors=True)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--binary", help="path to a local agy binary (skips downloading the cask archive)")
    parser.add_argument("--version", help="source agy version label when using --binary")
    parser.add_argument("--output", type=pathlib.Path, default=DEFAULT_OUTPUT, help="target Swift file")
    parser.add_argument("--check", action="store_true", help="exit 1 if the bundled secret differs from latest agy")
    parser.add_argument("--rekey", action="store_true", help="generate fresh random keys even if secret is unchanged")
    parser.add_argument(
        "--expected-sha256",
        help="offline mode: pick the unique candidate whose SHA-256 starts with this hex prefix instead of probing Google",
    )
    args = parser.parse_args(argv)
    if args.version and not PLAIN_VERSION_RE.match(args.version):
        print(f"[FAIL] --version must be a plain dotted version, got {args.version!r}", file=sys.stderr)
        return 2
    try:
        version, secret = resolve_secret(args)
    except (OSError, RuntimeError, ValueError, urllib.error.URLError) as err:
        print(f"[FAIL] {err}", file=sys.stderr)
        return 2
    digest = sha256_prefix(secret)
    secret_bytes = secret.encode("utf-8")
    current = existing_decoded_secret(args.output)
    if args.check:
        if current is None:
            print(f"[FAIL] {args.output} is missing (latest agy {version}: len={len(secret_bytes)}, sha256={digest}...)")
            return 1
        if current[1] != secret:
            print(
                f"[FAIL] bundled secret (sha256={sha256_prefix(current[1])}...) differs from agy {version} "
                f"(len={len(secret_bytes)}, sha256={digest}...)"
            )
            return 1
        print(f"[OK] bundled secret matches agy {version} (len={len(secret_bytes)}, sha256={digest}...)")
        return 0
    if current is not None and current[1] == secret and not args.rekey:
        if args.binary and not args.version:
            print(f"[OK] bundled secret unchanged (version={current[0]}, len={len(secret_bytes)}, sha256={digest}...)")
            return 0
        if current[0] == version:
            print(f"[OK] bundled secret unchanged (version={version}, len={len(secret_bytes)}, sha256={digest}...)")
            return 0
        _, existing_payload, existing_keys = parse_bundled_swift(args.output.read_text(encoding="utf-8"))
        rendered = render_swift(version, existing_payload, existing_keys)
    else:
        keys = [secrets.randbits(64), secrets.randbits(64)]
        payload = encode_layered(secret_bytes, keys)
        if decode_layered(payload, keys) != secret_bytes:
            print("[FAIL] internal self-check failed: round-trip decode mismatch", file=sys.stderr)
            return 1
        target_version = version if version != "unknown" else (current[0] if current else "0.0.0")
        rendered = render_swift(target_version, payload, keys)
    if SECRET_PREFIX.decode("ascii") in rendered:
        print("[FAIL] refusing to write plaintext secret prefix", file=sys.stderr)
        return 1
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(rendered, encoding="utf-8")
    print(f"[OK] wrote {args.output.name} (version={version}, len={len(secret_bytes)}, sha256={digest}...)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
