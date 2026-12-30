// Browser integration helpers for the Godot Web client. This is not the
// application runtime: it only exposes runtime configuration, browser history,
// storage, Telegram Mini App integration and QR rendering to GDScript.

(function () {
	"use strict";

	var pathChanged = false;
	window.addEventListener("popstate", function () {
		pathChanged = true;
	});

	function configJson() {
		return JSON.stringify(window.__SYMPOSION_CONFIG__ || {});
	}

	function telegramWebApp() {
		try {
			if (window.Telegram && window.Telegram.WebApp) {
				return window.Telegram.WebApp;
			}
		} catch (error) {
			return null;
		}
		return null;
	}

	function telegramInitData() {
		var webApp = telegramWebApp();
		if (webApp && typeof webApp.initData === "string" && webApp.initData.trim() !== "") {
			return webApp.initData;
		}
		try {
			var hash = window.location.hash.startsWith("#")
				? window.location.hash.slice(1)
				: "";
			var fromHash = new URLSearchParams(hash).get("tgWebAppData");
			if (fromHash) {
				return fromHash;
			}
			var fromQuery = new URLSearchParams(window.location.search).get("tgWebAppData");
			if (fromQuery) {
				return fromQuery;
			}
		} catch (error) {
			return "";
		}
		return "";
	}

	function telegramAvailable() {
		return telegramWebApp() !== null;
	}

	function telegramStartParam() {
		var webApp = telegramWebApp();
		if (
			webApp &&
			webApp.initDataUnsafe &&
			typeof webApp.initDataUnsafe.start_param === "string"
		) {
			return webApp.initDataUnsafe.start_param;
		}
		try {
			var fromQuery = new URLSearchParams(window.location.search).get(
				"tgWebAppStartParam"
			);
			if (fromQuery) {
				return fromQuery;
			}
			var hash = window.location.hash.startsWith("#")
				? window.location.hash.slice(1)
				: "";
			var fromHash = new URLSearchParams(hash).get("tgWebAppStartParam");
			if (fromHash) {
				return fromHash;
			}
		} catch (error) {
			return "";
		}
		return "";
	}

	function activateTelegram() {
		var webApp = telegramWebApp();
		if (!webApp) {
			return;
		}
		try {
			if (typeof webApp.ready === "function") {
				webApp.ready();
			}
			if (typeof webApp.expand === "function") {
				webApp.expand();
			}
		} catch (error) {
			// Host integration errors must not block the web client.
		}
	}

	function storageGet(key) {
		try {
			return window.localStorage.getItem(key) || "";
		} catch (error) {
			return "";
		}
	}

	function storageSet(key, value) {
		try {
			window.localStorage.setItem(key, value);
		} catch (error) {
			// Ignore private-mode and quota failures.
		}
	}

	function storageRemove(key) {
		try {
			window.localStorage.removeItem(key);
		} catch (error) {
			// Ignore storage failures while clearing the session.
		}
	}

	function currentPath() {
		var path = window.location.pathname;
		if (/^\/assets\/[0-9a-f]{64}\/index\.html$/.test(path)) {
			var route = new URLSearchParams(window.location.search).get("__symposion_route");
			return route && route.startsWith("/") && !route.startsWith("//") ? route : "/";
		}
		return path;
	}

	function pushPath(path) {
		pathChanged = false;
		window.history.pushState({}, "", path);
	}

	function replacePath(path) {
		pathChanged = false;
		window.history.replaceState({}, "", path);
	}

	function consumePathChange() {
		if (!pathChanged) {
			return false;
		}
		pathChanged = false;
		return true;
	}

	function qrDataUrl(text) {
		try {
			if (typeof window.SymposionQRCode !== "function") {
				return "";
			}
			var level = window.SymposionQRErrorCorrectLevel.M;
			var qr = new window.SymposionQRCode(0, level);
			qr.addData(text);
			qr.make();
			var count = qr.getModuleCount();
			var scale = 8;
			var margin = 4;
			var size = (count + margin * 2) * scale;
			var canvas = document.createElement("canvas");
			canvas.width = size;
			canvas.height = size;
			var context = canvas.getContext("2d");
			if (!context) {
				return "";
			}
			context.fillStyle = "#ffffff";
			context.fillRect(0, 0, size, size);
			context.fillStyle = "#111827";
			for (var row = 0; row < count; row++) {
				for (var column = 0; column < count; column++) {
					if (qr.isDark(row, column)) {
						context.fillRect(
							(column + margin) * scale,
							(row + margin) * scale,
							scale,
							scale
						);
					}
				}
			}
			return canvas.toDataURL("image/png");
		} catch (error) {
			return "";
		}
	}

	window.SymposionClient = {
		configJson: configJson,
		telegramInitData: telegramInitData,
		telegramAvailable: telegramAvailable,
		telegramStartParam: telegramStartParam,
		activateTelegram: activateTelegram,
		storageGet: storageGet,
		storageSet: storageSet,
		storageRemove: storageRemove,
		currentPath: currentPath,
		pushPath: pushPath,
		replacePath: replacePath,
		consumePathChange: consumePathChange,
		qrDataUrl: qrDataUrl,
	};
})();
