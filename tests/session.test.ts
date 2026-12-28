import { describe, expect, it, vi } from "vitest";
import type { AuthSession } from "../src/contract/types";
import {
  clearSession,
  loadSession,
  saveSession,
  SESSION_STORAGE_KEY,
} from "../src/session";

function memoryStorage(initial: Record<string, string> = {}) {
  const values = new Map(Object.entries(initial));
  return {
    values,
    getItem: vi.fn((key: string) => values.get(key) ?? null),
    setItem: vi.fn((key: string, value: string) => {
      values.set(key, value);
    }),
    removeItem: vi.fn((key: string) => {
      values.delete(key);
    }),
  };
}

const session: AuthSession = {
  access_token: "token-alice",
  token_type: "Bearer",
  expires_at: "2099-01-01T00:00:00Z",
  user: { id: "pt-alice", display_name: "Alice", username: null },
};

describe("session storage", () => {
  it("saves, loads and clears the session", () => {
    const storage = memoryStorage();
    saveSession(storage, session);
    expect(storage.setItem).toHaveBeenCalledWith(SESSION_STORAGE_KEY, JSON.stringify(session));
    expect(loadSession(storage)).toEqual(session);
    clearSession(storage);
    expect(loadSession(storage)).toBeNull();
  });

  it("discards expired sessions", () => {
    const storage = memoryStorage({
      [SESSION_STORAGE_KEY]: JSON.stringify({ ...session, expires_at: "2000-01-01T00:00:00Z" }),
    });
    expect(loadSession(storage)).toBeNull();
    expect(storage.removeItem).toHaveBeenCalledWith(SESSION_STORAGE_KEY);
  });

  it("discards corrupt or invalid sessions", () => {
    for (const raw of ["not-json", JSON.stringify({ access_token: 1 }), JSON.stringify([])]) {
      const storage = memoryStorage({ [SESSION_STORAGE_KEY]: raw });
      expect(loadSession(storage)).toBeNull();
      expect(storage.removeItem).toHaveBeenCalledWith(SESSION_STORAGE_KEY);
    }
  });

  it("survives storage failures", () => {
    const storage = {
      getItem: vi.fn(() => {
        throw new Error("denied");
      }),
      setItem: vi.fn(() => {
        throw new Error("quota");
      }),
      removeItem: vi.fn(() => {
        throw new Error("denied");
      }),
    };
    expect(loadSession(storage)).toBeNull();
    expect(() => saveSession(storage, session)).not.toThrow();
    expect(() => clearSession(storage)).not.toThrow();
  });
});
