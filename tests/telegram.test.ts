import { afterEach, describe, expect, it, vi } from "vitest";
import {
  activateTelegramWebApp,
  DEFAULT_TELEGRAM_AUTH_PATH,
  readTelegramInitData,
} from "../src/integrations/telegram";

afterEach(() => {
  delete window.Telegram;
  window.history.replaceState({}, "", "/");
});

describe("Telegram integration boundary", () => {
  it("uses the documented default auth path", () => {
    expect(DEFAULT_TELEGRAM_AUTH_PATH).toBe("/api/v1/auth/telegram");
  });

  it("reads init data from the Telegram WebApp SDK first", () => {
    window.Telegram = { WebApp: { initData: "from-sdk" } };
    window.history.replaceState({}, "", "/?tgWebAppData=from-query#tgWebAppData=from-hash");
    expect(readTelegramInitData(window)).toBe("from-sdk");
  });

  it("falls back to Telegram launch data in the hash or query", () => {
    window.history.replaceState({}, "", "/#tgWebAppData=from%20hash");
    expect(readTelegramInitData(window)).toBe("from hash");
    window.history.replaceState({}, "", "/?tgWebAppData=from%20query");
    expect(readTelegramInitData(window)).toBe("from query");
  });

  it("returns null outside Telegram and activates the host when present", () => {
    expect(readTelegramInitData(window)).toBeNull();
    const ready = vi.fn();
    const expand = vi.fn();
    window.Telegram = { WebApp: { initData: "", ready, expand } };
    activateTelegramWebApp(window);
    expect(ready).toHaveBeenCalled();
    expect(expand).toHaveBeenCalled();
  });

  it("swallows host activation errors", () => {
    window.Telegram = {
      WebApp: {
        ready: () => {
          throw new Error("host unavailable");
        },
      },
    };
    expect(() => activateTelegramWebApp(window)).not.toThrow();
  });
});
