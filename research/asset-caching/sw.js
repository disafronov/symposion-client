// Prototype service worker for content-addressed static assets.
//
// It maps the logical /index.wasm path through /release.json to an immutable
// content-addressed URL, stores successful responses in Cache Storage and
// serves them cache-first. It never intercepts API, auth or HTML requests.

"use strict";

var CACHE_NAME = "symposion-probe-assets-v1";
var LOGICAL_WASM = "/index.wasm";
var MANIFEST_URL = "/release.json";

function basename(pathname) {
	var index = pathname.lastIndexOf("/");
	return index >= 0 ? pathname.slice(index + 1) : pathname;
}

async function resolveTarget(requestUrl) {
	var url = new URL(requestUrl);
	if (url.pathname !== LOGICAL_WASM) {
		return url;
	}
	try {
		var manifestResponse = await fetch(MANIFEST_URL, { cache: "no-store" });
		if (manifestResponse.ok) {
			var manifest = await manifestResponse.json();
			if (manifest && typeof manifest[LOGICAL_WASM] === "string") {
				return new URL(manifest[LOGICAL_WASM], self.location.href);
			}
		}
	} catch (error) {
		// Fall through to the logical request when the manifest is unavailable.
	}
	return url;
}

async function handleAssetRequest(request) {
	var target = await resolveTarget(request.url);
	if (target.origin !== self.location.origin) {
		return fetch(request);
	}
	var cacheable = target.pathname.startsWith("/assets/");
	var cache = await caches.open(CACHE_NAME);
	if (cacheable) {
		var cached = await cache.match(target.href);
		if (cached) {
			var hitHeaders = new Headers(cached.headers);
			hitHeaders.set("X-Asset-Cache-Probe", "hit");
			return new Response(cached.body, {
				status: cached.status,
				statusText: cached.statusText,
				headers: hitHeaders,
			});
		}
	}
	var response = await fetch(target.href);
	if (cacheable && response.ok && response.status === 200) {
		try {
			await cache.put(target.href, response.clone());
			var keys = await cache.keys();
			var currentBase = basename(target.pathname);
			for (var index = 0; index < keys.length; index += 1) {
				var keyUrl = new URL(keys[index].url);
				if (
					keyUrl.pathname.startsWith("/assets/") &&
					basename(keyUrl.pathname) === currentBase &&
					keyUrl.href !== target.href
				) {
					await cache.delete(keys[index]);
				}
			}
		} catch (error) {
			// Cache write failures must not break the network response.
		}
	}
	return response;
}

self.addEventListener("install", function () {
	self.skipWaiting();
});

self.addEventListener("activate", function (event) {
	event.waitUntil(self.clients.claim());
});

self.addEventListener("fetch", function (event) {
	var request = event.request;
	if (request.method !== "GET" || request.headers.has("range")) {
		return;
	}
	var url = new URL(request.url);
	if (url.origin !== self.location.origin) {
		return;
	}
	if (url.pathname === LOGICAL_WASM || url.pathname.startsWith("/assets/")) {
		event.respondWith(handleAssetRequest(request));
	}
});

self.addEventListener("message", function (event) {
	if (!event.data || event.data.type !== "GET_STATUS") {
		return;
	}
	var port = event.ports && event.ports[0];
	if (!port) {
		return;
	}
	caches.open(CACHE_NAME).then(function (cache) {
		return cache.keys().then(function (keys) {
			port.postMessage({ cacheName: CACHE_NAME, keys: keys.map(function (key) { return key.url; }) });
		});
	});
});
