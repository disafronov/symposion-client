import { describe, expect, it } from "vitest";
import type {
  GameView,
  ProtocolInfo,
  TableView,
} from "../src/contract/types";
import { choiceLabel, escapeHtml, outcomeLabel } from "../src/ui/html";
import { renderScreen, type Screen, type ViewContext } from "../src/ui/views";

const protocol: ProtocolInfo = {
  wire_version: 1,
  contract_version: "1.0.0",
  game_types: ["rock_paper_scissors", "future_game"],
};

const ctx: ViewContext = {
  config: {
    serverUrl: "https://server.test",
    publicUrl: "https://client.test",
    wireVersion: 1,
    telegramAuthPath: "/api/v1/auth/telegram",
  },
  origin: "https://fallback.test",
  protocol,
  session: {
    access_token: "token-alice",
    token_type: "Bearer",
    user: { id: "pt-alice", display_name: "Alice" },
  },
};

function tableView(overrides: Partial<TableView> = {}): TableView {
  return {
    table_id: "tbl-1",
    status: "open",
    organizer_id: "pt-alice",
    members: [
      { participant_id: "pt-alice", role: "organizer" },
      { participant_id: "pt-bob", role: "member" },
    ],
    current_game_id: null,
    ...overrides,
  };
}

function gameView(overrides: Partial<GameView> = {}): GameView {
  return {
    game_id: "game-1",
    table_id: "tbl-1",
    game_type: "rock_paper_scissors",
    status: "open",
    you: { participant_id: "pt-alice", role: "observer" },
    players: [],
    result: null,
    ...overrides,
  };
}

function tableScreen(
  table: TableView,
  game: GameView | null = null,
  invitationToken: string | null = null,
  extras: Partial<Extract<Screen, { kind: "table" }>> = {},
): Screen {
  return {
    kind: "table",
    table,
    game,
    invitationToken,
    busy: false,
    pollError: null,
    notice: null,
    ...extras,
  };
}

describe("presentation helpers", () => {
  it("escapes HTML and attributes", () => {
    expect(escapeHtml('<img src="x" onerror=\'alert(1)\'>&')).toBe(
      "&lt;img src=&quot;x&quot; onerror=&#39;alert(1)&#39;&gt;&amp;",
    );
  });

  it("labels choices and outcomes", () => {
    expect(choiceLabel("rock")).toBe("Rock");
    expect(choiceLabel("Scissors")).toBe("Scissors");
    expect(choiceLabel("lizard")).toBe("Lizard");
    expect(outcomeLabel("win")).toBe("You win");
    expect(outcomeLabel("loss")).toBe("You lose");
    expect(outcomeLabel("draw")).toBe("Draw");
    expect(outcomeLabel(null)).toBe("");
  });
});

describe("renderScreen", () => {
  it("renders an auth prompt without a session", () => {
    const html = renderScreen({ kind: "auth", message: "Open in Telegram." }, { ...ctx, session: null });
    expect(html).toContain("Sign in with Telegram");
    expect(html).toContain("Open in Telegram.");
  });

  it("renders the home and join forms", () => {
    const html = renderScreen(
      { kind: "home", notice: "Bad <code>", inviteValue: 'https://x/join/"a"' },
      ctx,
    );
    expect(html).toContain("Create a table");
    expect(html).toContain("Bad &lt;code&gt;");
    expect(html).toContain("https://x/join/&quot;a&quot;");
  });

  it("shows the invite link and QR for an organizer with an invitation token", () => {
    const html = renderScreen(tableScreen(tableView(), null, "invite-token-1"), ctx);
    expect(html).toContain('id="invite-link"');
    expect(html).toContain("https://client.test/join/invite-token-1");
    expect(html).toContain('data-invite-url="https://client.test/join/invite-token-1"');
    expect(html).toContain("Start Rock Paper Scissors");
    expect(html).toContain("You");
  });

  it("offers to create an invite link when the organizer has none yet", () => {
    const html = renderScreen(tableScreen(tableView()), ctx);
    expect(html).toContain('data-action="create-invite"');
    expect(html).not.toContain('id="invite-link"');
  });

  it("omits invite and organizer controls for a regular participant", () => {
    const bob = { ...ctx, session: { ...ctx.session!, user: { id: "pt-bob", display_name: "Bob" } } };
    const html = renderScreen(tableScreen(tableView()), bob);
    expect(html).not.toContain('data-action="create-invite"');
    expect(html).not.toContain('id="invite-link"');
    expect(html).not.toContain('data-action="create-game"');
    expect(html).toContain("Waiting for the organizer to choose a game.");
  });

  it("renders the closed table state without actions", () => {
    const html = renderScreen(tableScreen(tableView({ status: "closed" })), ctx);
    expect(html).toContain("Closed");
    expect(html).not.toContain('data-action="create-invite"');
    expect(html).not.toContain('data-action="create-game"');
    expect(html).toContain("This table is closed.");
  });

  it("renders open-game lobby controls", () => {
    const openGame = gameView();
    const organizerHtml = renderScreen(tableScreen(tableView(), openGame), ctx);
    expect(organizerHtml).toContain('data-action="join-game"');
    expect(organizerHtml).toContain('data-action="start-game"');

    const bob = { ...ctx, session: { ...ctx.session!, user: { id: "pt-bob", display_name: "Bob" } } };
    const bobHtml = renderScreen(tableScreen(tableView(), openGame), bob);
    expect(bobHtml).toContain('data-action="join-game"');
    expect(bobHtml).not.toContain('data-action="start-game"');

    const full = gameView({
      you: { participant_id: "pt-bob", role: "observer" },
      players: [
        { participant_id: "pt-alice", submitted: false, choice: null },
        { participant_id: "pt-carol", submitted: false, choice: null },
      ],
    });
    const fullHtml = renderScreen(tableScreen(tableView(), full), bob);
    expect(fullHtml).not.toContain('data-action="join-game"');
    expect(fullHtml).toContain("The game is full");
  });

  it("renders player join and start-on-equal-terms state", () => {
    const openGame = gameView({
      you: { participant_id: "pt-alice", role: "player" },
      players: [{ participant_id: "pt-alice", submitted: false, choice: null }],
    });
    const html = renderScreen(tableScreen(tableView(), openGame), ctx);
    expect(html).toContain("Start game");
    expect(html).not.toContain("Join as player");
    expect(html).toContain("Two players are needed before the game can start.");
    expect(html).toContain("You");
  });

  it("renders choice buttons during an active game and hides the opponent's choice", () => {
    const activeGame = gameView({
      status: "active",
      you: { participant_id: "pt-alice", role: "player" },
      players: [
        { participant_id: "pt-alice", submitted: false, choice: null },
        // A server must not send this; the UI still does not render it.
        { participant_id: "pt-bob", submitted: true, choice: "scissors" },
      ],
    });
    const html = renderScreen(tableScreen(tableView(), activeGame), ctx);
    expect(html).toContain("Choose your move:");
    expect(html).toContain('data-choice="rock"');
    expect(html).toContain('data-choice="paper"');
    expect(html).toContain('data-choice="scissors"');
    expect(html).toContain("Ready");
  });

  it("shows the submitted choice and waiting state after choosing", () => {
    const activeGame = gameView({
      status: "active",
      you: { participant_id: "pt-alice", role: "player" },
      players: [
        { participant_id: "pt-alice", submitted: true, choice: "rock" },
        { participant_id: "pt-bob", submitted: true, choice: "paper" },
      ],
    });
    const html = renderScreen(tableScreen(tableView(), activeGame), ctx);
    expect(html).toContain("Waiting for the other player");
    expect(html).not.toContain('data-action="choose"');
    expect(html).toContain('<span class="player-status">Rock</span>');
    expect(html).not.toContain("Paper</span>");
  });

  it("tells observers they are observing an active game", () => {
    const activeGame = gameView({
      status: "active",
      you: { participant_id: "pt-bob", role: "observer" },
      players: [
        { participant_id: "pt-alice", submitted: true, choice: null },
        { participant_id: "pt-carol", submitted: false, choice: null },
      ],
    });
    const html = renderScreen(tableScreen(tableView(), activeGame), ctx);
    expect(html).toContain("You are observing this game.");
    expect(html).not.toContain('data-action="choose"');
  });

  it("renders the server-provided outcome without computing rules locally", () => {
    const resolved = gameView({
      status: "resolved",
      you: { participant_id: "pt-alice", role: "player" },
      players: [
        { participant_id: "pt-alice", submitted: true, choice: "rock" },
        // Paper against rock would normally beat Alice; the view must still
        // trust the server's result rather than recomputing.
        { participant_id: "pt-bob", submitted: true, choice: "paper" },
      ],
      result: { winner_participant_id: "pt-alice", your_outcome: "win" },
    });
    const html = renderScreen(tableScreen(tableView(), resolved), ctx);
    expect(html).toContain("You win");
    expect(html).toContain("Rock");
    expect(html).toContain("Paper");
    expect(html).toContain("Play Rock Paper Scissors");
  });

  it("renders draws, losses and observer results from the server fields", () => {
    const draw = gameView({
      status: "resolved",
      you: { participant_id: "pt-alice", role: "player" },
      players: [
        { participant_id: "pt-alice", submitted: true, choice: "rock" },
        { participant_id: "pt-bob", submitted: true, choice: "rock" },
      ],
      result: { winner_participant_id: null, your_outcome: "draw" },
    });
    expect(renderScreen(tableScreen(tableView(), draw), ctx)).toContain("Draw");

    const loss = { ...draw, result: { winner_participant_id: "pt-bob", your_outcome: "loss" as const } };
    expect(renderScreen(tableScreen(tableView(), loss), ctx)).toContain("You lose");

    const observer = gameView({
      status: "resolved",
      you: { participant_id: "pt-bob", role: "observer" },
      players: [
        { participant_id: "pt-alice", submitted: true, choice: "paper" },
        { participant_id: "pt-carol", submitted: true, choice: "scissors" },
      ],
      result: { winner_participant_id: "pt-carol", your_outcome: null },
    });
    const bob = { ...ctx, session: { ...ctx.session!, user: { id: "pt-bob", display_name: "Bob" } } };
    const observerHtml = renderScreen(tableScreen(tableView(), observer), bob);
    expect(observerHtml).toContain("pt-carol wins");
    expect(observerHtml).not.toContain("Play Rock Paper Scissors");
    expect(observerHtml).toContain("Waiting for the organizer to start another game.");
  });

  it("renders cancelled games without hidden choices and allows repeat play for the organizer", () => {
    const cancelled = gameView({
      status: "cancelled",
      you: { participant_id: "pt-alice", role: "player" },
      players: [
        { participant_id: "pt-alice", submitted: true, choice: "rock" },
        { participant_id: "pt-bob", submitted: true, choice: null },
      ],
    });
    const html = renderScreen(tableScreen(tableView(), cancelled), ctx);
    expect(html).toContain("Game cancelled.");
    expect(html).toContain("Play Rock Paper Scissors");
    expect(html).toContain("Rock");
  });

  it("handles unknown future game types safely", () => {
    const futureGame = gameView({
      game_type: "future_game",
      status: "active",
      you: { participant_id: "pt-alice", role: "player" },
      players: [{ participant_id: "pt-alice", submitted: false, choice: null }],
    });
    const html = renderScreen(tableScreen(tableView(), futureGame), ctx);
    expect(html).toContain("does not support game type future_game");
    expect(html).not.toContain('data-action="choose"');
  });

  it("shows poll errors and notices", () => {
    const html = renderScreen(
      tableScreen(tableView(), gameView({ status: "active" }), null, {
        pollError: "offline",
        notice: "Session conflict",
      }),
      ctx,
    );
    expect(html).toContain("Connection interrupted");
    expect(html).toContain("Session conflict");
  });

  it("escapes untrusted display names, member ids and invite tokens", () => {
    const table = tableView({
      members: [
        { participant_id: "pt-alice", role: "organizer" },
        { participant_id: '<img src=x onerror="alert(1)">', role: "member" },
      ],
    });
    const html = renderScreen(tableScreen(table, null, 'a" onmouseover="x'), ctx);
    expect(html).not.toContain("<img");
    expect(html).toContain("&lt;img src=x onerror=&quot;alert(1)&quot;&gt;");
    expect(html).toContain("https://client.test/join/a%22%20onmouseover%3D%22x");
  });

  it("renders fatal, join error and not-found states", () => {
    expect(renderScreen({ kind: "fatal", title: "Down", message: "Try later" }, ctx)).toContain(
      "Try later",
    );
    expect(
      renderScreen({ kind: "join-error", code: "bad", message: "Invite not found." }, ctx),
    ).toContain("Unable to join table");
    expect(renderScreen({ kind: "not-found" }, ctx)).toContain("Page not found");
    expect(renderScreen({ kind: "loading" }, ctx)).toContain("Loading");
  });
});
