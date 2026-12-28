// Persistence of the server-issued session, enabling reload/reconnect.

import type { AuthSession } from "./contract/types";
import { expectAuthSession } from "./contract/validate";

/** Storage key for the serialized session. */
export const SESSION_STORAGE_KEY = "symposion.session.v1";

type SessionStorage = Pick<Storage, "getItem" | "setItem" | "removeItem">;

/** Load and validate a saved session; expired or corrupt values are discarded. */
export function loadSession(storage: SessionStorage): AuthSession | null {
  let raw: string | null;
  try {
    raw = storage.getItem(SESSION_STORAGE_KEY);
  } catch {
    return null;
  }
  if (!raw) {
    return null;
  }
  try {
    const session = expectAuthSession(JSON.parse(raw));
    if (session.expires_at) {
      const expiresAt = Date.parse(session.expires_at);
      if (Number.isFinite(expiresAt) && expiresAt <= Date.now()) {
        try {
          storage.removeItem(SESSION_STORAGE_KEY);
        } catch {
          // Ignore storage failures while discarding an expired session.
        }
        return null;
      }
    }
    return session;
  } catch {
    try {
      storage.removeItem(SESSION_STORAGE_KEY);
    } catch {
      // Ignore storage failures while discarding a corrupt session.
    }
    return null;
  }
}

/** Persist a session; storage failures only lose reconnect support. */
export function saveSession(storage: SessionStorage, session: AuthSession): void {
  try {
    storage.setItem(SESSION_STORAGE_KEY, JSON.stringify(session));
  } catch {
    // Private browsing or quota errors should not break the active session.
  }
}

/** Remove the saved session. */
export function clearSession(storage: SessionStorage): void {
  try {
    storage.removeItem(SESSION_STORAGE_KEY);
  } catch {
    // Ignore storage failures while clearing the session.
  }
}
