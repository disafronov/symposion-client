#!/usr/bin/env python3
"""Reproducible local measurements for the asset-caching prototype.

Uses Playwright Chromium with a persistent profile to measure cold/warm app
launch, transferred bytes, cache hits, release changes, storage eviction and
unavailable-storage fallback. Chromium results are an emulation control, not
real Telegram WebView evidence.
"""

from __future__ import annotations

import argparse
import json
import shutil
import sys
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO_ROOT = HERE.parents[1]
sys.path.insert(0, str(HERE))

from server import AssetServerState, start_server  # noqa: E402

DEFAULT_STRATEGIES = [
    "http",
    "http-content-addressed",
    "http-no-store",
    "sw-manifest",
    "cache-api-manifest",
    "idb-manifest",
]

STRATEGY_NOTES = {
    "http": "Current nginx headers: Cache-Control no-cache + ETag; stock Godot URLs.",
    "http-content-addressed": "302 from logical asset to immutable content-addressed URL (HTTP cache only).",
    "http-no-store": "Emulates a WebView that cannot retain the large wasm in its HTTP cache.",
    "sw-manifest": "Service worker maps manifest URL to Cache Storage, cache-first.",
    "cache-api-manifest": "Fetch wrapper uses Cache Storage without a service worker.",
    "idb-manifest": "Fetch wrapper stores the wasm ArrayBuffer in IndexedDB.",
}


def read_probe_js() -> str:
    return (HERE / "probe.js").read_text()


def init_script_for(strategy: str, unavailable: bool) -> str | None:
    probe_js = read_probe_js()
    disable = ""
    if unavailable:
        if strategy in ("sw-manifest", "cache-api-manifest"):
            disable = (
                "try { Object.defineProperty(window, 'caches', { get: function () { return undefined; }, configurable: true }); } catch (e) {}\n"
                "try { Object.defineProperty(navigator, 'serviceWorker', { get: function () { return undefined; }, configurable: true }); } catch (e) {}\n"
            )
        elif strategy == "idb-manifest":
            disable = "try { Object.defineProperty(window, 'indexedDB', { get: function () { return undefined; }, configurable: true }); } catch (e) {}\n"
    extra = ""
    if strategy == "cache-api-manifest":
        extra = "window.AssetCacheProbe.installFetchCache({ logical: '/index.wasm', manifest: '/release.json' });\n"
    elif strategy == "idb-manifest":
        extra = "window.AssetCacheProbe.installFetchIndexedDb({ logical: '/index.wasm', manifest: '/release.json' });\n"
    return disable + probe_js + "\n" + extra


def summarize_logs(logs: list[dict[str, object]]) -> dict[str, object]:
    requests = []
    wasm_bytes = 0
    wasm_statuses: dict[str, int] = {}
    total_bytes = 0
    for entry in logs:
        path = str(entry.get("path", ""))
        status = int(entry.get("status", 0))
        sent = int(entry.get("bytes_sent", 0))
        total_bytes += sent
        requests.append(
            {
                "path": path,
                "status": status,
                "bytes": sent,
                "cache_control": entry.get("cache_control", ""),
                "content_encoding": entry.get("content_encoding", ""),
            }
        )
        base = path.rsplit("/", 1)[-1]
        if base == "index.wasm" or base == "index.pck":
            if base == "index.wasm":
                wasm_bytes += sent
                key = f"{status}"
                wasm_statuses[key] = wasm_statuses.get(key, 0) + 1
    return {
        "requests": requests,
        "request_count": len(requests),
        "total_response_bytes": total_bytes,
        "wasm_response_bytes": wasm_bytes,
        "wasm_status_counts": wasm_statuses,
    }


def collect_page_state(page, logs: list[dict[str, object]]) -> dict[str, object]:
    timing = page.evaluate(
        """() => {
            const resources = performance.getEntriesByType('resource').map((entry) => ({
                name: entry.name,
                duration: entry.duration,
                transferSize: entry.transferSize,
                encodedBodySize: entry.encodedBodySize,
                decodedBodySize: entry.decodedBodySize,
            })).filter((entry) => entry.name.endsWith('.wasm') || entry.name.endsWith('.pck') || entry.name.endsWith('.js') || entry.name.includes('/assets/'));
            let probe = null;
            if (window.__ASSET_CACHE_PROBE__) {
                probe = {
                    strategy: window.__ASSET_CACHE_PROBE__.strategy,
                    hits: window.__ASSET_CACHE_PROBE__.hits,
                    misses: window.__ASSET_CACHE_PROBE__.misses,
                    events: window.__ASSET_CACHE_PROBE__.events,
                    errors: window.__ASSET_CACHE_PROBE__.errors,
                };
            }
            return {
                navigationMs: performance.now(),
                resources: resources,
                probe: probe,
                controlled: !!(navigator.serviceWorker && navigator.serviceWorker.controller),
            };
        }"""
    )
    storage = page.evaluate("() => window.AssetCacheProbe ? window.AssetCacheProbe.storageSnapshot() : null")
    return {
        "navigation_ms": round(float(timing["navigationMs"]), 1),
        "resources": timing["resources"],
        "probe": timing["probe"],
        "controlled": timing["controlled"],
        "storage": storage,
        "server": summarize_logs(logs),
    }


def boot_app(page, base_url: str, timeout_ms: int, errors: list[str]) -> tuple[bool, float, str]:
    """Navigate and wait until the Godot status overlay is removed.

    The removal happens in the stock index.html after engine.startGame()
    resolves, so it approximates time to engine/project start.
    """
    started = time.perf_counter()
    errors.clear()
    try:
        page.goto(base_url + "/", wait_until="commit", timeout=timeout_ms)
        page.wait_for_function(
            "() => !!document.querySelector('canvas') && !document.getElementById('status')",
            timeout=timeout_ms,
        )
        elapsed = (time.perf_counter() - started) * 1000.0
        return True, elapsed, ""
    except Exception as error:  # noqa: BLE001
        notice = ""
        try:
            notice = page.evaluate(
                "() => { const el = document.getElementById('status-notice'); return el ? el.textContent : ''; }"
            )
        except Exception:  # noqa: BLE001
            pass
        return False, (time.perf_counter() - started) * 1000.0, f"{error}; notice={notice}"


def launch_context(playwright, profile_dir: Path, throttle: dict[str, object] | None):
    context = playwright.chromium.launch_persistent_context(
        str(profile_dir),
        headless=True,
        args=[
            "--no-sandbox",
            "--disable-gpu",
            "--disable-dev-shm-usage",
            "--host-resolver-rules=MAP telegram.org ~NOTFOUND",
        ],
        viewport={"width": 390, "height": 844},
        device_scale_factor=3,
        is_mobile=True,
        has_touch=True,
    )
    context.set_default_timeout(120000)
    return context


def new_page(context, throttle: dict[str, object] | None):
    page = context.new_page()
    if throttle and throttle.get("cpu_rate", 1) > 1:
        cdp = context.new_cdp_session(page)
        cdp.send("Emulation.setCPUThrottlingRate", {"rate": throttle["cpu_rate"]})
        page._asset_probe_cdp = cdp  # type: ignore[attr-defined]
    return page


def register_worker(context, base_url: str) -> dict[str, object]:
    page = context.new_page()
    page.goto(base_url + "/__research/probe.html", wait_until="load")
    result = page.evaluate(
        """async () => {
            try {
                await navigator.serviceWorker.register('/__research/sw.js', { scope: '/' });
                await navigator.serviceWorker.ready;
                return { ok: true, controller: !!navigator.serviceWorker.controller };
            } catch (error) {
                return { ok: false, error: String(error) };
            }
        }"""
    )
    page.close()
    return result


def clear_http_cache(context) -> None:
    page = context.new_page()
    page.goto("about:blank")
    cdp = context.new_cdp_session(page)
    cdp.send("Network.clearBrowserCache")
    page.close()


def clear_probe_storage(context, base_url: str) -> dict[str, object]:
    page = context.new_page()
    page.goto(base_url + "/__research/probe.html", wait_until="load")
    result = page.evaluate("() => AssetCacheProbe.clearProbeStorage()")
    page.close()
    return result


def collect_errors(page) -> list[str]:
    page.on("pageerror", lambda error: page._errors.append("pageerror: " + str(error)))  # type: ignore[attr-defined]
    page.on("console", lambda message: page._errors.append("console: " + message.text) if message.type == "error" else None)  # type: ignore[attr-defined]


def configure_server(state: AssetServerState, strategy: str) -> None:
    state.asset_cache_control = "no-cache"
    state.content_addressed_app = False
    if strategy == "http-content-addressed":
        state.content_addressed_app = True
    elif strategy == "http-no-store":
        state.asset_cache_control = "no-store"


def prepare_strategy_context(context, base_url: str, strategy: str, unavailable: bool) -> dict[str, object] | None:
    if strategy == "sw-manifest" and not unavailable:
        return register_worker(context, base_url)
    if strategy == "sw-manifest" and unavailable:
        page = context.new_page()
        page.goto(base_url + "/__research/probe.html", wait_until="load")
        result = page.evaluate(
            """async () => {
                try {
                    await navigator.serviceWorker.register('/__research/sw.js', { scope: '/' });
                    return { ok: true };
                } catch (error) {
                    return { ok: false, error: String(error) };
                }
            }"""
        )
        page.close()
        return result
    return None


def run_scenario(
    playwright,
    state: AssetServerState,
    base_url: str,
    strategy: str,
    scenario: str,
    profile_dir: Path,
    init_script: str | None,
    throttle: dict[str, object] | None,
    timeout_ms: int,
    *,
    variant_before: bool,
    fresh_profile: bool,
) -> dict[str, object]:
    record: dict[str, object] = {
        "strategy": strategy,
        "scenario": scenario,
        "throttle": throttle,
        "unavailable_storage": scenario == "unavailable_storage",
        "note": STRATEGY_NOTES.get(strategy, ""),
    }
    context = None
    page = None
    errors: list[str] = []
    try:
        if fresh_profile and profile_dir.exists():
            shutil.rmtree(profile_dir)
        if scenario == "cold" and profile_dir.exists():
            shutil.rmtree(profile_dir)
        context = launch_context(playwright, profile_dir, throttle)
        if init_script:
            context.add_init_script(script=init_script)
        worker = prepare_strategy_context(context, base_url, strategy, scenario == "unavailable_storage")
        record["worker_bootstrap"] = worker
        state.reset_logs()
        page = new_page(context, throttle)
        page._errors = errors  # type: ignore[attr-defined]
        collect_errors(page)
        ok, elapsed, error = boot_app(page, base_url, timeout_ms, errors)
        record.update(boot_ok=ok, boot_error=error, elapsed_ms=round(elapsed, 1))
        state_data = collect_page_state(page, state.snapshot_logs())
        state_data["elapsed_ms"] = round(elapsed, 1)
        record["result"] = state_data
    except Exception as error:  # noqa: BLE001
        record["error"] = str(error)
    finally:
        if page is not None:
            try:
                page.close()
            except Exception:  # noqa: BLE001
                pass
        if context is not None:
            try:
                context.close()
            except Exception:  # noqa: BLE001
                pass
    return record


def run_strategy(
    playwright,
    state: AssetServerState,
    base_url: str,
    strategy: str,
    profile_root: Path,
    throttle: dict[str, object] | None,
    timeout_ms: int,
    scenarios: set[str],
) -> list[dict[str, object]]:
    configure_server(state, strategy)
    state.variant_wasm = False
    profile_dir = profile_root / strategy
    if profile_dir.exists():
        shutil.rmtree(profile_dir)
    profile_dir.mkdir(parents=True, exist_ok=True)
    records: list[dict[str, object]] = []
    init_script = init_script_for(strategy, unavailable=False)

    if "cold" in scenarios:
        records.append(
            run_scenario(
                playwright,
                state,
                base_url,
                strategy,
                "cold",
                profile_dir,
                init_script,
                throttle,
                timeout_ms,
                variant_before=False,
                fresh_profile=True,
            )
        )

    if "warm_reload" in scenarios:
        context = launch_context(playwright, profile_dir, throttle)
        if init_script:
            context.add_init_script(script=init_script)
        prepare_strategy_context(context, base_url, strategy, False)
        page = new_page(context, throttle)
        errors: list[str] = []
        page._errors = errors  # type: ignore[attr-defined]
        collect_errors(page)
        state.reset_logs()
        ok, elapsed, error = boot_app(page, base_url, timeout_ms, errors)
        record = {
            "strategy": strategy,
            "scenario": "cold_then_reload",
            "throttle": throttle,
            "note": STRATEGY_NOTES.get(strategy, ""),
        }
        record.update(boot_ok=ok, boot_error=error, elapsed_ms=round(elapsed, 1))
        state.reset_logs()
        ok2, elapsed2, error2 = boot_app(page, base_url, timeout_ms, errors)
        record.update(reload_ok=ok2, reload_error=error2, reload_elapsed_ms=round(elapsed2, 1))
        record["cold_result"] = {"server": summarize_logs([])}
        state_data = collect_page_state(page, state.snapshot_logs())
        state_data["elapsed_ms"] = round(elapsed2, 1)
        record["result"] = state_data
        page.close()
        context.close()
        records.append(record)

    if "restart" in scenarios:
        # Ensure the profile exists and is warm from a cold launch.
        context = launch_context(playwright, profile_dir, throttle)
        if init_script:
            context.add_init_script(script=init_script)
        prepare_strategy_context(context, base_url, strategy, False)
        page = new_page(context, throttle)
        errors: list[str] = []
        page._errors = errors  # type: ignore[attr-defined]
        collect_errors(page)
        state.reset_logs()
        ok, elapsed, error = boot_app(page, base_url, timeout_ms, errors)
        record = {
            "strategy": strategy,
            "scenario": "warm_restart",
            "throttle": throttle,
            "note": STRATEGY_NOTES.get(strategy, ""),
        }
        record.update(boot_ok=ok, boot_error=error, elapsed_ms=round(elapsed, 1))
        page.close()
        context.close()
        # Reopen the same persistent profile: host process restart emulation.
        context = launch_context(playwright, profile_dir, throttle)
        if init_script:
            context.add_init_script(script=init_script)
        prepare_strategy_context(context, base_url, strategy, False)
        state.reset_logs()
        page = new_page(context, throttle)
        errors = []
        page._errors = errors  # type: ignore[attr-defined]
        collect_errors(page)
        ok2, elapsed2, error2 = boot_app(page, base_url, timeout_ms, errors)
        record.update(
            restart_ok=ok2,
            restart_error=error2,
            restart_elapsed_ms=round(elapsed2, 1),
        )
        state_data = collect_page_state(page, state.snapshot_logs())
        state_data["elapsed_ms"] = round(elapsed2, 1)
        record["result"] = state_data
        page.close()
        context.close()
        records.append(record)

    if "changed_release" in scenarios:
        # Warm profile first with the original wasm.
        context = launch_context(playwright, profile_dir, throttle)
        if init_script:
            context.add_init_script(script=init_script)
        prepare_strategy_context(context, base_url, strategy, False)
        state.variant_wasm = False
        page = new_page(context, throttle)
        errors: list[str] = []
        page._errors = errors  # type: ignore[attr-defined]
        collect_errors(page)
        state.reset_logs()
        ok, elapsed, error = boot_app(page, base_url, timeout_ms, errors)
        page.close()
        context.close()
        # Publish a changed wasm under a new content hash / ETag.
        state.variant_wasm = True
        context = launch_context(playwright, profile_dir, throttle)
        if init_script:
            context.add_init_script(script=init_script)
        prepare_strategy_context(context, base_url, strategy, False)
        state.reset_logs()
        page = new_page(context, throttle)
        errors = []
        page._errors = errors  # type: ignore[attr-defined]
        collect_errors(page)
        ok2, elapsed2, error2 = boot_app(page, base_url, timeout_ms, errors)
        record = {
            "strategy": strategy,
            "scenario": "changed_release",
            "throttle": throttle,
            "note": STRATEGY_NOTES.get(strategy, ""),
        }
        record.update(
            warm_ok=ok,
            warm_elapsed_ms=round(elapsed, 1),
            changed_ok=ok2,
            changed_error=error2,
            changed_elapsed_ms=round(elapsed2, 1),
        )
        state_data = collect_page_state(page, state.snapshot_logs())
        state_data["elapsed_ms"] = round(elapsed2, 1)
        record["result"] = state_data
        page.close()
        context.close()
        records.append(record)

    if "evicted_storage" in scenarios:
        # Warm profile, then clear only the strategy cache and relaunch.
        context = launch_context(playwright, profile_dir, throttle)
        if init_script:
            context.add_init_script(script=init_script)
        prepare_strategy_context(context, base_url, strategy, False)
        state.variant_wasm = False
        page = new_page(context, throttle)
        errors: list[str] = []
        page._errors = errors  # type: ignore[attr-defined]
        collect_errors(page)
        boot_app(page, base_url, timeout_ms, errors)
        page.close()
        if strategy in ("http", "http-content-addressed", "http-no-store"):
            clear_http_cache(context)
        else:
            clear_probe_storage(context, base_url)
            # Chromium may still have the immutable hashed asset in its HTTP
            # cache after only Cache Storage/IndexedDB was evicted.
            clear_http_cache(context)
        context.close()
        context = launch_context(playwright, profile_dir, throttle)
        if init_script:
            context.add_init_script(script=init_script)
        prepare_strategy_context(context, base_url, strategy, False)
        state.reset_logs()
        page = new_page(context, throttle)
        errors = []
        page._errors = errors  # type: ignore[attr-defined]
        collect_errors(page)
        ok, elapsed, error = boot_app(page, base_url, timeout_ms, errors)
        record = {
            "strategy": strategy,
            "scenario": "evicted_storage",
            "throttle": throttle,
            "note": STRATEGY_NOTES.get(strategy, ""),
        }
        record.update(boot_ok=ok, boot_error=error, elapsed_ms=round(elapsed, 1))
        state_data = collect_page_state(page, state.snapshot_logs())
        state_data["elapsed_ms"] = round(elapsed, 1)
        record["result"] = state_data
        page.close()
        context.close()
        records.append(record)

    if "unavailable_storage" in scenarios and strategy in ("sw-manifest", "cache-api-manifest", "idb-manifest"):
        configure_server(state, strategy)
        state.variant_wasm = False
        unavailable_profile = profile_root / (strategy + "-unavailable")
        if unavailable_profile.exists():
            shutil.rmtree(unavailable_profile)
        unavailable_init = init_script_for(strategy, unavailable=True)
        record = run_scenario(
            playwright,
            state,
            base_url,
            strategy,
            "unavailable_storage",
            unavailable_profile,
            unavailable_init,
            throttle,
            timeout_ms,
            variant_before=False,
            fresh_profile=False,
        )
        records.append(record)

    return records


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=REPO_ROOT / "dist")
    parser.add_argument("--strategies", default=",".join(DEFAULT_STRATEGIES))
    parser.add_argument(
        "--scenarios",
        default="cold,warm_reload,restart,changed_release,evicted_storage,unavailable_storage",
    )
    parser.add_argument("--latency-ms", type=int, default=70)
    parser.add_argument("--download-mbps", type=float, default=20.0)
    parser.add_argument("--upload-mbps", type=float, default=10.0)
    parser.add_argument("--cpu-rate", type=int, default=4)
    parser.add_argument("--timeout-ms", type=int, default=180000)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--keep-profiles", action="store_true")
    args = parser.parse_args()

    if not (args.root / "index.wasm").is_file():
        raise SystemExit(f"missing Web export in {args.root}; run make build first")
    try:
        from playwright.sync_api import sync_playwright
    except ImportError:
        raise SystemExit("Playwright Python is required; install playwright and run playwright install chromium")

    strategies = [item.strip() for item in args.strategies.split(",") if item.strip()]
    scenarios = {item.strip() for item in args.scenarios.split(",") if item.strip()}

    state = AssetServerState(args.root, HERE)
    state.set_throttle(args.latency_ms, int(args.download_mbps * 1024 * 1024 / 8))
    server, _ = start_server(state)
    base_url = f"http://127.0.0.1:{server.server_port}"
    profile_root = Path(tempfile.mkdtemp(prefix="asset-probe-"))
    throttle = {
        "latency_ms": args.latency_ms,
        "download_bps": int(args.download_mbps * 1024 * 1024 / 8),
        "upload_bps": int(args.upload_mbps * 1024 * 1024 / 8),
        "cpu_rate": args.cpu_rate,
    }
    records: list[dict[str, object]] = []
    try:
        with sync_playwright() as playwright:
            for strategy in strategies:
                print(f"strategy: {strategy}", flush=True)
                records.extend(
                    run_strategy(
                        playwright,
                        state,
                        base_url,
                        strategy,
                        profile_root,
                        throttle,
                        args.timeout_ms,
                        scenarios,
                    )
                )
    finally:
        server.shutdown()
        server.server_close()
        if not args.keep_profiles:
            shutil.rmtree(profile_root, ignore_errors=True)

    output = json.dumps(records, indent=2)
    if args.output:
        args.output.write_text(output + "\n")
    print(output)


if __name__ == "__main__":
    main()
