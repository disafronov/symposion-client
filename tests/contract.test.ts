import { describe, expect, it, vi } from "vitest";
import { ContractClient } from "../src/contract/client";
import { ContractError, requestJson, requestJsonUrl, type FetchLike } from "../src/contract/http";
import type { GameView, TableView } from "../src/contract/types";
import {
  checkProtocol,
  parseContractVersion,
  PINNED_CONTRACT_RELEASE,
} from "../src/contract/version";
import { TelegramAuth } from "../src/integrations/telegram";

function jsonResponse(status: number, data: unknown): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

function headersOf(init: RequestInit | undefined): Record<string, string> {
  return (init?.headers ?? {}) as Record<string, string>;
}

const table: TableView = {
  table_id: "tbl-1",
  status: "open",
  organizer_id: "pt-alice",
  members: [{ participant_id: "pt-alice", role: "organizer" }],
  current_game_id: null,
};

const game: GameView = {
  game_id: "game-1",
  table_id: "tbl-1",
  game_type: "rock_paper_scissors",
  status: "open",
  you: { participant_id: "pt-alice", role: "observer" },
  players: [],
  result: null,
};

describe("protocol compatibility", () => {
  it("pins the contract release this client is tested against", () => {
    expect(PINNED_CONTRACT_RELEASE).toBe("1.0.0");
  });

  it("parses semantic versions", () => {
    expect(parseContractVersion("1.2.3")).toEqual({ major: 1, minor: 2, patch: 3 });
    expect(parseContractVersion("1.2.3-rc.1")).toEqual({ major: 1, minor: 2, patch: 3 });
    expect(parseContractVersion("01.2.3")).toBeNull();
    expect(parseContractVersion("1.2")).toBeNull();
    expect(parseContractVersion(1)).toBeNull();
  });

  it("accepts compatible wire versions and rejects mismatches or invalid versions", () => {
    const base = { wire_version: 1, contract_version: "1.9.0", game_types: ["rock_paper_scissors"] };
    expect(checkProtocol(base, 1)).toMatchObject({ compatible: true });
    const wrongWire = checkProtocol({ ...base, wire_version: 2 }, 1);
    expect(wrongWire.compatible).toBe(false);
    expect(wrongWire.message).toContain("requires wire protocol version 1");
    const invalidContract = checkProtocol({ ...base, contract_version: "next" }, 1);
    expect(invalidContract.compatible).toBe(false);
    expect(invalidContract.message).toContain("unrecognized contract version");
  });
});

describe("ContractClient", () => {
  it("uses the documented v1 paths, headers and bodies", async () => {
    const calls: Array<{ url: string; method: string; headers: Record<string, string>; body?: string }> = [];
    const fetchImpl: FetchLike = async (url, init) => {
      calls.push({
        url,
        method: init?.method ?? "GET",
        headers: headersOf(init),
        body: init?.body as string | undefined,
      });
      if (url.endsWith("/v1/protocol")) {
        return jsonResponse(200, {
          wire_version: 1,
          contract_version: "1.0.0",
          game_types: ["rock_paper_scissors"],
        });
      }
      if (url.endsWith("/v1/tables") && init?.method === "POST") {
        return jsonResponse(201, table);
      }
      if (url.endsWith("/v1/tables/tbl-1")) {
        return jsonResponse(200, table);
      }
      if (url.endsWith("/v1/tables/tbl-1/invitations") && init?.method === "POST") {
        return jsonResponse(201, {
          invitation_id: "inv-1",
          table_id: "tbl-1",
          token: "invite-token-1",
        });
      }
      if (url.endsWith("/v1/tables/tbl-1/invitations")) {
        return jsonResponse(200, {
          invitations: [{ invitation_id: "inv-1", table_id: "tbl-1", token: "invite-token-1" }],
        });
      }
      if (url.endsWith("/v1/invitations/accept")) {
        return jsonResponse(200, table);
      }
      if (url.endsWith("/v1/tables/tbl-1/games") && init?.method === "POST") {
        return jsonResponse(201, game);
      }
      if (url.endsWith("/v1/tables/tbl-1/games")) {
        return jsonResponse(200, {
          games: [
            { game_id: "game-1", game_type: "rock_paper_scissors", status: "open", player_ids: [] },
          ],
        });
      }
      if (url.endsWith("/v1/tables/tbl-1/games/game-1")) {
        return jsonResponse(200, game);
      }
      if (url.endsWith("/v1/tables/tbl-1/games/game-1/players")) {
        return jsonResponse(200, game);
      }
      if (url.endsWith("/v1/tables/tbl-1/games/game-1/start")) {
        return jsonResponse(200, game);
      }
      if (url.endsWith("/v1/tables/tbl-1/games/game-1/actions")) {
        return jsonResponse(200, game);
      }
      return jsonResponse(404, { error: { code: "not_found", message: "missing" } });
    };

    const client = new ContractClient("https://server.test/", fetchImpl);
    client.setToken("secret");
    expect((await client.protocol()).wire_version).toBe(1);
    expect((await client.createTable()).table_id).toBe("tbl-1");
    expect((await client.getTable("tbl-1")).table_id).toBe("tbl-1");
    expect((await client.listInvitations("tbl-1")).invitations).toHaveLength(1);
    expect((await client.createInvitation("tbl-1")).token).toBe("invite-token-1");
    expect((await client.acceptInvitation("invite-token-1")).table_id).toBe("tbl-1");
    expect((await client.listGames("tbl-1"))[0]?.game_id).toBe("game-1");
    expect((await client.getGame("tbl-1", "game-1")).game_id).toBe("game-1");
    expect((await client.createGame("tbl-1", "rock_paper_scissors")).game_id).toBe("game-1");
    expect((await client.joinGame("tbl-1", "game-1")).game_id).toBe("game-1");
    expect((await client.startGame("tbl-1", "game-1")).game_id).toBe("game-1");
    expect((await client.submitChoice("tbl-1", "game-1", "rock")).game_id).toBe("game-1");

    expect(calls.map((call) => `${call.method} ${call.url}`)).toEqual([
      "GET https://server.test/v1/protocol",
      "POST https://server.test/v1/tables",
      "GET https://server.test/v1/tables/tbl-1",
      "GET https://server.test/v1/tables/tbl-1/invitations",
      "POST https://server.test/v1/tables/tbl-1/invitations",
      "POST https://server.test/v1/invitations/accept",
      "GET https://server.test/v1/tables/tbl-1/games",
      "GET https://server.test/v1/tables/tbl-1/games/game-1",
      "POST https://server.test/v1/tables/tbl-1/games",
      "POST https://server.test/v1/tables/tbl-1/games/game-1/players",
      "POST https://server.test/v1/tables/tbl-1/games/game-1/start",
      "POST https://server.test/v1/tables/tbl-1/games/game-1/actions",
    ]);
    expect(calls[0]!.headers).toEqual({ Accept: "application/json" });
    for (const call of calls.slice(1)) {
      expect(call.headers.Authorization).toBe("Bearer secret");
      expect(call.headers["Content-Type"]).toBe(
        call.method === "POST" && call.body !== undefined ? "application/json" : undefined,
      );
    }
    expect(calls[8]!.body).toBe(JSON.stringify({ game_type: "rock_paper_scissors" }));
    expect(calls[5]!.body).toBe(JSON.stringify({ token: "invite-token-1" }));
    expect(calls[11]!.body).toBe(JSON.stringify({ action: "choose", choice: "rock" }));
    for (const index of [1, 4, 9, 10]) {
      expect(calls[index]!.body).toBeUndefined();
    }
  });

  it("encodes path identifiers and tokens", async () => {
    const urls: string[] = [];
    const fetchImpl: FetchLike = async (url) => {
      urls.push(url);
      if (url.includes("/games/")) {
        return jsonResponse(200, { ...game, table_id: "a/b", game_id: "g/1" });
      }
      return jsonResponse(200, {
        ...table,
        table_id: "a/b",
        current_game_id: null,
      });
    };
    const client = new ContractClient("https://server.test", fetchImpl);
    await client.getTable("a/b");
    await client.getGame("a/b", "g/1");
    expect(urls[0]).toBe("https://server.test/v1/tables/a%2Fb");
    expect(urls[1]).toBe("https://server.test/v1/tables/a%2Fb/games/g%2F1");
  });

  it("preserves contract error envelopes, conflict reasons and HTTP failures", async () => {
    const fetchImpl: FetchLike = async (url) => {
      if (url.endsWith("/conflict")) {
        return jsonResponse(409, {
          error: {
            code: "conflict",
            message: "The player already submitted a different choice.",
            details: { reason: "choice_locked" },
          },
        });
      }
      if (url.endsWith("/unauthorized")) {
        return jsonResponse(401, { error: { code: "unauthenticated", message: "expired" } });
      }
      if (url.endsWith("/gateway")) {
        return new Response("bad gateway", { status: 502 });
      }
      if (url.endsWith("/empty")) {
        return new Response("", { status: 200 });
      }
      return jsonResponse(500, { error: { code: "internal_error", message: "boom" } });
    };

    await expect(
      requestJson("https://server.test", "/conflict", { fetchImpl }),
    ).rejects.toMatchObject({
      name: "ContractError",
      status: 409,
      code: "conflict",
      reason: "choice_locked",
      message: "The player already submitted a different choice.",
    });
    await expect(
      requestJson("https://server.test", "/unauthorized", { fetchImpl }),
    ).rejects.toMatchObject({ status: 401, code: "unauthenticated" });
    await expect(requestJson("https://server.test", "/gateway", { fetchImpl })).rejects.toMatchObject({
      status: 502,
      code: "http_error",
    });
    await expect(requestJson("https://server.test", "/empty", { fetchImpl })).resolves.toBeUndefined();
  });

  it("maps transport failures to network_error", async () => {
    const fetchImpl: FetchLike = async () => {
      throw new Error("connection refused");
    };
    await expect(requestJsonUrl("https://server.test/v1/protocol", { fetchImpl })).rejects.toMatchObject({
      status: 0,
      code: "network_error",
    });
  });

  it("rejects malformed response shapes and ignores unknown fields", async () => {
    const badFetch: FetchLike = async () => jsonResponse(200, { wire_version: 1, contract_version: "1.0.0" });
    const client = new ContractClient("https://server.test", badFetch);
    await expect(client.protocol()).rejects.toMatchObject({ code: "invalid_response" });

    const extraFetch: FetchLike = async () =>
      jsonResponse(200, {
        ...table,
        unexpected: { future: true },
        members: [{ ...table.members[0], nickname: "ignored" }],
      });
    const tolerant = new ContractClient("https://server.test", extraFetch);
    expect((await tolerant.getTable("tbl-1")).table_id).toBe("tbl-1");
    expect(new ContractError(1, "x", "y")).toBeInstanceOf(Error);
  });
});

describe("TelegramAuth", () => {
  const user = { id: "pt-alice", display_name: "Alice", username: "alice" };

  it("posts raw init data to the configured integration endpoint", async () => {
    const fetchMock = vi.fn(async () =>
      jsonResponse(200, {
        access_token: "token-alice",
        token_type: "Bearer",
        expires_at: null,
        user,
      }),
    );
    const auth = new TelegramAuth(
      "https://server.test/",
      "/api/v1/auth/telegram",
      fetchMock as unknown as FetchLike,
    );
    const session = await auth.authenticate("  query_id=1&hash=abc  ");
    expect(session.user).toEqual(user);
    const call = fetchMock.mock.calls[0] as unknown as [string, RequestInit];
    expect(call[0]).toBe("https://server.test/api/v1/auth/telegram");
    expect(call[1].method).toBe("POST");
    expect(JSON.parse(call[1].body as string)).toEqual({ init_data: "query_id=1&hash=abc" });
  });

  it("supports a deployment-specific auth path", async () => {
    const fetchMock = vi.fn(async () =>
      jsonResponse(200, { access_token: "token", token_type: "Bearer", user }),
    );
    const auth = new TelegramAuth(
      "https://server.test",
      "/v1/auth/telegram",
      fetchMock as unknown as FetchLike,
    );
    await auth.authenticate("init");
    const call = fetchMock.mock.calls[0] as unknown as [string, RequestInit];
    expect(call[0]).toBe("https://server.test/v1/auth/telegram");
  });

  it("rejects missing init data without a request", async () => {
    const fetchMock = vi.fn();
    const auth = new TelegramAuth("https://server.test", "/api/v1/auth/telegram", fetchMock as unknown as FetchLike);
    await expect(auth.authenticate("   ")).rejects.toMatchObject({ code: "invalid_request" });
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it("rejects an invalid auth response", async () => {
    const fetchImpl: FetchLike = async () =>
      jsonResponse(200, { access_token: "token", token_type: "Custom", user });
    const auth = new TelegramAuth("https://server.test", "/api/v1/auth/telegram", fetchImpl);
    await expect(auth.authenticate("init")).rejects.toMatchObject({ code: "invalid_response" });
  });
});
