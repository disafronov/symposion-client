// Pure HTML views. The client renders only server-authorized state from the
// `/v1` contract and never derives game outcomes locally.

import { buildInviteUrl, type AppConfig } from "../config";
import {
  RPS_CHOICES,
  RPS_GAME_TYPE,
  type AuthSession,
  type GameOutcome,
  type GameView,
  type PlayerView,
  type ProtocolInfo,
  type TableView,
} from "../contract/types";
import { choiceLabel, escapeAttr, escapeHtml, outcomeLabel } from "./html";

/** Screen state rendered by {@link renderScreen}. */
export type Screen =
  | { kind: "loading" }
  | { kind: "fatal"; title: string; message: string }
  | { kind: "auth"; message?: string }
  | { kind: "home"; notice?: string; busy?: boolean; inviteValue?: string }
  | { kind: "joining"; code: string }
  | { kind: "join-error"; code: string; message: string }
  | {
      kind: "table";
      table: TableView;
      game: GameView | null;
      invitationToken: string | null;
      busy: boolean;
      pollError?: string | null;
      notice?: string | null;
    }
  | { kind: "not-found" };

/** Values shared by all views. */
export interface ViewContext {
  config: AppConfig;
  origin: string;
  protocol: ProtocolInfo | null;
  session: AuthSession | null;
}

function renderTopbar(ctx: ViewContext): string {
  const who = ctx.session
    ? `<span class="who">${escapeHtml(ctx.session.user.display_name)}</span>`
    : "";
  return `<header class="topbar"><a class="brand" href="/" data-nav>Symposion</a>${who}</header>`;
}

function renderShell(content: string, ctx: ViewContext): string {
  return `<div class="shell">${renderTopbar(ctx)}<main class="content">${content}</main></div>`;
}

function renderRetryButton(label: string, action: string, busy = false): string {
  return `<button type="button" class="primary" data-action="${escapeAttr(action)}"${
    busy ? " disabled" : ""
  }>${escapeHtml(label)}</button>`;
}

function renderLoading(): string {
  return `<section class="card" aria-busy="true"><p class="muted">Loading…</p></section>`;
}

function renderFatal(screen: Extract<Screen, { kind: "fatal" }>): string {
  return `<section class="card" role="alert">
    <h1>${escapeHtml(screen.title)}</h1>
    <p class="notice">${escapeHtml(screen.message)}</p>
    ${renderRetryButton("Try again", "retry-boot")}
  </section>`;
}

function renderAuth(screen: Extract<Screen, { kind: "auth" }>): string {
  const message = screen.message
    ? `<p class="notice" role="alert">${escapeHtml(screen.message)}</p>`
    : "";
  return `<section class="card">
    <h1>Sign in with Telegram</h1>
    <p class="lede">Open this link inside Telegram to authenticate and join the table.</p>
    ${message}
    ${renderRetryButton("Continue with Telegram", "retry-auth")}
  </section>`;
}

function renderHome(screen: Extract<Screen, { kind: "home" }>): string {
  const notice = screen.notice
    ? `<p class="notice" role="alert">${escapeHtml(screen.notice)}</p>`
    : "";
  const disabled = screen.busy ? " disabled" : "";
  return `<section class="card">
      <h1>Digital tables for games in person</h1>
      <p class="lede">Create a table, share the link or QR code, and play rock-paper-scissors together. The game is always free.</p>
      ${notice}
      <button type="button" class="primary" data-action="create-table"${disabled}>${
        screen.busy ? "Creating…" : "Create a table"
      }</button>
    </section>
    <section class="card">
      <h2>Join a table</h2>
      <form data-form="join" novalidate>
        <label for="invite-input">Invite link or code</label>
        <input id="invite-input" name="invite" type="text" inputmode="url" autocomplete="off"
          autocapitalize="off" spellcheck="false" placeholder="https://…/join/TOKEN or TOKEN"
          value="${escapeAttr(screen.inviteValue ?? "")}" required>
        <button type="submit" class="secondary">Join</button>
      </form>
    </section>`;
}

function renderJoining(screen: Extract<Screen, { kind: "joining" }>): string {
  return `<section class="card" aria-busy="true">
    <h1>Joining table</h1>
    <p class="muted">Joining invite <code>${escapeHtml(screen.code)}</code>…</p>
  </section>`;
}

function renderJoinError(screen: Extract<Screen, { kind: "join-error" }>): string {
  return `<section class="card" role="alert">
    <h1>Unable to join table</h1>
    <p class="notice">${escapeHtml(screen.message)}</p>
    <p class="muted">Invite: <code>${escapeHtml(screen.code)}</code></p>
    <a class="button secondary" href="/" data-nav>Back to start</a>
  </section>`;
}

function memberLabel(participantId: string, me: string): string {
  return participantId === me ? "You" : participantId;
}

function gameTypeLabel(gameType: string): string {
  return gameType === RPS_GAME_TYPE ? "Rock Paper Scissors" : gameType;
}

function supportedGameTypes(protocol: ProtocolInfo | null): string[] {
  return (protocol?.game_types ?? []).filter((gameType) => gameType === RPS_GAME_TYPE);
}

function gameStatusLabel(game: GameView): string {
  switch (game.status) {
    case "open":
      return "Waiting for players";
    case "active":
      return "In progress";
    case "resolved":
      return "Resolved";
    case "cancelled":
      return "Cancelled";
  }
}

function renderGameButtons(protocol: ProtocolInfo | null, busy: boolean, verb: string): string {
  const gameTypes = supportedGameTypes(protocol);
  if (gameTypes.length === 0) {
    return `<p class="muted">The server does not advertise a supported game.</p>`;
  }
  const disabled = busy ? " disabled" : "";
  const buttons = gameTypes
    .map(
      (gameType) =>
        `<button type="button" class="primary game-button" data-action="create-game" data-game-type="${escapeAttr(
          gameType,
        )}"${disabled}>${escapeHtml(verb)} ${escapeHtml(gameTypeLabel(gameType))}</button>`,
    )
    .join("");
  return `<div class="game-buttons">${buttons}</div>`;
}

function playerStatus(player: PlayerView, game: GameView, me: string): string {
  const isSelf = player.participant_id === me;
  switch (game.status) {
    case "open":
      return "Joined";
    case "active":
      if (isSelf) {
        return player.choice
          ? choiceLabel(player.choice)
          : player.submitted
            ? "Choice submitted"
            : "Choosing…";
      }
      return player.submitted ? "Ready" : "Choosing…";
    case "resolved":
      return player.choice ? choiceLabel(player.choice) : "No choice";
    case "cancelled":
      if (isSelf && player.choice) {
        return choiceLabel(player.choice);
      }
      return player.submitted ? "Submitted" : "Not submitted";
  }
}

function renderResult(game: GameView, me: string): string {
  if (!game.result) {
    return `<p class="muted">Game finished.</p>`;
  }
  const outcome: GameOutcome | null = game.result.your_outcome;
  if (outcome) {
    return `<p class="result result-${escapeAttr(outcome)}" role="status">${escapeHtml(
      outcomeLabel(outcome),
    )}</p>`;
  }
  if (game.result.winner_participant_id) {
    const winner = game.result.winner_participant_id;
    const label = winner === me ? "You win" : `${winner} wins`;
    return `<p class="result result-win" role="status">${escapeHtml(label)}</p>`;
  }
  if (game.game_type === RPS_GAME_TYPE) {
    return `<p class="result result-draw" role="status">Draw</p>`;
  }
  return `<p class="muted">Game finished.</p>`;
}

function renderNextGame(isOrganizer: boolean, closed: boolean, ctx: ViewContext, busy: boolean): string {
  if (closed) {
    return `<p class="muted">This table is closed.</p>`;
  }
  if (!isOrganizer) {
    return `<p class="muted">Waiting for the organizer to start another game.</p>`;
  }
  return `<p class="muted">Start another game at this table.</p>${renderGameButtons(
    ctx.protocol,
    busy,
    "Play",
  )}`;
}

function renderGameBody(
  game: GameView,
  table: TableView,
  ctx: ViewContext,
  me: string,
  isOrganizer: boolean,
  busy: boolean,
): string {
  const closed = table.status === "closed";
  const supported = game.game_type === RPS_GAME_TYPE;
  const disabled = busy ? " disabled" : "";

  if (!supported) {
    return `<p class="muted">This client does not support game type ${escapeHtml(
      game.game_type,
    )}.</p>`;
  }

  switch (game.status) {
    case "open": {
      if (closed) {
        return `<p class="muted">This table is closed.</p>`;
      }
      const actions: string[] = [];
      if (game.you.role === "observer" && game.players.length < 2) {
        actions.push(
          `<button type="button" class="primary" data-action="join-game"${disabled}>Join as player</button>`,
        );
      }
      if (isOrganizer) {
        actions.push(
          `<button type="button" class="primary" data-action="start-game"${disabled}>Start game</button>`,
        );
        actions.push(
          `<p class="muted">${
            game.you.role === "observer"
              ? "You can join as a player or start the game when two players have joined."
              : "Two players are needed before the game can start."
          }</p>`,
        );
      } else if (game.you.role === "observer") {
        actions.push(
          `<p class="muted">${
            game.players.length >= 2
              ? "The game is full; waiting for the organizer to start it."
              : "Join as a player to take a slot, or wait for the organizer."
          }</p>`,
        );
      } else {
        actions.push(`<p class="muted">Waiting for the organizer to start the game.</p>`);
      }
      return `<div class="game-actions">${actions.join("")}</div>`;
    }
    case "active": {
      if (game.you.role !== "player") {
        return `<p class="muted">You are observing this game.</p>`;
      }
      const ownPlayer = game.players.find((player) => player.participant_id === me);
      if (ownPlayer && !ownPlayer.submitted) {
        const choices = RPS_CHOICES.map(
          (choice) =>
            `<button type="button" class="choice" data-action="choose" data-choice="${escapeAttr(
              choice,
            )}"${disabled}>${escapeHtml(choiceLabel(choice))}</button>`,
        ).join("");
        return `<p class="muted">Choose your move:</p><div class="choices">${choices}</div>`;
      }
      return `<p class="muted">Waiting for the other player…</p>`;
    }
    case "resolved":
      return `${renderResult(game, me)}${renderNextGame(isOrganizer, closed, ctx, busy)}`;
    case "cancelled":
      return `<p class="muted">Game cancelled.</p>${renderNextGame(isOrganizer, closed, ctx, busy)}`;
  }
}

function renderGameSection(
  screen: Extract<Screen, { kind: "table" }>,
  ctx: ViewContext,
  me: string,
  isOrganizer: boolean,
): string {
  const { table, game, busy } = screen;
  const closed = table.status === "closed";

  if (!game) {
    const next = closed
      ? `<p class="muted">This table is closed.</p>`
      : isOrganizer
        ? `<p class="muted">Choose a game for this table.</p>${renderGameButtons(
            ctx.protocol,
            busy,
            "Start",
          )}`
        : `<p class="muted">Waiting for the organizer to choose a game.</p>`;
    return `<section class="card" aria-live="polite"><h2>Game</h2>${next}</section>`;
  }

  const players = game.players.length
    ? game.players
        .map(
          (player) =>
            `<li><span class="participant-name">${escapeHtml(
              memberLabel(player.participant_id, me),
            )}</span> <span class="player-status">${escapeHtml(
              playerStatus(player, game, me),
            )}</span></li>`,
        )
        .join("")
    : `<li><span class="muted">No players have joined yet.</span></li>`;

  const notice = screen.notice
    ? `<p class="notice" role="alert">${escapeHtml(screen.notice)}</p>`
    : "";

  return `<section class="card" aria-live="polite">
      <h2>${escapeHtml(gameTypeLabel(game.game_type))} <span class="badge">${escapeHtml(
        gameStatusLabel(game),
      )}</span></h2>
      <ul class="players">${players}</ul>
      ${notice}
      ${renderGameBody(game, table, ctx, me, isOrganizer, busy)}
    </section>`;
}

function renderInviteSection(
  screen: Extract<Screen, { kind: "table" }>,
  ctx: ViewContext,
  isOrganizer: boolean,
): string {
  if (screen.table.status === "closed" || !isOrganizer) {
    return "";
  }
  if (!screen.invitationToken) {
    const disabled = screen.busy ? " disabled" : "";
    return `<section class="card">
      <h2>Invite</h2>
      <p class="muted">Create a link or QR code to invite people to this table.</p>
      <button type="button" class="primary" data-action="create-invite"${disabled}>Create invite link</button>
    </section>`;
  }

  const inviteUrl = buildInviteUrl(
    ctx.config.publicUrl,
    ctx.origin,
    screen.invitationToken,
  );
  return `<section class="card">
      <h2>Invite</h2>
      <p class="muted">Share this link, or let someone scan the QR code.</p>
      <div class="invite-row">
        <label class="sr-only" for="invite-link">Invite link</label>
        <input id="invite-link" class="invite-input" name="invite-link" type="text" readonly
          value="${escapeAttr(inviteUrl)}">
        <button type="button" class="secondary" data-action="copy-invite"
          data-invite-url="${escapeAttr(inviteUrl)}">Copy link</button>
      </div>
      <div class="invite-qr" data-invite-url="${escapeAttr(inviteUrl)}"><span class="qr-placeholder">Preparing QR…</span></div>
    </section>`;
}

function renderTable(
  screen: Extract<Screen, { kind: "table" }>,
  ctx: ViewContext,
): string {
  const { table } = screen;
  const me = ctx.session?.user.id ?? "";
  const isOrganizer = table.organizer_id === me;

  const members = table.members
    .map(
      (member) =>
        `<li><span class="participant-name">${escapeHtml(
          memberLabel(member.participant_id, me),
        )}</span>${
          member.role === "organizer"
            ? ` <span class="badge badge-organizer">organizer</span>`
            : ""
        }</li>`,
    )
    .join("");

  const statusBadge = table.status === "closed" ? "Closed" : "Open";
  const pollError = screen.pollError
    ? `<p class="connection" role="status">Connection interrupted — retrying…</p>`
    : "";

  return `<section class="card">
      <h1>Table <span class="badge">${statusBadge}</span></h1>
      <h2>Members</h2>
      <ul class="participants">${members}</ul>
    </section>
    ${pollError}
    ${renderInviteSection(screen, ctx, isOrganizer)}
    ${renderGameSection(screen, ctx, me, isOrganizer)}`;
}

function renderNotFound(): string {
  return `<section class="card">
    <h1>Page not found</h1>
    <p class="muted">This link does not point to a table.</p>
    <a class="button secondary" href="/" data-nav>Back to start</a>
  </section>`;
}

/** Render the current screen to an HTML string. */
export function renderScreen(screen: Screen, ctx: ViewContext): string {
  switch (screen.kind) {
    case "loading":
      return renderShell(renderLoading(), ctx);
    case "fatal":
      return renderShell(renderFatal(screen), ctx);
    case "auth":
      return renderShell(renderAuth(screen), ctx);
    case "home":
      return renderShell(renderHome(screen), ctx);
    case "joining":
      return renderShell(renderJoining(screen), ctx);
    case "join-error":
      return renderShell(renderJoinError(screen), ctx);
    case "table":
      return renderShell(renderTable(screen, ctx), ctx);
    case "not-found":
      return renderShell(renderNotFound(), ctx);
  }
}
