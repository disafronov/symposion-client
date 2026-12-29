# Persistent static asset caching prototype

This directory contains the reproducible diagnostic and prototype for
[issue #24](https://github.com/disafronov/symposion-client/issues/24). It is
research code only and is not loaded by the production client.

The prototype measures:

- HTTP cache behavior with the current `Cache-Control: no-cache` + ETag setup,
  with content-addressed immutable URLs and with `no-store` (a stand-in for a
  WebView that cannot retain the large wasm entry);
- Cache Storage API with a service worker and without a service worker;
- IndexedDB as a fallback;
- cold launch, reload, new page, browser process restart, changed release,
  storage eviction and unavailable storage;
- actual response bytes from a local server that mirrors `docker/nginx.conf` and
  the precompressed `.gz` output.

Only static GET responses for `/index.wasm` and `/assets/...` are handled. API
responses, `config.js`, HTML and participant data are never cached.

## Files

| File | Purpose |
| --- | --- |
| `server.py` | Local static server mirroring nginx headers, gzip_static, strong ETag, content-addressed routes, release manifest and aggregate request throttling. |
| `probe.js` | Browser diagnostics and Cache Storage/IndexedDB fetch wrappers. |
| `probe.html` | Standalone diagnostics page; also usable on a real device when served from the client origin. |
| `sw.js` | Prototype service worker (manifest -> Cache Storage, cache-first). |
| `run_local.py` | Playwright runner for reproducible cold/warm scenarios. |
| `README.md` | This file. |
| `REPORT.md` | Research findings, platform matrix, measurements and recommendation. |

## Local reproduction

Requires a built Web export (`make build`) and Playwright with Chromium:

```sh
make build
python3 -m pip install playwright
python3 -m playwright install chromium
python3 research/asset-caching/run_local.py \
  --root dist \
  --strategies http,http-content-addressed,http-no-store,sw-manifest,cache-api-manifest,idb-manifest \
  --scenarios cold,warm_reload,restart,changed_release,evicted_storage,unavailable_storage \
  --output /tmp/asset-cache-results.json
```

`run_local.py` throttles responses on the server side (70 ms latency and
20 Mbps aggregate download by default) and sets a mobile viewport. `--cpu-rate`
controls Chromium CPU throttling (default 4; use `--cpu-rate 1` for an
unthrottled-CPU control). These are Chromium emulation controls, not real
Telegram WebView measurements.

Manual browser diagnostics:

```sh
python3 research/asset-caching/server.py --root dist --port 8090
# open http://127.0.0.1:8090/__research/probe.html
# or with diagnostics auto-run:
# http://127.0.0.1:8090/__research/probe.html?autorun=1&measure=1&digest=1
```

## Owner-run steps on unavailable real devices

No real Telegram mobile hosts were available in the research environment. The
following checks must be run by the owner on real devices before production
implementation.

### Telegram iOS / iPadOS (WKWebView)

Telegram iOS marks its `WebAppWebView` inspectable on iOS 16.4+
(`isInspectable = true` in `submodules/WebUI/Sources/WebAppWebView.swift`).

1. Deploy the client build with these research files reachable on the same
   origin (for example a temporary staging-only path `/__research/`) or paste
   the probe snippets from `probe.js` in the Safari Web Inspector console.
2. Connect the iPhone/iPad to a Mac with Safari and enable
   `Develop -> <device> -> Automation/Web Inspector` for the Telegram process.
3. Open the Mini App in Telegram and inspect the WebView. Confirm:
   - `window.isSecureContext === true`;
   - `typeof window.caches` (expected `object` in WKWebView; verify);
   - `typeof navigator.serviceWorker` (expected `undefined` in Telegram iOS;
     record actual value);
   - `typeof indexedDB` and `await navigator.storage.estimate()` (record
     `usage`, `quota`, `await navigator.storage.persisted()`);
   - `performance.getEntriesByType('resource')` for `index.wasm`:
     `transferSize`, `encodedBodySize`, `decodedBodySize`, `duration`.
4. Measure cold and warm:
   - cold: clear Telegram website data or reinstall the Mini App context, first
     open; record time from tap to usable UI plus server/CDN request log;
   - warm close/reopen: dismiss the Mini App and reopen without killing
     Telegram;
   - host process restart: force-quit Telegram, relaunch, open the Mini App;
   - app release with unchanged wasm and with changed wasm: confirm the
     manifest points to the same/new content hash; record whether the wasm body
     is transferred (`200`) or reused (`0` bytes);
   - eviction: clear website data for the client origin or wait for system
     storage pressure; confirm the app refetches and still starts;
   - unavailable storage: enable Lockdown Mode (disables Cache API in WebKit)
     or otherwise make Cache Storage unavailable; confirm the client falls back
     to the network without blocking startup.
5. Record the results in a table: host, iOS/Telegram version, cold/warm
   time-to-interactive, wasm transfer bytes/status, storage availability,
   quota/usage, close/reopen and process restart retention.

### Telegram Android

Telegram Android uses system `android.webkit.WebView`; Mini App cache mode is
left at `LOAD_DEFAULT`. Remote WebView debugging is not enabled by Telegram
source in the checked path, so use one of:

1. A temporary debuggable build or a same-origin diagnostic page served from a
   test Mini App URL, opened on the target device; run `probe.html` diagnostics
   and record the same fields as above. If `chrome://inspect` shows the WebView,
   use it for console and network inspection.
2. At minimum, open the same-origin probe page in Chrome for Android on the
   same device as a control and separately in the Telegram Mini App; record
   WebView version (`Settings -> About phone` / WebView package version),
   Cache API/IndexedDB/ServiceWorker availability, `storage.estimate()`, wasm
   transfer bytes and cold/warm timing.
3. Repeat the cold/warm, force-stop app, release unchanged/changed and storage
   eviction checks. Note that Telegram Android stores the WebView profile in
   `dataDir/app_webview` and `dataDir/cache/WebView`, shared across Telegram
   accounts, and clears it only on manual settings actions in the checked
   source.

### Telegram Desktop (Linux / Windows / macOS)

1. Open the same-origin probe page in a temporary named Mini App, or use the
   platform inspector (WebView2 DevTools on Windows, WebKit Inspector on Linux
   via `WEBKIT_INSPECTOR_SERVER`, Safari Web Inspector on macOS).
2. Record the engine/version (WebKitGTK, WebView2/EdgeHTML, WKWebView), wasm
   transfer bytes/status, Cache API/IndexedDB/ServiceWorker availability,
   storage quota/usage and cold/warm timing.
3. Repeat close/reopen, host process restart and logout/login (which clears the
   per-account `wvbots` profile on Telegram Desktop in the checked source).
   On Linux Wayland, note that the Mini App runs in a cross-origin iframe under
   `web.telegram.org`; record whether storage is partitioned/ephemeral.

### Desktop browser controls

Run `probe.html` and the local runner in Chromium, Firefox and Safari. Record
whether HTTP cache alone retains the wasm and whether Cache Storage/IndexedDB
reduce time-to-interactive on a representative throttled connection.

Report the measured values without extrapolating one platform to another.
