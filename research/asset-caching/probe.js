// Browser-side diagnostics and prototype cache strategies.
//
// This file is intentionally independent of the production client. It tests
// HTTP caching, Cache Storage (with or without a service worker) and
// IndexedDB using a release manifest that maps logical asset paths to
// content-addressed immutable paths. Only static asset URLs are ever handled;
// API, auth and participant data are never cached.

(function () {
	"use strict";

	var DEFAULT_OPTIONS = {
		logical: "/index.wasm",
		manifest: "/release.json",
		cacheName: "symposion-probe-assets-v1",
		dbName: "symposion-probe-assets",
		storeName: "assets",
	};

	function mergeOptions(options) {
		var merged = {};
		var key;
		for (key in DEFAULT_OPTIONS) {
			if (Object.prototype.hasOwnProperty.call(DEFAULT_OPTIONS, key)) {
				merged[key] = DEFAULT_OPTIONS[key];
			}
		}
		if (options) {
			for (key in options) {
				if (Object.prototype.hasOwnProperty.call(options, key)) {
					merged[key] = options[key];
				}
			}
		}
		return merged;
	}

	function basename(pathname) {
		var index = pathname.lastIndexOf("/");
		return index >= 0 ? pathname.slice(index + 1) : pathname;
	}

	async function resolveTarget(origFetch, url, options) {
		if (url.pathname !== options.logical) {
			return url.href;
		}
		try {
			var manifestResponse = await origFetch(options.manifest, {
				cache: "no-store",
				credentials: "same-origin",
			});
			if (!manifestResponse.ok) {
				return url.href;
			}
			var manifest = await manifestResponse.json();
			if (manifest && typeof manifest[options.logical] === "string") {
				return new URL(manifest[options.logical], window.location.href).href;
			}
		} catch (error) {
			return url.href;
		}
		return url.href;
	}

	function probeRecord(strategy) {
		if (!window.__ASSET_CACHE_PROBE__) {
			window.__ASSET_CACHE_PROBE__ = {
				strategy: strategy,
				events: [],
				hits: 0,
				misses: 0,
				errors: [],
			};
		}
		return window.__ASSET_CACHE_PROBE__;
	}

	function addProbeHeader(response, value) {
		try {
			var headers = new Headers(response.headers);
			headers.set("X-Asset-Cache-Probe", value);
			return new Response(response.body, {
				status: response.status,
				statusText: response.statusText,
				headers: headers,
			});
		} catch (error) {
			return response;
		}
	}

	// Cache Storage fetch wrapper (no service worker). Install before the
	// application scripts run, for example with Playwright add_init_script.
	async function installFetchCache(options) {
		var opts = mergeOptions(options);
		var origFetch = window.fetch.bind(window);
		var record = probeRecord("cache-api");
		record.strategy = "cache-api";
		record.options = opts;
		window.fetch = async function (input, init) {
			try {
				var request = input instanceof Request ? input : new Request(input, init);
				if (request.method !== "GET") {
					return origFetch(input, init);
				}
				var url = new URL(request.url, window.location.href);
				if (url.origin !== window.location.origin) {
					return origFetch(input, init);
				}
				if (url.pathname !== opts.logical && !url.pathname.startsWith("/assets/")) {
					return origFetch(input, init);
				}
				if (!window.caches) {
					return origFetch(input, init);
				}
				var target = await resolveTarget(origFetch, url, opts);
				var targetUrl = new URL(target, window.location.href);
				var cache = await window.caches.open(opts.cacheName);
				var cached = await cache.match(target);
				if (cached) {
					record.hits += 1;
					record.events.push({ kind: "hit", target: targetUrl.pathname });
					return addProbeHeader(cached, "hit");
				}
				record.misses += 1;
				record.events.push({ kind: "miss", target: targetUrl.pathname });
				var response = await origFetch(target);
				if (response.ok && response.status === 200 && targetUrl.pathname.startsWith("/assets/")) {
					try {
						await cache.put(target, response.clone());
						var keys = await cache.keys();
						var currentBase = basename(targetUrl.pathname);
						for (var i = 0; i < keys.length; i += 1) {
							var keyUrl = new URL(keys[i].url);
							if (
								keyUrl.pathname.startsWith("/assets/") &&
								basename(keyUrl.pathname) === currentBase &&
								keyUrl.href !== target
							) {
								await cache.delete(keys[i]);
							}
						}
					} catch (error) {
						record.errors.push("cache.put: " + String(error));
					}
				}
				return response;
			} catch (error) {
				record.errors.push("cache-api: " + String(error));
				return origFetch(input, init);
			}
		};
	}

	// IndexedDB fetch wrapper. Install before the application scripts run.
	async function installFetchIndexedDb(options) {
		var opts = mergeOptions(options);
		var origFetch = window.fetch.bind(window);
		var record = probeRecord("indexeddb");
		record.strategy = "indexeddb";
		record.options = opts;

		var activeDb = null;

		function openDatabase() {
			return new Promise(function (resolve, reject) {
				if (!window.indexedDB) {
					reject(new Error("indexedDB unavailable"));
					return;
				}
				var request = window.indexedDB.open(opts.dbName, 1);
				request.onupgradeneeded = function () {
					var db = request.result;
					if (!db.objectStoreNames.contains(opts.storeName)) {
						db.createObjectStore(opts.storeName);
					}
				};
				request.onsuccess = function () {
					activeDb = request.result;
					resolve(request.result);
				};
				request.onerror = function () {
					reject(request.error || new Error("indexedDB open failed"));
				};
			});
		}

		record.closeDatabase = function () {
			if (activeDb) {
				activeDb.close();
				activeDb = null;
			}
		};

		var dbPromise = openDatabase().catch(function (error) {
			record.errors.push("indexeddb.open: " + String(error));
			return null;
		});

		function runTransaction(mode, action) {
			return dbPromise.then(function (db) {
				if (!db) {
					throw new Error("indexedDB unavailable");
				}
				return new Promise(function (resolve, reject) {
					var transaction = db.transaction(opts.storeName, mode);
					var store = transaction.objectStore(opts.storeName);
					var result;
					var request = action(store);
					request.onsuccess = function () {
						result = request.result;
					};
					request.onerror = function () {
						reject(request.error || new Error("indexedDB request failed"));
					};
					transaction.oncomplete = function () {
						resolve(result);
					};
					transaction.onerror = function () {
						reject(transaction.error || new Error("indexedDB transaction failed"));
					};
					transaction.onabort = function () {
						reject(transaction.error || new Error("indexedDB transaction aborted"));
					};
				});
			});
		}

		record.runTransaction = runTransaction;

		window.fetch = async function (input, init) {
			try {
				var request = input instanceof Request ? input : new Request(input, init);
				if (request.method !== "GET") {
					return origFetch(input, init);
				}
				var url = new URL(request.url, window.location.href);
				if (url.origin !== window.location.origin) {
					return origFetch(input, init);
				}
				if (url.pathname !== opts.logical && !url.pathname.startsWith("/assets/")) {
					return origFetch(input, init);
				}
				var target = await resolveTarget(origFetch, url, opts);
				var targetUrl = new URL(target, window.location.href);
				var cached;
				try {
					cached = await runTransaction("readonly", function (store) {
						return store.get(target);
					});
				} catch (error) {
					record.errors.push("indexeddb.get: " + String(error));
					return origFetch(target);
				}
				if (cached && cached.body) {
					record.hits += 1;
					record.events.push({ kind: "hit", target: targetUrl.pathname });
					var headers = new Headers();
					headers.set("Content-Type", cached.contentType || "application/wasm");
					headers.set("X-Asset-Cache-Probe", "hit");
					return new Response(cached.body, { status: cached.status || 200, headers: headers });
				}
				record.misses += 1;
				record.events.push({ kind: "miss", target: targetUrl.pathname });
				var response = await origFetch(target);
				if (response.ok && response.status === 200 && targetUrl.pathname.startsWith("/assets/")) {
					try {
						var body = await response.clone().arrayBuffer();
						var contentType = response.headers.get("Content-Type") || "application/wasm";
						await runTransaction("readwrite", function (store) {
							store.put({ body: body, contentType: contentType, status: response.status }, target);
							return store.openCursor();
						});
						var keys = await runTransaction("readonly", function (store) {
							return store.getAllKeys();
						});
						var currentBase = basename(targetUrl.pathname);
						for (var index = 0; index < keys.length; index += 1) {
							var key = String(keys[index]);
							var keyUrl = new URL(key, window.location.href);
							if (
								keyUrl.pathname.startsWith("/assets/") &&
								basename(keyUrl.pathname) === currentBase &&
								keyUrl.href !== target
							) {
								await runTransaction("readwrite", function (store) {
									return store.delete(key);
								});
							}
						}
					} catch (error) {
						record.errors.push("indexeddb.put: " + String(error));
					}
				}
				return response;
			} catch (error) {
				record.errors.push("indexeddb: " + String(error));
				return origFetch(input, init);
			}
		};
	}

	async function registerAssetWorker(options) {
		var opts = mergeOptions(options);
		var swUrl = opts.workerUrl || "/__research/sw.js";
		if (!navigator.serviceWorker) {
			throw new Error("serviceWorker unavailable");
		}
		var registration = await navigator.serviceWorker.register(swUrl, {
			scope: opts.scope || "/",
		});
		await navigator.serviceWorker.ready;
		if (!navigator.serviceWorker.controller) {
			// A reload is required before the active worker controls the page.
			return { registration: registration, controlled: false };
		}
		return { registration: registration, controlled: true };
	}

	async function unregisterWorkers() {
		if (!navigator.serviceWorker) {
			return [];
		}
		var registrations = await navigator.serviceWorker.getRegistrations();
		var results = [];
		for (var index = 0; index < registrations.length; index += 1) {
			results.push(await registrations[index].unregister());
		}
		return results;
	}

	async function storageSnapshot() {
		var snapshot = {
			userAgent: navigator.userAgent,
			platform: navigator.platform,
			origin: window.location.origin,
			secureContext: window.isSecureContext,
			features: {
				caches: typeof window.caches !== "undefined",
				indexedDB: typeof window.indexedDB !== "undefined",
				serviceWorker: typeof navigator.serviceWorker !== "undefined",
				storageManager: typeof navigator.storage !== "undefined",
				storageEstimate: !!(navigator.storage && navigator.storage.estimate),
				storagePersist: !!(navigator.storage && navigator.storage.persist),
				webAssemblyStreaming: typeof WebAssembly.instantiateStreaming !== "undefined",
			},
			cacheNames: [],
			serviceWorker: {
				controller: !!(navigator.serviceWorker && navigator.serviceWorker.controller),
				registrations: [],
			},
			indexedDB: { databases: [] },
			storage: null,
		};
		try {
			if (snapshot.features.storageEstimate) {
				var estimate = await navigator.storage.estimate();
				var persisted = snapshot.features.storagePersist ? await navigator.storage.persisted() : null;
				snapshot.storage = {
					usage: estimate.usage,
					quota: estimate.quota,
					usageDetails: estimate.usageDetails || null,
					persisted: persisted,
				};
			}
		} catch (error) {
			snapshot.storage = { error: String(error) };
		}
		try {
			if (snapshot.features.caches) {
				snapshot.cacheNames = await window.caches.keys();
			}
		} catch (error) {
			snapshot.cacheNames = ["error: " + String(error)];
		}
		try {
			if (navigator.serviceWorker) {
				var registrations = await navigator.serviceWorker.getRegistrations();
				snapshot.serviceWorker.registrations = registrations.map(function (item) {
					return {
						scope: item.scope,
						active: item.active ? item.active.state : null,
						waiting: item.waiting ? item.waiting.state : null,
					};
				});
			}
		} catch (error) {
			snapshot.serviceWorker.error = String(error);
		}
		try {
			if (window.indexedDB && typeof window.indexedDB.databases === "function") {
				snapshot.indexedDB.databases = await window.indexedDB.databases();
			}
		} catch (error) {
			snapshot.indexedDB.error = String(error);
		}
		return snapshot;
	}

	async function measureFetch(url, options) {
		var opts = options || {};
		var started = performance.now();
		var response = await fetch(url, {
			cache: opts.cache || "default",
			credentials: "same-origin",
		});
		var headersMs = performance.now();
		var body = await response.arrayBuffer();
		var bodyMs = performance.now();
		var result = {
			url: url,
			status: response.status,
			ok: response.ok,
			probeHeader: response.headers.get("X-Asset-Cache-Probe") || "",
			contentEncoding: response.headers.get("Content-Encoding") || "",
			contentType: response.headers.get("Content-Type") || "",
			bytes: body.byteLength,
			fetchMs: Math.round((headersMs - started) * 10) / 10,
			bodyMs: Math.round((bodyMs - headersMs) * 10) / 10,
			totalMs: Math.round((bodyMs - started) * 10) / 10,
		};
		if (opts.compile) {
			var compileStarted = performance.now();
			try {
				await WebAssembly.compile(body);
				result.compileOk = true;
			} catch (error) {
				result.compileOk = false;
				result.compileError = String(error);
			}
			result.compileMs = Math.round((performance.now() - compileStarted) * 10) / 10;
		}
		if (opts.digest) {
			try {
				var hash = await crypto.subtle.digest("SHA-256", body);
				result.sha256 = Array.from(new Uint8Array(hash))
					.map(function (byte) {
						return byte.toString(16).padStart(2, "0");
					})
					.join("");
			} catch (error) {
				result.digestError = String(error);
			}
		}
		var resourceEntries = performance.getEntriesByType("resource");
		for (var index = resourceEntries.length - 1; index >= 0; index -= 1) {
			var entry = resourceEntries[index];
			if (entry.name === new URL(url, window.location.href).href) {
				result.resourceTiming = {
					transferSize: entry.transferSize,
					encodedBodySize: entry.encodedBodySize,
					decodedBodySize: entry.decodedBodySize,
					duration: entry.duration,
				};
				break;
			}
		}
		return result;
	}

	async function clearProbeStorage() {
		var removedCaches = [];
		if (window.caches) {
			var names = await window.caches.keys();
			for (var index = 0; index < names.length; index += 1) {
				if (names[index].indexOf("symposion-probe") === 0) {
					removedCaches.push(await window.caches.delete(names[index]));
				}
			}
		}
		if (window.__ASSET_CACHE_PROBE__ && typeof window.__ASSET_CACHE_PROBE__.closeDatabase === "function") {
			window.__ASSET_CACHE_PROBE__.closeDatabase();
		}
		var removedDb = await new Promise(function (resolve) {
			if (!window.indexedDB) {
				resolve(false);
				return;
			}
			var request = window.indexedDB.deleteDatabase("symposion-probe-assets");
			request.onsuccess = function () {
				resolve(true);
			};
			request.onerror = function () {
				resolve(false);
			};
			request.onblocked = function () {
				resolve(false);
			};
		});
		return { caches: removedCaches, indexedDB: removedDb };
	}

	async function runPageDiagnostics(options) {
		var params = options || {};
		var asset = params.asset || "/index.wasm";
		var storage = await storageSnapshot();
		var result = { storage: storage };
		if (params.measure) {
			result.fetch = await measureFetch(asset, {
				cache: params.cache || "default",
				compile: !!params.compile,
				digest: !!params.digest,
			});
		}
		if (params.registerWorker) {
			try {
				result.worker = await registerAssetWorker({
					workerUrl: params.workerUrl || "sw.js",
					scope: "/",
				});
			} catch (error) {
				result.worker = { error: String(error) };
			}
		}
		window.__PROBE_RESULT__ = result;
		return result;
	}

	window.AssetCacheProbe = {
		installFetchCache: installFetchCache,
		installFetchIndexedDb: installFetchIndexedDb,
		registerAssetWorker: registerAssetWorker,
		unregisterWorkers: unregisterWorkers,
		storageSnapshot: storageSnapshot,
		measureFetch: measureFetch,
		clearProbeStorage: clearProbeStorage,
		runPageDiagnostics: runPageDiagnostics,
	};
})();
