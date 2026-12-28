// Telegram integration boundary. The wire contract leaves credential exchange
// deployment-specific; only this module interprets Telegram WebApp launch data
// and calls the server's provider-specific auth endpoint.

import { ContractError, requestJsonUrl, type FetchLike } from "../contract/http";
import type { AuthSession } from "../contract/types";
import { expectAuthSession } from "../contract/validate";

/** Default Telegram credential exchange endpoint, outside the /v1 contract. */
export const DEFAULT_TELEGRAM_AUTH_PATH = "/api/v1/auth/telegram";

/** Signal readiness to the Telegram Mini App host when it is present. */
export function activateTelegramWebApp(win: Window = window): void {
  const webApp = win.Telegram?.WebApp;
  if (!webApp) {
    return;
  }
  try {
    webApp.ready?.();
    webApp.expand?.();
  } catch {
    // Host integration errors must never prevent the web client from loading.
  }
}

/** Read raw Telegram init data from the SDK or the launch URL. */
export function readTelegramInitData(win: Window = window): string | null {
  const fromWebApp = win.Telegram?.WebApp?.initData;
  if (typeof fromWebApp === "string" && fromWebApp.trim() !== "") {
    return fromWebApp;
  }

  const hash = win.location.hash.startsWith("#") ? win.location.hash.slice(1) : win.location.hash;
  const fromHash = new URLSearchParams(hash).get("tgWebAppData");
  if (fromHash) {
    return fromHash;
  }

  const fromQuery = new URLSearchParams(win.location.search).get("tgWebAppData");
  return fromQuery || null;
}

function defaultFetch(input: string, init?: RequestInit): Promise<Response> {
  return globalThis.fetch(input, init);
}

/**
 * Exchange Telegram WebApp init data for a Symposion session token.
 *
 * The endpoint path is deployment-specific integration and configurable; the
 * returned bearer token is then used by the domain client, so Telegram never
 * appears in `/v1` protocol payloads.
 */
export class TelegramAuth {
  constructor(
    private readonly serverUrl: string,
    private readonly authPath: string = DEFAULT_TELEGRAM_AUTH_PATH,
    private readonly fetchImpl: FetchLike = defaultFetch,
  ) {}

  async authenticate(initData: string): Promise<AuthSession> {
    const trimmed = initData.trim();
    if (trimmed === "") {
      throw new ContractError(0, "invalid_request", "Telegram init data is missing.");
    }
    const url = `${this.serverUrl.replace(/\/+$/, "")}${this.authPath}`;
    const data = await requestJsonUrl<unknown>(url, {
      method: "POST",
      body: { init_data: trimmed },
      fetchImpl: this.fetchImpl,
    });
    return expectAuthSession(data);
  }
}
