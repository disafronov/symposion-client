// Minimal JSON-over-HTTP transport shared by the domain client and the
// deployment-specific Telegram integration adapter.

/** Fetch-compatible function accepted for dependency injection in tests. */
export type FetchLike = (input: string, init?: RequestInit) => Promise<Response>;

/** Error carrying the contract error code, HTTP status and conflict reason. */
export class ContractError extends Error {
  readonly status: number;
  readonly code: string;
  readonly reason: string | null;

  constructor(
    status: number,
    code: string,
    message: string,
    options?: { cause?: unknown; reason?: string | null },
  ) {
    super(message, { cause: options?.cause });
    this.name = "ContractError";
    this.status = status;
    this.code = code;
    this.reason = options?.reason ?? null;
  }
}

export interface RequestOptions {
  method?: "GET" | "POST";
  body?: unknown;
  token?: string | null;
  fetchImpl?: FetchLike;
}

function defaultFetch(input: string, init?: RequestInit): Promise<Response> {
  return globalThis.fetch(input, init);
}

/** Build an absolute endpoint under the configured server and `/v1` path. */
export function protocolUrl(baseUrl: string, path: string): string {
  return `${baseUrl.replace(/\/+$/, "")}/v1${path}`;
}

function readErrorEnvelope(
  data: unknown,
): { code: string; message: string; reason: string | null } | null {
  if (!data || typeof data !== "object") {
    return null;
  }
  const error = (data as { error?: unknown }).error;
  if (!error || typeof error !== "object") {
    return null;
  }
  const code = (error as { code?: unknown }).code;
  const message = (error as { message?: unknown }).message;
  if (typeof code !== "string" || typeof message !== "string" || code === "" || message === "") {
    return null;
  }
  const details = (error as { details?: unknown }).details;
  const reason =
    details && typeof details === "object" && typeof (details as { reason?: unknown }).reason === "string"
      ? (details as { reason: string }).reason
      : null;
  return { code, message, reason };
}

/** Perform one JSON request against an explicit URL. */
export async function requestJsonUrl<T>(
  url: string,
  options: RequestOptions = {},
): Promise<T> {
  const { method = "GET", body, token, fetchImpl = defaultFetch } = options;

  const headers: Record<string, string> = { Accept: "application/json" };
  if (body !== undefined) {
    headers["Content-Type"] = "application/json";
  }
  if (token) {
    headers.Authorization = `Bearer ${token}`;
  }

  let response: Response;
  try {
    response = await fetchImpl(url, {
      method,
      headers,
      body: body === undefined ? undefined : JSON.stringify(body),
    });
  } catch (cause) {
    throw new ContractError(0, "network_error", "Unable to reach the Symposion server.", { cause });
  }

  let text = "";
  try {
    text = await response.text();
  } catch {
    text = "";
  }

  let data: unknown = null;
  if (text.trim() !== "") {
    try {
      data = JSON.parse(text);
    } catch {
      data = null;
    }
  }

  if (!response.ok) {
    const envelope = readErrorEnvelope(data);
    const fallbackCode = response.status === 401 ? "unauthenticated" : "http_error";
    throw new ContractError(
      response.status,
      envelope?.code ?? fallbackCode,
      envelope?.message ?? `Server returned HTTP ${response.status}.`,
      { reason: envelope?.reason ?? null },
    );
  }

  if (data === null) {
    if (text.trim() === "") {
      return undefined as T;
    }
    throw new ContractError(response.status, "invalid_response", "The server returned a non-JSON response.");
  }

  return data as T;
}

/** Perform one JSON request against a `/v1` protocol path. */
export function requestJson<T>(
  baseUrl: string,
  path: string,
  options: RequestOptions = {},
): Promise<T> {
  return requestJsonUrl<T>(protocolUrl(baseUrl, path), options);
}
