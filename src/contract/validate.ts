// Runtime validation of wire protocol responses. Unknown fields (and unknown
// error codes / future game types) are ignored as required by the contract.

import { ContractError } from "./http";
import type {
  AuthSession,
  GameList,
  GameOutcome,
  GameRole,
  GameStatus,
  GameSummary,
  GameView,
  Invitation,
  InvitationList,
  PlayerView,
  ProtocolInfo,
  ResultView,
  TableMember,
  TableStatus,
  TableView,
  User,
  YouView,
} from "./types";

type Rec = Record<string, unknown>;

function invalid(what: string): never {
  throw new ContractError(200, "invalid_response", `The server returned an invalid ${what} response.`);
}

function isRecord(value: unknown): value is Rec {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function record(value: unknown, what: string): Rec {
  if (!isRecord(value)) {
    return invalid(what);
  }
  return value;
}

function stringField(rec: Rec, field: string, what: string): string {
  const value = rec[field];
  if (typeof value !== "string") {
    return invalid(what);
  }
  return value;
}

function identifierField(rec: Rec, field: string, what: string): string {
  const value = stringField(rec, field, what);
  if (value === "") {
    return invalid(what);
  }
  return value;
}

function nullableIdentifierField(rec: Rec, field: string, what: string): string | null {
  const value = rec[field];
  if (value === null) {
    return null;
  }
  if (typeof value !== "string" || value === "") {
    return invalid(what);
  }
  return value;
}

function optionalStringField(rec: Rec, field: string, what: string): string | null {
  const value = rec[field];
  if (value === undefined || value === null) {
    return null;
  }
  if (typeof value !== "string") {
    return invalid(what);
  }
  return value;
}

function booleanField(rec: Rec, field: string, what: string): boolean {
  const value = rec[field];
  if (typeof value !== "boolean") {
    return invalid(what);
  }
  return value;
}

function arrayField(rec: Rec, field: string, what: string): unknown[] {
  const value = rec[field];
  if (!Array.isArray(value)) {
    return invalid(what);
  }
  return value;
}

function parseUser(value: unknown, what: string): User {
  const rec = record(value, what);
  const user: User = {
    id: identifierField(rec, "id", what),
    display_name: stringField(rec, "display_name", what),
  };
  if (rec.username !== undefined) {
    user.username = optionalStringField(rec, "username", what);
  }
  return user;
}

/** Validate the deployment-specific Telegram auth exchange response. */
export function expectAuthSession(value: unknown): AuthSession {
  const rec = record(value, "authentication");
  const accessToken = stringField(rec, "access_token", "authentication");
  if (accessToken.trim() === "") {
    return invalid("authentication");
  }
  const tokenType = stringField(rec, "token_type", "authentication");
  if (tokenType.toLowerCase() !== "bearer") {
    return invalid("authentication");
  }
  const session: AuthSession = {
    access_token: accessToken,
    token_type: tokenType,
    user: parseUser(rec.user, "authentication"),
  };
  if (rec.expires_at !== undefined) {
    session.expires_at = optionalStringField(rec, "expires_at", "authentication");
  }
  return session;
}

/** Validate `GET /v1/protocol`. */
export function expectProtocolInfo(value: unknown): ProtocolInfo {
  const rec = record(value, "protocol");
  const wireVersion = rec.wire_version;
  if (typeof wireVersion !== "number" || !Number.isInteger(wireVersion) || wireVersion < 1) {
    return invalid("protocol");
  }
  const contractVersion = stringField(rec, "contract_version", "protocol");
  const gameTypesRaw = arrayField(rec, "game_types", "protocol");
  if (gameTypesRaw.length === 0 || gameTypesRaw.some((item) => typeof item !== "string" || item === "")) {
    return invalid("protocol");
  }
  return {
    wire_version: wireVersion,
    contract_version: contractVersion,
    game_types: gameTypesRaw as string[],
  };
}

function parseTableStatus(value: unknown): TableStatus {
  if (value === "open" || value === "closed") {
    return value;
  }
  return invalid("table");
}

function parseTableMember(raw: unknown): TableMember {
  const rec = record(raw, "table");
  const role = rec.role;
  if (role !== "organizer" && role !== "member") {
    return invalid("table");
  }
  return {
    participant_id: identifierField(rec, "participant_id", "table"),
    role,
  };
}

/** Validate a table view returned directly by table endpoints. */
export function expectTableView(value: unknown): TableView {
  const rec = record(value, "table");
  const membersRaw = arrayField(rec, "members", "table");
  if (membersRaw.length === 0) {
    return invalid("table");
  }
  return {
    table_id: identifierField(rec, "table_id", "table"),
    status: parseTableStatus(rec.status),
    organizer_id: identifierField(rec, "organizer_id", "table"),
    members: membersRaw.map(parseTableMember),
    current_game_id: nullableIdentifierField(rec, "current_game_id", "table"),
  };
}

function parseInvitation(raw: unknown): Invitation {
  const rec = record(raw, "invitation");
  return {
    invitation_id: identifierField(rec, "invitation_id", "invitation"),
    table_id: identifierField(rec, "table_id", "invitation"),
    token: identifierField(rec, "token", "invitation"),
  };
}

/** Validate an invitation resource. */
export function expectInvitation(value: unknown): Invitation {
  return parseInvitation(value);
}

/** Validate `GET /v1/tables/{id}/invitations`. */
export function expectInvitationList(value: unknown): InvitationList {
  const rec = record(value, "invitation list");
  return {
    invitations: arrayField(rec, "invitations", "invitation list").map(parseInvitation),
  };
}

function parseGameStatus(value: unknown): GameStatus {
  if (value === "open" || value === "active" || value === "resolved" || value === "cancelled") {
    return value;
  }
  return invalid("game");
}

function parseGameRole(value: unknown): GameRole {
  if (value === "player" || value === "observer") {
    return value;
  }
  return invalid("game");
}

function parsePlayer(raw: unknown): PlayerView {
  const rec = record(raw, "game");
  return {
    participant_id: identifierField(rec, "participant_id", "game"),
    submitted: booleanField(rec, "submitted", "game"),
    choice: optionalStringField(rec, "choice", "game"),
  };
}

function parseYou(raw: unknown): YouView {
  const rec = record(raw, "game");
  return {
    participant_id: identifierField(rec, "participant_id", "game"),
    role: parseGameRole(rec.role),
  };
}

function parseOutcome(value: unknown): GameOutcome | null {
  if (value === null) {
    return null;
  }
  if (value === "win" || value === "loss" || value === "draw") {
    return value;
  }
  return invalid("game");
}

function parseResult(raw: unknown): ResultView | null {
  if (raw === null) {
    return null;
  }
  const rec = record(raw, "game");
  return {
    winner_participant_id: nullableIdentifierField(rec, "winner_participant_id", "game"),
    your_outcome: parseOutcome(rec.your_outcome),
  };
}

/** Validate a recipient-specific game view returned directly by game endpoints. */
export function expectGameView(value: unknown): GameView {
  const rec = record(value, "game");
  return {
    game_id: identifierField(rec, "game_id", "game"),
    table_id: identifierField(rec, "table_id", "game"),
    game_type: identifierField(rec, "game_type", "game"),
    status: parseGameStatus(rec.status),
    you: parseYou(rec.you),
    players: arrayField(rec, "players", "game").map(parsePlayer),
    result: parseResult(rec.result),
  };
}

function parseGameSummary(raw: unknown): GameSummary {
  const rec = record(raw, "game list");
  const playerIds = arrayField(rec, "player_ids", "game list");
  if (playerIds.some((id) => typeof id !== "string" || id === "")) {
    return invalid("game list");
  }
  return {
    game_id: identifierField(rec, "game_id", "game list"),
    game_type: identifierField(rec, "game_type", "game list"),
    status: parseGameStatus(rec.status),
    player_ids: playerIds as string[],
  };
}

/** Validate `GET /v1/tables/{id}/games`. */
export function expectGameList(value: unknown): GameList {
  const rec = record(value, "game list");
  return {
    games: arrayField(rec, "games", "game list").map(parseGameSummary),
  };
}
