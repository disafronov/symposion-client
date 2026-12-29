#!/usr/bin/env python3
"""Local static server used by the asset-caching prototype.

It mirrors the production nginx configuration (security headers, gzip_static,
Cache-Control: no-cache, strong ETag, Last-Modified, Vary) and adds a
content-addressed immutable route, a release manifest and request logging so
cold/warm launches can be measured reproducibly without Docker.
"""

from __future__ import annotations

import argparse
import gzip
import hashlib
import json
import mimetypes
import shutil
import subprocess
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

MIME_TYPES = {
    ".html": "text/html",
    ".js": "application/javascript",
    ".json": "application/json",
    ".wasm": "application/wasm",
    ".pck": "application/octet-stream",
    ".png": "image/png",
    ".css": "text/css",
    ".bin": "application/octet-stream",
    ".md": "text/markdown; charset=utf-8",
}

SECURITY_HEADERS = {
    "X-Content-Type-Options": "nosniff",
    "Referrer-Policy": "no-referrer",
    "X-Frame-Options": "SAMEORIGIN",
    "Content-Security-Policy": (
        "default-src 'self'; script-src 'self' 'wasm-unsafe-eval' 'unsafe-eval' "
        "'unsafe-inline' https://telegram.org; style-src 'self' 'unsafe-inline'; "
        "img-src 'self' data: blob:; connect-src 'self' https: http://localhost:* "
        "http://127.0.0.1:*; worker-src 'self' blob:; media-src 'self' blob:; "
        "base-uri 'none'; frame-ancestors 'self'; object-src 'none'"
    ),
}

PRECOMPRESSED_EXTENSIONS = {".wasm", ".pck", ".js"}

# Appended custom section: id=0, payload_len=6, name_len=4, "probe".
WASM_CUSTOM_SECTION = b"\x00\x06\x04probe"


class AssetServerState:
    """Shared state for the HTTP server and the measurement runner."""

    def __init__(
        self,
        root: Path,
        research_dir: Path,
        *,
        asset_cache_control: str = "no-cache",
        content_addressed_app: bool = False,
        variant_wasm: bool = False,
    ) -> None:
        self.root = root.resolve()
        self.research_dir = research_dir.resolve()
        self.asset_cache_control = asset_cache_control
        self.content_addressed_app = content_addressed_app
        self.variant_wasm = variant_wasm
        self._lock = threading.Lock()
        self.latency_s = 0.0
        self.download_bps = 0
        self._net_lock = threading.Lock()
        self._next_slot = 0.0
        self.logs: list[dict[str, object]] = []
        self._gzip_cache: dict[tuple[str, str], bytes] = {}
        self._release_cache: dict[bool, dict[str, object]] = {}
        self._hashed_files: dict[bool, dict[str, Path]] = {}
        self._hash_index: dict[tuple[str, str], bytes] = {}
        self._prepare_assets()
        # Warm hashes and compressed representations before timing runs.
        for variant in (False, True):
            for name in ("index.wasm", "index.pck", "index.js"):
                data = self._asset_bytes(name, variant=variant)
                if data is None:
                    continue
                digest = hashlib.sha256(data).hexdigest()
                self._hash_index[(digest, name)] = data
                if Path(name).suffix in PRECOMPRESSED_EXTENSIONS:
                    self.gzip_bytes(name, data)

    def _wasm_bytes(self, variant: bool) -> bytes:
        base = (self.root / "index.wasm").read_bytes()
        if variant:
            return base + WASM_CUSTOM_SECTION
        return base

    def _asset_bytes(self, name: str, variant: bool | None = None) -> bytes | None:
        if name == "index.wasm":
            use_variant = self.variant_wasm if variant is None else variant
            return self._wasm_bytes(use_variant)
        path = self.root / name
        if path.is_file():
            return path.read_bytes()
        return None

    def _prepare_assets(self) -> None:
        for variant in (False, True):
            files: dict[str, Path] = {}
            for path in self.root.iterdir():
                if path.is_file():
                    files[path.name] = path
            self._hashed_files[variant] = files

    def current_hashes(self) -> dict[str, str]:
        hashes: dict[str, str] = {}
        for name in ("index.wasm", "index.pck", "index.js"):
            data = self._asset_bytes(name)
            if data is None:
                continue
            hashes[name] = hashlib.sha256(data).hexdigest()
        return hashes

    def release_manifest(self, variant: bool | None = None) -> dict[str, object]:
        use_variant = self.variant_wasm if variant is None else variant
        with self._lock:
            cached = self._release_cache.get(use_variant)
            if cached is not None:
                return cached
        manifest: dict[str, object] = {}
        for name in ("index.wasm", "index.pck", "index.js"):
            data = self._asset_bytes(name, variant=use_variant)
            if data is None:
                continue
            digest = hashlib.sha256(data).hexdigest()
            manifest[f"/{name}"] = f"/assets/{digest}/{name}"
        with self._lock:
            self._release_cache[use_variant] = manifest
        return manifest

    def resolve_hashed(self, digest: str, name: str) -> bytes | None:
        with self._lock:
            cached = self._hash_index.get((digest, name))
        if cached is not None:
            return cached
        for variant in (False, True):
            data = self._asset_bytes(name, variant=variant)
            if data is None:
                continue
            if hashlib.sha256(data).hexdigest() == digest:
                with self._lock:
                    self._hash_index[(digest, name)] = data
                return data
        return None

    def gzip_bytes(self, key: str, data: bytes) -> bytes:
        cache_key = (key, hashlib.sha256(data).hexdigest())
        with self._lock:
            cached = self._gzip_cache.get(cache_key)
            if cached is not None:
                return cached
        compressed = None
        gzip_bin = shutil.which("gzip")
        if gzip_bin:
            try:
                completed = subprocess.run(
                    [gzip_bin, "-9", "-n", "-c"],
                    input=data,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.DEVNULL,
                    check=True,
                )
                compressed = completed.stdout
            except Exception:  # noqa: BLE001
                compressed = None
        if compressed is None:
            compressed = gzip.compress(data, compresslevel=9, mtime=0)
        with self._lock:
            self._gzip_cache[cache_key] = compressed
        return compressed

    def set_throttle(self, latency_ms: float, download_bps: int) -> None:
        """Configure aggregate server-side response throttling for runners."""
        self.latency_s = max(0.0, latency_ms / 1000.0)
        self.download_bps = max(0, download_bps)

    def wait_latency(self) -> None:
        if self.latency_s:
            time.sleep(self.latency_s)

    def write_body(self, handle, body: bytes) -> None:
        if not body:
            return
        bps = self.download_bps
        if bps <= 0:
            try:
                handle.write(body)
            except (BrokenPipeError, ConnectionResetError):
                pass
            return
        chunk_size = 65536
        offset = 0
        try:
            while offset < len(body):
                chunk = body[offset:offset + chunk_size]
                now = time.monotonic()
                with self._net_lock:
                    start = max(now, self._next_slot)
                    self._next_slot = start + len(chunk) / bps
                wait = start - now
                if wait > 0:
                    time.sleep(wait)
                handle.write(chunk)
                offset += len(chunk)
        except (BrokenPipeError, ConnectionResetError):
            pass

    def log(self, entry: dict[str, object]) -> None:
        with self._lock:
            self.logs.append(entry)

    def reset_logs(self) -> None:
        with self._lock:
            self.logs.clear()

    def snapshot_logs(self) -> list[dict[str, object]]:
        with self._lock:
            return list(self.logs)


class AssetRequestHandler(BaseHTTPRequestHandler):
    """Serves the app, research prototype and content-addressed variants."""

    protocol_version = "HTTP/1.1"
    server_version = "AssetProbeServer/1.0"

    @property
    def state(self) -> AssetServerState:
        return self.server.state  # type: ignore[attr-defined]

    def log_message(self, format: str, *args: object) -> None:  # noqa: A002
        return

    def _send(
        self,
        status: int,
        body: bytes,
        headers: dict[str, str] | None = None,
        *,
        head_only: bool = False,
    ) -> None:
        self.state.wait_latency()
        try:
            self.send_response(status)
            for key, value in SECURITY_HEADERS.items():
                self.send_header(key, value)
            for key, value in (headers or {}).items():
                self.send_header(key, value)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
        except (BrokenPipeError, ConnectionResetError):
            return
        if body and not head_only:
            self.state.write_body(self.wfile, body)

    def _etag(self, data: bytes) -> str:
        return '"' + hashlib.sha256(data).hexdigest()[:24] + '"'

    def _serve_asset(
        self,
        data: bytes,
        *,
        name: str,
        cache_control: str,
        content_type: str | None = None,
        request_headers: dict[str, str] | None = None,
        head_only: bool = False,
        allow_gzip: bool = True,
    ) -> tuple[int, bytes, dict[str, str], str]:
        headers = dict(request_headers or {})
        accept_encoding = self.headers.get("Accept-Encoding", "")
        use_gzip = allow_gzip and Path(name).suffix in PRECOMPRESSED_EXTENSIONS and "gzip" in accept_encoding
        payload = self.state.gzip_bytes(name, data) if use_gzip else data
        etag = self._etag(data)
        mime = content_type or MIME_TYPES.get(Path(name).suffix, "application/octet-stream")
        send_headers = {
            "Cache-Control": cache_control,
            "ETag": etag,
            "Vary": "Accept-Encoding",
            "Content-Type": mime,
        }
        if use_gzip:
            send_headers["Content-Encoding"] = "gzip"
        if_none_match = self.headers.get("If-None-Match")
        if if_none_match and etag in [tag.strip() for tag in if_none_match.split(",")]:
            body = b""
            status = 304
            send_headers.pop("Content-Encoding", None)
            self._send(status, body, send_headers, head_only=True)
            return status, body, headers, "304"
        last_modified = (self.state.root / name).stat().st_mtime if (self.state.root / name).is_file() else time.time()
        send_headers["Last-Modified"] = time.strftime("%a, %d %b %Y %H:%M:%S GMT", time.gmtime(last_modified))
        self._send(200, payload, send_headers, head_only=head_only)
        return 200, payload, headers, "200"

    def do_HEAD(self) -> None:  # noqa: N802
        self._handle(head_only=True)

    def do_GET(self) -> None:  # noqa: N802
        self._handle(head_only=False)

    def do_POST(self) -> None:  # noqa: N802
        parsed = urlsplit(self.path)
        if parsed.path == "/__reset":
            self.state.reset_logs()
            self._send(200, b"ok\n", {"Content-Type": "text/plain"})
            return
        self._send(404, b"not found\n", {"Content-Type": "text/plain"})

    def _handle(self, *, head_only: bool) -> None:
        parsed = urlsplit(self.path)
        path = parsed.path
        query = parse_qs(parsed.query)
        entry: dict[str, object] = {
            "time": round(time.time(), 3),
            "method": "HEAD" if head_only else "GET",
            "path": path,
            "query": parsed.query,
            "if_none_match": self.headers.get("If-None-Match", ""),
            "accept_encoding": self.headers.get("Accept-Encoding", ""),
            "status": 0,
            "bytes_sent": 0,
            "content_encoding": "",
            "cache_control": "",
        }

        if path == "/__log":
            payload = json.dumps(self.state.snapshot_logs()).encode()
            self._send(200, payload, {"Content-Type": "application/json", "Cache-Control": "no-store"})
            return
        if path == "/healthz":
            self._send(200, b"ok\n", {"Content-Type": "text/plain", "Cache-Control": "no-store"})
            return
        if path == "/config.js":
            body = b'window.__SYMPOSION_CONFIG__ = {"serverUrl":"","telegramAppUrl":""};\n'
            self._send(200, body, {"Content-Type": "application/javascript", "Cache-Control": "no-store"})
            entry.update(status=200, bytes_sent=len(body), cache_control="no-store")
            self.state.log(entry)
            return
        if path == "/release.json":
            payload = json.dumps(self.state.release_manifest()).encode()
            self._send(200, payload, {"Content-Type": "application/json", "Cache-Control": "no-store"})
            entry.update(status=200, bytes_sent=len(payload), cache_control="no-store")
            self.state.log(entry)
            return
        if path.startswith("/__research/"):
            self._serve_research(path[len("/__research/"):], entry, head_only=head_only)
            return
        if path.startswith("/__probe/blob/"):
            self._serve_probe_blob(path, query, entry, head_only=head_only)
            return
        if path.startswith("/assets/"):
            self._serve_content_addressed(path, entry, head_only=head_only)
            return
        if self.state.content_addressed_app and path in ("/index.wasm", "/index.pck"):
            name = path.lstrip("/")
            data = self.state._asset_bytes(name)
            if data is not None:
                digest = hashlib.sha256(data).hexdigest()
                location = f"/assets/{digest}/{name}"
                self._send(302, b"", {"Location": location, "Cache-Control": "no-store"})
                entry.update(status=302, bytes_sent=0, cache_control="no-store")
                self.state.log(entry)
                return

        # SPA static route with index.html fallback.
        target = path.lstrip("/") or "index.html"
        if target == "":
            target = "index.html"
        candidate = (self.state.root / target).resolve()
        if not candidate.is_file() or self.state.root not in candidate.parents:
            candidate = self.state.root / "index.html"
        self._serve_static(candidate, path, entry, head_only=head_only)

    def _serve_research(self, relative: str, entry: dict[str, object], *, head_only: bool) -> None:
        candidate = (self.state.research_dir / relative).resolve()
        if not candidate.is_file() or self.state.research_dir not in candidate.parents:
            self._send(404, b"not found\n", {"Content-Type": "text/plain"})
            entry["status"] = 404
            self.state.log(entry)
            return
        data = candidate.read_bytes()
        suffix = candidate.suffix
        mime = MIME_TYPES.get(suffix, mimetypes.guess_type(candidate.name)[0] or "application/octet-stream")
        headers = {"Cache-Control": "no-store"}
        if relative == "sw.js":
            headers["Service-Worker-Allowed"] = "/"
        self._send(200, data, {"Content-Type": mime, **headers}, head_only=head_only)
        entry.update(status=200, bytes_sent=len(data), cache_control="no-store")
        self.state.log(entry)

    def _serve_probe_blob(
        self,
        path: str,
        query: dict[str, list[str]],
        entry: dict[str, object],
        *,
        head_only: bool,
    ) -> None:
        digest = path.rsplit("/", 1)[-1]
        try:
            size = int(query.get("size", ["1048576"])[0])
        except ValueError:
            size = 1048576
        size = max(0, min(size, 16 * 1024 * 1024))
        seed = hashlib.sha256(digest.encode()).digest()
        body = (seed * (size // len(seed) + 1))[:size]
        self._serve_asset(
            body,
            name="probe.bin",
            cache_control="public, max-age=31536000, immutable",
            content_type="application/octet-stream",
            head_only=head_only,
            allow_gzip=False,
        )
        entry.update(status=200, bytes_sent=size, cache_control="public, max-age=31536000, immutable")
        self.state.log(entry)

    def _serve_content_addressed(self, path: str, entry: dict[str, object], *, head_only: bool) -> None:
        parts = path.split("/")
        if len(parts) != 4:
            self._send(404, b"not found\n", {"Content-Type": "text/plain"})
            entry["status"] = 404
            self.state.log(entry)
            return
        digest, name = parts[2], parts[3]
        data = self.state.resolve_hashed(digest, name)
        if data is None:
            self._send(404, b"not found\n", {"Content-Type": "text/plain"})
            entry["status"] = 404
            self.state.log(entry)
            return
        cache_control = "public, max-age=31536000, immutable"
        status, payload, _, _ = self._serve_asset(
            data,
            name=name,
            cache_control=cache_control,
            head_only=head_only,
        )
        entry.update(
            status=status,
            bytes_sent=len(payload),
            content_encoding=self.headers.get("Accept-Encoding", "") if status == 200 and "gzip" in self.headers.get("Accept-Encoding", "") and Path(name).suffix in PRECOMPRESSED_EXTENSIONS else "",
            cache_control=cache_control,
        )
        self.state.log(entry)

    def _serve_static(
        self,
        candidate: Path,
        request_path: str,
        entry: dict[str, object],
        *,
        head_only: bool,
    ) -> None:
        name = candidate.name
        data = candidate.read_bytes()
        if name == "index.wasm":
            variant_data = self.state._asset_bytes(name)
            if variant_data is not None:
                data = variant_data
        cache_control = "no-store" if name == "config.js" else "no-cache"
        if name == "index.wasm":
            cache_control = self.state.asset_cache_control
        status, payload, _, _ = self._serve_asset(
            data,
            name=name,
            cache_control=cache_control,
            content_type=MIME_TYPES.get(candidate.suffix, "application/octet-stream"),
            head_only=head_only,
        )
        entry.update(
            status=status,
            bytes_sent=len(payload),
            content_encoding="gzip" if status == 200 and "gzip" in self.headers.get("Accept-Encoding", "") and candidate.suffix in PRECOMPRESSED_EXTENSIONS else "",
            cache_control=cache_control,
        )
        self.state.log(entry)

class AssetHTTPServer(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True

    def __init__(self, address: tuple[str, int], state: AssetServerState) -> None:
        self.state = state
        super().__init__(address, AssetRequestHandler)


def start_server(state: AssetServerState, host: str = "127.0.0.1", port: int = 0) -> tuple[AssetHTTPServer, threading.Thread]:
    server = AssetHTTPServer((host, port), state)
    thread = threading.Thread(target=server.serve_forever, kwargs={"poll_interval": 0.05}, daemon=True)
    thread.start()
    return server, thread


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, required=True, help="Godot Web export directory")
    parser.add_argument("--port", type=int, default=8090)
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--asset-cache-control", default="no-cache")
    parser.add_argument("--content-addressed-app", action="store_true")
    parser.add_argument("--variant-wasm", action="store_true")
    args = parser.parse_args()
    research_dir = Path(__file__).resolve().parent
    state = AssetServerState(
        args.root,
        research_dir,
        asset_cache_control=args.asset_cache_control,
        content_addressed_app=args.content_addressed_app,
        variant_wasm=args.variant_wasm,
    )
    server = AssetHTTPServer((args.host, args.port), state)
    print(f"serving {args.root} on http://{args.host}:{server.server_port}", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
