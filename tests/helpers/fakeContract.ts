// In-memory `/v1` contract server used by the client tests. It mirrors the
// published Symposion wire protocol (wire_version 1, contract 1.0.0) and the
// deployment-specific Telegram exchange endpoint.

import type { FetchLike } from "../../src/contract/http";
import type {
  AuthSession,
  GameOutcome,
  GameSummary,
  GameView,
  Invitation,
  PlayerView,
  TableView,
} from "../../src/contract/types";

interface FakeUser {
  id: string;
  display_name: string;
  initData: string;
}

interface FakeInvitation extends Invitation {
  revoked: boolean;
}

interface FakeTable {
  table_id: string;
  status: "open" | "closed";
  organizer_id: string;
  memberIds: string[];
  invitations: FakeInvitation[];
  issuedInvitations: FakeInvitation[];
  games: FakeGame[];
}

interface FakeGame {
  game_id: string;
  table_id: string;
  game_type: string;
  status: GameView["status"];
  playerIds: string[];
  choices: Map<string, string>;
}

export interface FakeContractOptions {
  wireVersion?: number;
  contractVersion?: string;
  gameTypes?: string[];
  users?: FakeUser[];
}

const DEFAULT_USERS: FakeUser[] = [
  { id: "pt-alice", display_name: "Alice", initData: "init-alice" },
  { id: "pt-bob", display_name: "Bob", initData: "init-bob" },
];

const RPS_CHOICES = ["rock", "paper", "scissors"];

function jsonResponse(status: number, data: unknown): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

function errorResponse(
  status: number,
  code: string,
  message: string,
  reason?: string,
): Response {
  const error: Record<string, unknown> = { code, message };
  if (reason) {
    error.details = { reason };
  }
  return jsonResponse(status, { error });
}

function headerValue(headers: HeadersInit | undefined, name: string): string | null {
  if (!headers) {
    return null;
  }
  const wanted = name.toLowerCase();
  if (headers instanceof Headers) {
    return headers.get(name);
  }
  if (Array.isArray(headers)) {
    const entry = headers.find(([key]) => key.toLowerCase() === wanted);
    return entry?.[1] ?? null;
  }
  for (const [key, value] of Object.entries(headers)) {
    if (key.toLowerCase() === wanted) {
      return value;
    }
  }
  return null;
}

function parseBody(init?: RequestInit): Record<string, unknown> {
  if (!init?.body || typeof init.body !== "string") {
    return {};
  }
  return JSON.parse(init.body) as Record<string, unknown>;
}

function beats(a: string, b: string): boolean {
  return (
    (a === "rock" && b === "scissors") ||
    (a === "paper" && b === "rock") ||
    (a === "scissors" && b === "paper")
  );
}

export class FakeContract {
  readonly requests: Array<{ method: string; path: string; authorization: string | null }> = [];
  private readonly users: FakeUser[];
  private readonly wireVersion: number;
  private readonly contractVersion: string;
  private readonly gameTypes: string[];
  private readonly tables = new Map<string, FakeTable>();
  private readonly tokensByValue = new Map<string, FakeInvitation>();
  private tableCounter = 0;
  private gameCounter = 0;
  private invitationCounter = 0;

  constructor(options: FakeContractOptions = {}) {
    this.users = options.users ?? DEFAULT_USERS;
    this.wireVersion = options.wireVersion ?? 1;
    this.contractVersion = options.contractVersion ?? "1.0.0";
    this.gameTypes = options.gameTypes ?? ["rock_paper_scissors"];
  }

  readonly fetch: FetchLike = async (input, init) => {
    const method = (init?.method ?? "GET").toUpperCase();
    const url = new URL(input, "https://server.test");
    const authorization = headerValue(init?.headers, "Authorization");
    this.requests.push({ method, path: url.pathname, authorization });

    const segments = url.pathname
      .split("/")
      .filter((segment) => segment !== "")
      .map((segment) => {
        try {
          return decodeURIComponent(segment);
        } catch {
          return segment;
        }
      });
    const body = parseBody(init);

    // Public protocol discovery.
    if (method === "GET" && segments.join("/") === "v1/protocol") {
      return jsonResponse(200, {
        wire_version: this.wireVersion,
        contract_version: this.contractVersion,
        game_types: this.gameTypes,
      });
    }

    // Deployment-specific Telegram credential exchange (outside /v1).
    if (method === "POST" && url.pathname === "/api/v1/auth/telegram") {
      const initData = typeof body.init_data === "string" ? body.init_data : "";
      const user = this.users.find((candidate) => candidate.initData === initData);
      if (!user) {
        return errorResponse(401, "unauthorized", "Invalid Telegram init data.");
      }
      return jsonResponse(200, this.sessionFor(user.id));
    }

    if (segments[0] !== "v1") {
      return errorResponse(404, "not_found", "Unknown endpoint.");
    }
    const path = segments.slice(1);

    const token = authorization?.startsWith("Bearer ") ? authorization.slice(7) : null;
    const userId = token ? this.userIdForToken(token) : null;
    if (!userId) {
      return errorResponse(401, "unauthenticated", "A valid bearer token is required.");
    }

    // POST /v1/tables
    if (method === "POST" && path.length === 1 && path[0] === "tables") {
      this.tableCounter += 1;
      const table: FakeTable = {
        table_id: `tbl-${this.tableCounter}`,
        status: "open",
        organizer_id: userId,
        memberIds: [userId],
        invitations: [],
        issuedInvitations: [],
        games: [],
      };
      this.tables.set(table.table_id, table);
      return jsonResponse(201, this.tableView(table));
    }

    if (path[0] === "tables" && path[1]) {
      const table = this.tables.get(path[1]);
      if (!table) {
        return errorResponse(404, "not_found", "No matching resource was found.");
      }

      // GET /v1/tables/{id}
      if (method === "GET" && path.length === 2) {
        if (!table.memberIds.includes(userId)) {
          return errorResponse(403, "not_a_member", "Requester is not a member of this table.");
        }
        return jsonResponse(200, this.tableView(table));
      }

      // POST /v1/tables/{id}/close
      if (method === "POST" && path.length === 3 && path[2] === "close") {
        if (table.organizer_id !== userId) {
          return errorResponse(403, "not_organizer", "Only the table organizer may perform this operation.");
        }
        table.status = "closed";
        for (const invitation of table.invitations) {
          invitation.revoked = true;
        }
        table.invitations = [];
        for (const game of table.games) {
          if (game.status === "open" || game.status === "active") {
            game.status = "cancelled";
          }
        }
        return jsonResponse(200, this.tableView(table));
      }

      // /v1/tables/{id}/invitations
      if (path.length === 3 && path[2] === "invitations") {
        if (table.organizer_id !== userId) {
          return errorResponse(403, "not_organizer", "Only the table organizer may perform this operation.");
        }
        if (method === "GET") {
          return jsonResponse(200, {
            invitations: table.invitations.map((invitation) => ({
              invitation_id: invitation.invitation_id,
              table_id: invitation.table_id,
              token: invitation.token,
            })),
          });
        }
        if (method === "POST") {
          if (table.status === "closed") {
            return errorResponse(409, "conflict", "The table is closed.", "table_closed");
          }
          this.invitationCounter += 1;
          const invitation: FakeInvitation = {
            invitation_id: `inv-${this.invitationCounter}`,
            table_id: table.table_id,
            token: `invite-token-${this.invitationCounter}`,
            revoked: false,
          };
          table.invitations.push(invitation);
          table.issuedInvitations.push(invitation);
          this.tokensByValue.set(invitation.token, invitation);
          return jsonResponse(201, {
            invitation_id: invitation.invitation_id,
            table_id: invitation.table_id,
            token: invitation.token,
          });
        }
      }

      // /v1/tables/{id}/games
      if (path.length === 3 && path[2] === "games") {
        if (!table.memberIds.includes(userId)) {
          return errorResponse(403, "not_a_member", "Requester is not a member of this table.");
        }
        if (method === "GET") {
          return jsonResponse(200, {
            games: table.games.map((game) => this.gameSummary(game)),
          });
        }
        if (method === "POST") {
          if (table.organizer_id !== userId) {
            return errorResponse(403, "not_organizer", "Only the table organizer may perform this operation.");
          }
          if (table.status === "closed") {
            return errorResponse(409, "conflict", "The table is closed.", "table_closed");
          }
          const gameType = typeof body.game_type === "string" ? body.game_type : "";
          if (!this.gameTypes.includes(gameType)) {
            return errorResponse(400, "invalid_request", "The requested game type is not supported.");
          }
          if (table.games.some((game) => game.status === "open" || game.status === "active")) {
            return errorResponse(409, "conflict", "A game is already open or active at this table.", "game_in_progress");
          }
          this.gameCounter += 1;
          const game: FakeGame = {
            game_id: `game-${this.gameCounter}`,
            table_id: table.table_id,
            game_type: gameType,
            status: "open",
            playerIds: [],
            choices: new Map(),
          };
          table.games.push(game);
          return jsonResponse(201, this.gameView(game, userId));
        }
      }

      // /v1/tables/{id}/games/{gid}...
      if (path.length >= 4 && path[2] === "games" && path[3]) {
        if (!table.memberIds.includes(userId)) {
          return errorResponse(403, "not_a_member", "Requester is not a member of this table.");
        }
        const game = table.games.find((candidate) => candidate.game_id === path[3]);
        if (!game) {
          return errorResponse(404, "not_found", "No matching resource was found.");
        }

        if (method === "GET" && path.length === 4) {
          return jsonResponse(200, this.gameView(game, userId));
        }

        if (method === "POST" && path.length === 5 && path[4] === "players") {
          if (game.status !== "open") {
            return errorResponse(409, "conflict", "The game status does not allow this operation.", "game_state_invalid");
          }
          if (!game.playerIds.includes(userId)) {
            if (game.playerIds.length >= 2) {
              return errorResponse(409, "conflict", "The game has no available player slot.", "game_full");
            }
            game.playerIds.push(userId);
          }
          return jsonResponse(200, this.gameView(game, userId));
        }

        if (method === "POST" && path.length === 5 && path[4] === "start") {
          if (table.organizer_id !== userId) {
            return errorResponse(403, "not_organizer", "Only the table organizer may perform this operation.");
          }
          if (game.status !== "open") {
            return errorResponse(409, "conflict", "The game status does not allow this operation.", "game_state_invalid");
          }
          if (game.playerIds.length < 2) {
            return errorResponse(409, "conflict", "The game does not have enough players.", "not_enough_players");
          }
          game.status = "active";
          return jsonResponse(200, this.gameView(game, userId));
        }

        if (method === "POST" && path.length === 5 && path[4] === "cancel") {
          if (table.organizer_id !== userId) {
            return errorResponse(403, "not_organizer", "Only the table organizer may perform this operation.");
          }
          if (game.status !== "open" && game.status !== "active") {
            return errorResponse(409, "conflict", "The game status does not allow this operation.", "game_state_invalid");
          }
          game.status = "cancelled";
          return jsonResponse(200, this.gameView(game, userId));
        }

        if (method === "POST" && path.length === 5 && path[4] === "actions") {
          if (!game.playerIds.includes(userId)) {
            return errorResponse(403, "not_a_player", "Requester is not a player in this game.");
          }
          const action = body.action;
          const choice = body.choice;
          if (action !== "choose" || typeof choice !== "string" || !RPS_CHOICES.includes(choice)) {
            return errorResponse(400, "invalid_request", "The request body does not satisfy the schema.");
          }
          if (game.status !== "active") {
            return errorResponse(409, "conflict", "The game status does not allow this operation.", "game_state_invalid");
          }
          const previous = game.choices.get(userId);
          if (previous !== undefined) {
            if (previous !== choice) {
              return errorResponse(409, "conflict", "The player already submitted a different choice.", "choice_locked");
            }
            return jsonResponse(200, this.gameView(game, userId));
          }
          game.choices.set(userId, choice);
          if (game.playerIds.length === 2 && game.playerIds.every((id) => game.choices.has(id))) {
            game.status = "resolved";
          }
          return jsonResponse(200, this.gameView(game, userId));
        }
      }
    }

    // POST /v1/invitations/accept
    if (method === "POST" && path.length === 2 && path[0] === "invitations" && path[1] === "accept") {
      const tokenValue = typeof body.token === "string" ? body.token : "";
      const invitation = tokenValue ? this.tokensByValue.get(tokenValue) : undefined;
      if (!invitation) {
        return errorResponse(404, "not_found", "No matching resource was found.");
      }
      const table = this.tables.get(invitation.table_id);
      if (!table) {
        return errorResponse(404, "not_found", "No matching resource was found.");
      }
      if (table.status === "closed") {
        return errorResponse(409, "conflict", "The table is closed.", "table_closed");
      }
      if (invitation.revoked) {
        return errorResponse(404, "not_found", "No matching resource was found.");
      }
      if (!table.memberIds.includes(userId)) {
        table.memberIds.push(userId);
      }
      return jsonResponse(200, this.tableView(table));
    }

    return errorResponse(404, "not_found", "Unknown endpoint.");
  };

  /** Return a deterministic session for one of the fake users. */
  sessionFor(userId: string): AuthSession {
    const user = this.user(userId);
    return {
      access_token: this.tokenFor(userId),
      token_type: "Bearer",
      expires_at: "2099-01-01T00:00:00Z",
      user: { id: user.id, display_name: user.display_name, username: null },
    };
  }

  tokenFor(userId: string): string {
    return `token-${userId}`;
  }

  /** Change the display name of a user to exercise escaping. */
  renameUser(userId: string, displayName: string): void {
    this.user(userId).display_name = displayName;
  }

  /** Create an invitation directly for test setup. */
  createInvitation(tableId: string, actorId: string): Invitation {
    const table = this.tables.get(tableId);
    if (!table || table.organizer_id !== actorId) {
      throw new Error("FakeContract: cannot create invitation for table");
    }
    this.invitationCounter += 1;
    const invitation: FakeInvitation = {
      invitation_id: `inv-${this.invitationCounter}`,
      table_id: table.table_id,
      token: `invite-token-${this.invitationCounter}`,
      revoked: false,
    };
    table.invitations.push(invitation);
    table.issuedInvitations.push(invitation);
    this.tokensByValue.set(invitation.token, invitation);
    return invitation;
  }

  tableIdAt(index: number): string {
    return `tbl-${index}`;
  }

  gameCount(): number {
    return this.gameCounter;
  }

  private userIdForToken(token: string): string | null {
    if (!token.startsWith("token-")) {
      return null;
    }
    const userId = token.slice("token-".length);
    return this.users.some((candidate) => candidate.id === userId) ? userId : null;
  }

  private user(userId: string): FakeUser {
    const user = this.users.find((candidate) => candidate.id === userId);
    if (!user) {
      throw new Error(`Unknown fake user: ${userId}`);
    }
    return user;
  }

  private tableView(table: FakeTable): TableView {
    const current = table.games.find((game) => game.status === "open" || game.status === "active");
    return {
      table_id: table.table_id,
      status: table.status,
      organizer_id: table.organizer_id,
      members: table.memberIds.map((participantId) => ({
        participant_id: participantId,
        role: participantId === table.organizer_id ? "organizer" : "member",
      })),
      current_game_id: current ? current.game_id : null,
    };
  }

  private gameSummary(game: FakeGame): GameSummary {
    return {
      game_id: game.game_id,
      game_type: game.game_type,
      status: game.status,
      player_ids: [...game.playerIds],
    };
  }

  private gameView(game: FakeGame, viewerId: string): GameView {
    const isPlayer = game.playerIds.includes(viewerId);
    const players: PlayerView[] = game.playerIds.map((participantId) => {
      const submitted = game.choices.has(participantId);
      let choice: string | null = null;
      if (game.status === "resolved") {
        choice = game.choices.get(participantId) ?? null;
      } else if (
        (game.status === "active" || game.status === "cancelled") &&
        participantId === viewerId &&
        submitted
      ) {
        choice = game.choices.get(participantId) ?? null;
      }
      return { participant_id: participantId, submitted, choice };
    });

    let result: GameView["result"] = null;
    if (game.status === "resolved") {
      const entries = game.playerIds.map((id) => [id, game.choices.get(id)] as const);
      const [first, second] = entries;
      let winner: string | null = null;
      if (first && second && first[1] && second[1] && first[1] !== second[1]) {
        winner = beats(first[1], second[1]) ? first[0] : second[0];
      }
      let yourOutcome: GameOutcome | null = null;
      if (isPlayer) {
        yourOutcome = winner === null ? "draw" : winner === viewerId ? "win" : "loss";
      }
      result = { winner_participant_id: winner, your_outcome: yourOutcome };
    }

    return {
      game_id: game.game_id,
      table_id: game.table_id,
      game_type: game.game_type,
      status: game.status,
      you: { participant_id: viewerId, role: isPlayer ? "player" : "observer" },
      players,
      result,
    };
  }
}

/** Small helper for multi-user scenarios in tests. */
export async function apiCall(
  fake: FakeContract,
  token: string | null,
  method: "GET" | "POST" | "DELETE",
  path: string,
  body?: unknown,
): Promise<{ status: number; data: unknown }> {
  const headers: Record<string, string> = {};
  if (token) {
    headers.Authorization = `Bearer ${token}`;
  }
  if (body !== undefined) {
    headers["Content-Type"] = "application/json";
  }
  const response = await fake.fetch(`https://server.test${path}`, {
    method,
    headers,
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const text = await response.text();
  return { status: response.status, data: text ? JSON.parse(text) : null };
}
