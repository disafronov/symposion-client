// Runtime configuration injected by the container entrypoint as /config.js.

import { DEFAULT_TELEGRAM_AUTH_PATH } from "./integrations/telegram";
import { DEFAULT_WIRE_VERSION } from "./contract/version";

/** Resolved client configuration. */
export interface AppConfig {
  /** Base URL of the Symposion server without a trailing slash. Empty means same origin. */
  serverUrl: string;
  /** Public URL of this client used to build invite links. Empty means the page origin. */
  publicUrl: string;
  /** Wire protocol major version implemented by this deployment. */
  wireVersion: number;
  /** Deployment-specific Telegram credential exchange path on the server. */
  telegramAuthPath: string;
}

/** Raised when the runtime configuration is malformed. */
export class ConfigError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "ConfigError";
  }
}

const UNSUPPORTED_VALUE = /[\s"'<>\\]/;

function normalizeBase(value: unknown, name: string): string {
  if (value === undefined || value === null) {
    return "";
  }
  if (typeof value !== "string") {
    throw new ConfigError(`${name} must be a string.`);
  }
  const trimmed = value.trim().replace(/\/+$/, "");
  if (UNSUPPORTED_VALUE.test(trimmed)) {
    throw new ConfigError(`${name} contains unsupported characters.`);
  }
  return trimmed;
}

function normalizeAuthPath(value: unknown): string {
  if (value === undefined || value === null || value === "") {
    return DEFAULT_TELEGRAM_AUTH_PATH;
  }
  if (typeof value !== "string") {
    throw new ConfigError("telegramAuthPath must be a string.");
  }
  const trimmed = value.trim();
  if (!trimmed.startsWith("/") || trimmed.startsWith("//") || UNSUPPORTED_VALUE.test(trimmed)) {
    throw new ConfigError("telegramAuthPath must be an absolute path without unsupported characters.");
  }
  return trimmed;
}

/**
 * Read and validate the runtime configuration from the page.
 *
 * The container entrypoint validates the same values before serving them, so
 * this check protects against hand-edited or mistyped deployments.
 */
export function readConfig(win: Pick<Window, "__SYMPOSION_CONFIG__"> = window): AppConfig {
  const raw = win.__SYMPOSION_CONFIG__ ?? {};

  const serverUrl = normalizeBase(raw.serverUrl, "serverUrl");
  const publicUrl = normalizeBase(raw.publicUrl, "publicUrl");

  const wireRaw = raw.wireVersion ?? DEFAULT_WIRE_VERSION;
  const wireVersion = typeof wireRaw === "number" ? wireRaw : Number(wireRaw);
  if (!Number.isInteger(wireVersion) || wireVersion < 1) {
    throw new ConfigError("wireVersion must be a positive integer.");
  }

  return {
    serverUrl,
    publicUrl,
    wireVersion,
    telegramAuthPath: normalizeAuthPath(raw.telegramAuthPath),
  };
}

/** Build the absolute invite link shared or encoded as a QR code. */
export function buildInviteUrl(publicUrl: string, origin: string, token: string): string {
  const base = (publicUrl || origin).replace(/\/+$/, "");
  return `${base}/join/${encodeURIComponent(token)}`;
}
