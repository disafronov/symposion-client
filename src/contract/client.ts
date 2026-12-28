// Domain client for the Symposion /v1 wire protocol. It never knows about
// Telegram: identity integration supplies the bearer token separately.

import { requestJson, type FetchLike, type RequestOptions } from "./http";
import type {
  GameSummary,
  GameView,
  Invitation,
  InvitationList,
  ProtocolInfo,
  TableView,
} from "./types";
import {
  expectGameList,
  expectGameView,
  expectInvitation,
  expectInvitationList,
  expectProtocolInfo,
  expectTableView,
} from "./validate";

function defaultFetch(input: string, init?: RequestInit): Promise<Response> {
  return globalThis.fetch(input, init);
}

/**
 * Thin bearer-authenticated client for the Symposion `/v1` contract.
 *
 * Endpoints and payloads follow symposion-contract wire protocol version 1.
 * Unknown response fields are ignored by the validators, and no game outcome
 * is evaluated locally.
 */
export class ContractClient {
  private token: string | null = null;

  constructor(
    private readonly serverUrl: string,
    private readonly fetchImpl: FetchLike = defaultFetch,
  ) {}

  /** Set or clear the bearer token used for protected requests. */
  setToken(token: string | null): void {
    this.token = token;
  }

  /** Fetch the public protocol advertisement for compatibility checks. */
  async protocol(): Promise<ProtocolInfo> {
    const data = await requestJson<unknown>(this.serverUrl, "/protocol", {
      fetchImpl: this.fetchImpl,
    });
    return expectProtocolInfo(data);
  }

  /** Create an open table; the caller becomes organizer and first member. */
  async createTable(): Promise<TableView> {
    const data = await this.request<unknown>("/tables", { method: "POST" });
    return expectTableView(data);
  }

  /** Read the table view for a member. */
  async getTable(tableId: string): Promise<TableView> {
    const data = await this.request<unknown>(`/tables/${encodeURIComponent(tableId)}`);
    return expectTableView(data);
  }

  /** List active invitations (organizer only). */
  async listInvitations(tableId: string): Promise<InvitationList> {
    const data = await this.request<unknown>(
      `/tables/${encodeURIComponent(tableId)}/invitations`,
    );
    return expectInvitationList(data);
  }

  /** Create a reusable invitation token (organizer only). */
  async createInvitation(tableId: string): Promise<Invitation> {
    const data = await this.request<unknown>(
      `/tables/${encodeURIComponent(tableId)}/invitations`,
      { method: "POST" },
    );
    return expectInvitation(data);
  }

  /** Accept an invitation token and return the joined table view. */
  async acceptInvitation(token: string): Promise<TableView> {
    const data = await this.request<unknown>("/invitations/accept", {
      method: "POST",
      body: { token },
    });
    return expectTableView(data);
  }

  /** List game summaries in creation order. */
  async listGames(tableId: string): Promise<GameSummary[]> {
    const data = await this.request<unknown>(`/tables/${encodeURIComponent(tableId)}/games`);
    return expectGameList(data).games;
  }

  /** Read recipient-specific game state. */
  async getGame(tableId: string, gameId: string): Promise<GameView> {
    const data = await this.request<unknown>(
      `/tables/${encodeURIComponent(tableId)}/games/${encodeURIComponent(gameId)}`,
    );
    return expectGameView(data);
  }

  /** Select and open a game session (organizer only). */
  async createGame(tableId: string, gameType: string): Promise<GameView> {
    const data = await this.request<unknown>(
      `/tables/${encodeURIComponent(tableId)}/games`,
      { method: "POST", body: { game_type: gameType } },
    );
    return expectGameView(data);
  }

  /** Join an open game as a player (member). */
  async joinGame(tableId: string, gameId: string): Promise<GameView> {
    const data = await this.request<unknown>(
      `/tables/${encodeURIComponent(tableId)}/games/${encodeURIComponent(gameId)}/players`,
      { method: "POST" },
    );
    return expectGameView(data);
  }

  /** Start an open game (organizer only). */
  async startGame(tableId: string, gameId: string): Promise<GameView> {
    const data = await this.request<unknown>(
      `/tables/${encodeURIComponent(tableId)}/games/${encodeURIComponent(gameId)}/start`,
      { method: "POST" },
    );
    return expectGameView(data);
  }

  /** Submit a rock-paper-scissors choice as a player. */
  async submitChoice(tableId: string, gameId: string, choice: string): Promise<GameView> {
    const data = await this.request<unknown>(
      `/tables/${encodeURIComponent(tableId)}/games/${encodeURIComponent(gameId)}/actions`,
      { method: "POST", body: { action: "choose", choice } },
    );
    return expectGameView(data);
  }

  private request<T>(
    path: string,
    options: Omit<RequestOptions, "fetchImpl" | "token"> = {},
  ): Promise<T> {
    return requestJson<T>(this.serverUrl, path, {
      ...options,
      token: this.token,
      fetchImpl: this.fetchImpl,
    });
  }
}
