// Path-based routes. Hash fragments are left free for Telegram launch data.

export type Route =
  | { name: "home" }
  | { name: "join"; code: string }
  | { name: "table"; id: string }
  | { name: "not_found" };

function decodeSegment(segment: string): string {
  try {
    return decodeURIComponent(segment);
  } catch {
    return segment;
  }
}

/** Parse a pathname into one of the client routes. */
export function parseRoute(pathname: string): Route {
  const segments = pathname.split("/").filter((segment) => segment !== "").map(decodeSegment);
  if (segments.length === 0) {
    return { name: "home" };
  }
  const first = segments[0];
  const second = segments[1];
  if (first === "join" && segments.length === 2 && second) {
    return { name: "join", code: second };
  }
  if (first === "tables" && segments.length === 2 && second) {
    return { name: "table", id: second };
  }
  return { name: "not_found" };
}

/**
 * Extract an invite code from a bare code or from a pasted invite link.
 * Returns null when the input cannot be an invite code.
 */
export function extractInviteCode(input: string): string | null {
  const trimmed = input.trim();
  if (trimmed === "") {
    return null;
  }

  try {
    const url = new URL(trimmed);
    const route = parseRoute(url.pathname);
    if (route.name === "join") {
      return route.code;
    }
  } catch {
    // Not an absolute URL; fall through to path or bare-code handling.
  }

  const pathMatch = /(?:^|\/)join\/([^/?#]+)\/?$/.exec(trimmed);
  if (pathMatch?.[1]) {
    return decodeSegment(pathMatch[1]);
  }

  if (/[\s/?#]/.test(trimmed)) {
    return null;
  }
  return trimmed;
}
