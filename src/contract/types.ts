// Types of the Symposion wire protocol version 1 (contract release 1.0.0).
// Only fields this client consumes are modelled; unknown fields are ignored.

/** Permanent reference game type defined by the contract. */
export const RPS_GAME_TYPE = "rock_paper_scissors";

/** Choices exposed by the rock-paper-scissors reference game. */
export const RPS_CHOICES = ["rock", "paper", "scissors"] as const;

export interface ProtocolInfo {
  wire_version: number;
  contract_version: string;
  game_types: string[];
}

export interface User {
  id: string;
  display_name: string;
  username?: string | null;
}

/** Deployment-specific identity exchange result; not part of the wire contract. */
export interface AuthSession {
  access_token: string;
  token_type: string;
  expires_at?: string | null;
  user: User;
}

export type TableStatus = "open" | "closed";

export interface TableMember {
  participant_id: string;
  role: "organizer" | "member";
}

export interface TableView {
  table_id: string;
  status: TableStatus;
  organizer_id: string;
  members: TableMember[];
  current_game_id: string | null;
}

export interface Invitation {
  invitation_id: string;
  table_id: string;
  token: string;
}

export interface InvitationList {
  invitations: Invitation[];
}

export type GameStatus = "open" | "active" | "resolved" | "cancelled";

export type GameRole = "player" | "observer";

export type GameOutcome = "win" | "loss" | "draw";

export interface PlayerView {
  participant_id: string;
  submitted: boolean;
  choice: string | null;
}

export interface YouView {
  participant_id: string;
  role: GameRole;
}

export interface ResultView {
  winner_participant_id: string | null;
  your_outcome: GameOutcome | null;
}

export interface GameView {
  game_id: string;
  table_id: string;
  game_type: string;
  status: GameStatus;
  you: YouView;
  players: PlayerView[];
  result: ResultView | null;
}

export interface GameSummary {
  game_id: string;
  game_type: string;
  status: GameStatus;
  player_ids: string[];
}

export interface GameList {
  games: GameSummary[];
}
