import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { App } from "../src/app";
import type { FetchLike } from "../src/contract/http";
import type { Invitation, TableView } from "../src/contract/types";
import { loadSession, saveSession } from "../src/session";
import { apiCall, FakeContract } from "./helpers/fakeContract";

const ALICE = "pt-alice";
const BOB = "pt-bob";

let root: HTMLElement;
let apps: App[] = [];

beforeEach(() => {
  apps = [];
  document.body.innerHTML = '<div id="app"></div>';
  root = document.getElementById("app")!;
  window.localStorage.clear();
  window.history.replaceState({}, "", "/");
  delete window.__SYMPOSION_CONFIG__;
  delete window.Telegram;
});

afterEach(() => {
  for (const app of apps) {
    app.dispose();
  }
  apps = [];
  document.body.innerHTML = "";
});

function configure(
  serverUrl = "https://server.test",
  publicUrl = "https://client.test",
  wireVersion = 1,
): void {
  window.__SYMPOSION_CONFIG__ = {
    serverUrl,
    publicUrl,
    wireVersion,
    telegramAuthPath: "/api/v1/auth/telegram",
  };
}

function setTelegram(initData: string): void {
  window.Telegram = {
    WebApp: {
      initData,
      ready: vi.fn(),
      expand: vi.fn(),
    },
  };
}

function createApp(
  fetchImpl: FetchLike,
  options: { pollIntervalMs?: number; qrRenderer?: (text: string) => Promise<string> } = {},
): App {
  const app = new App({
    root,
    win: window,
    fetchImpl,
    pollIntervalMs: options.pollIntervalMs ?? 0,
    qrRenderer: options.qrRenderer ?? (async () => '<svg data-testid="qr"></svg>'),
  });
  apps.push(app);
  return app;
}

function text(): string {
  return root.textContent ?? "";
}

function button(selector: string): HTMLButtonElement {
  const element = root.querySelector<HTMLButtonElement>(selector);
  if (!element) {
    throw new Error(`Missing button: ${selector}`);
  }
  return element;
}

async function waitForText(fragment: string): Promise<void> {
  await vi.waitFor(() => {
    expect(text()).toContain(fragment);
  });
}

async function createTableWithInvite(fake: FakeContract, owner = ALICE): Promise<string> {
  const token = fake.tokenFor(owner);
  const tableResponse = await apiCall(fake, token, "POST", "/v1/tables");
  expect(tableResponse.status).toBe(201);
  const table = tableResponse.data as TableView;
  const invitationResponse = await apiCall(
    fake,
    token,
    "POST",
    `/v1/tables/${table.table_id}/invitations`,
  );
  expect(invitationResponse.status).toBe(201);
  return (invitationResponse.data as Invitation).token;
}

describe("App authentication and home", () => {
  it("prompts for Telegram when no session or Telegram launch data exists", async () => {
    configure();
    const fake = new FakeContract();
    const app = createApp(fake.fetch);
    await app.start();
    expect(text()).toContain("Sign in with Telegram");
    expect(root.querySelector('[data-action="create-table"]')).toBeNull();

    button('[data-action="retry-auth"]').click();
    await waitForText("Open this page inside Telegram to sign in.");
    expect(fake.requests.some((request) => request.path === "/api/v1/auth/telegram")).toBe(false);
  });

  it("reports an invalid Telegram credential", async () => {
    configure();
    const fake = new FakeContract();
    setTelegram("init-unknown");
    const app = createApp(fake.fetch);
    await app.start();
    await waitForText("Invalid Telegram init data.");
    expect(root.querySelector('[data-action="create-table"]')).toBeNull();
    expect(loadSession(window.localStorage)).toBeNull();
  });

  it("authenticates with Telegram and exposes the home actions", async () => {
    configure();
    const fake = new FakeContract();
    setTelegram("init-alice");
    const app = createApp(fake.fetch);
    await app.start();

    expect(text()).toContain("Digital tables for games in person");
    expect(window.Telegram!.WebApp!.ready).toHaveBeenCalled();
    expect(window.Telegram!.WebApp!.expand).toHaveBeenCalled();
    expect(loadSession(window.localStorage)?.user.id).toBe(ALICE);
    expect(root.querySelector('button[data-action="create-table"]')).not.toBeNull();
  });

  it("rejects an incompatible wire protocol version before calling domain endpoints", async () => {
    configure();
    const fake = new FakeContract({ wireVersion: 2 });
    setTelegram("init-alice");
    const app = createApp(fake.fetch);
    await app.start();

    expect(text()).toContain("Incompatible server protocol");
    expect(text()).toContain("requires wire protocol version 1");
    expect(fake.requests.map((request) => request.path)).toEqual(["/v1/protocol"]);
  });

  it("rejects a server that does not advertise the rock-paper-scissors reference game", async () => {
    configure();
    const fake = new FakeContract({ gameTypes: ["chess"] });
    setTelegram("init-alice");
    const app = createApp(fake.fetch);
    await app.start();

    expect(text()).toContain("Unsupported server");
    expect(text()).toContain("rock_paper_scissors");
    expect(fake.requests.map((request) => request.path)).toEqual(["/v1/protocol"]);
  });

  it("shows a configuration error for malformed runtime settings", async () => {
    window.__SYMPOSION_CONFIG__ = { wireVersion: "nope" };
    const fake = new FakeContract();
    const app = createApp(fake.fetch);
    await app.start();
    expect(text()).toContain("Configuration error");
    expect(fake.requests).toHaveLength(0);
  });

  it("shows a fatal error when the server is unreachable", async () => {
    configure();
    const fetchImpl: FetchLike = async () => {
      throw new Error("connection refused");
    };
    const app = createApp(fetchImpl);
    await app.start();
    expect(text()).toContain("Cannot reach the server");
    expect(text()).toContain("Unable to reach the Symposion server.");
  });
});

describe("App table and game flow", () => {
  it("creates a table, invites, plays RPS, polls resolution and repeats play at the same table", async () => {
    configure();
    const fake = new FakeContract();
    setTelegram("init-alice");
    const qrRenderer = vi.fn(async (url: string) => `<svg data-testid="qr" data-url="${url}"></svg>`);
    const app = createApp(fake.fetch, { pollIntervalMs: 15, qrRenderer });
    await app.start();

    button('[data-action="create-table"]').click();
    await vi.waitFor(() => {
      expect(window.location.pathname).toBe("/tables/tbl-1");
    });
    await waitForText("Members");
    expect(text()).toContain("You");
    expect(text()).toContain("organizer");
    expect(window.location.pathname).toBe("/tables/tbl-1");

    // The organizer creates an invitation to share by link or QR.
    button('[data-action="create-invite"]').click();
    await vi.waitFor(() => {
      expect(root.querySelector("#invite-link")).not.toBeNull();
    });
    const inviteInput = root.querySelector<HTMLInputElement>("#invite-link");
    expect(inviteInput?.value).toBe("https://client.test/join/invite-token-1");
    await vi.waitFor(() => {
      expect(root.querySelector(".invite-qr svg")).not.toBeNull();
    });
    expect(qrRenderer).toHaveBeenCalledWith("https://client.test/join/invite-token-1");

    // Organizer selects RPS and joins on equal terms.
    button('[data-action="create-game"]').click();
    await waitForText("Waiting for players");
    expect(root.querySelector('[data-action="join-game"]')).not.toBeNull();
    button('[data-action="join-game"]').click();
    await waitForText("Two players are needed before the game can start.");

    // Another member accepts the invitation and joins the game.
    const join = await apiCall(fake, fake.tokenFor(BOB), "POST", "/v1/invitations/accept", {
      token: "invite-token-1",
    });
    expect(join.status).toBe(200);
    const bobJoin = await apiCall(
      fake,
      fake.tokenFor(BOB),
      "POST",
      "/v1/tables/tbl-1/games/game-1/players",
    );
    expect(bobJoin.status).toBe(200);
    await waitForText(BOB);

    // Organizer starts the game and submits an opponent-hidden choice.
    button('[data-action="start-game"]').click();
    await waitForText("Choose your move:");
    expect(root.querySelectorAll('[data-action="choose"]')).toHaveLength(3);
    button('[data-action="choose"][data-choice="rock"]').click();
    await waitForText("Waiting for the other player…");
    expect(text()).toContain("Rock");
    expect(text()).toContain("pt-bob");
    expect(root.querySelector(".player-status")?.textContent).toBe("Rock");

    // Bob answers; the client learns the result only from the server via polling.
    const action = await apiCall(
      fake,
      fake.tokenFor(BOB),
      "POST",
      "/v1/tables/tbl-1/games/game-1/actions",
      { action: "choose", choice: "paper" },
    );
    expect(action.status).toBe(200);
    await waitForText("You lose");
    expect(text()).toContain("Paper");

    // Repeat play creates a new game at the same table.
    button('[data-action="create-game"]').click();
    await waitForText("Waiting for players");
    expect(window.location.pathname).toBe("/tables/tbl-1");
    expect(fake.gameCount()).toBe(2);
  });

  it("joins through an invite link as a regular participant", async () => {
    configure();
    const fake = new FakeContract();
    const inviteToken = await createTableWithInvite(fake);
    saveSession(window.localStorage, fake.sessionFor(BOB));
    window.history.replaceState({}, "", `/join/${inviteToken}`);
    const app = createApp(fake.fetch, { pollIntervalMs: 15 });
    await app.start();

    await vi.waitFor(() => {
      expect(window.location.pathname).toBe("/tables/tbl-1");
    });
    await waitForText(ALICE);
    expect(text()).toContain("You");
    expect(root.querySelector("#invite-link")).toBeNull();
    expect(root.querySelector('[data-action="create-invite"]')).toBeNull();
    expect(root.querySelector('[data-action="create-game"]')).toBeNull();
    expect(text()).toContain("Waiting for the organizer to choose a game.");
  });

  it("joins via a pasted invite link from the home form", async () => {
    configure();
    const fake = new FakeContract();
    const inviteToken = await createTableWithInvite(fake);
    saveSession(window.localStorage, fake.sessionFor(BOB));
    const app = createApp(fake.fetch);
    await app.start();

    const input = root.querySelector<HTMLInputElement>('input[name="invite"]')!;
    input.value = "not a valid link";
    root.querySelector<HTMLFormElement>('form[data-form="join"]')!.dispatchEvent(
      new Event("submit", { bubbles: true, cancelable: true }),
    );
    await waitForText("Enter a valid invite link or code.");

    const inputAgain = root.querySelector<HTMLInputElement>('input[name="invite"]')!;
    inputAgain.value = `https://client.test/join/${inviteToken}`;
    root.querySelector<HTMLFormElement>('form[data-form="join"]')!.dispatchEvent(
      new Event("submit", { bubbles: true, cancelable: true }),
    );
    await vi.waitFor(() => {
      expect(window.location.pathname).toBe("/tables/tbl-1");
    });
    await waitForText(ALICE);
    await waitForText("You");
  });

  it("shows a join error for an unknown invite", async () => {
    configure();
    const fake = new FakeContract();
    saveSession(window.localStorage, fake.sessionFor(ALICE));
    window.history.replaceState({}, "", "/join/missing");
    const app = createApp(fake.fetch);
    await app.start();
    await waitForText("Unable to join table");
    expect(text()).toContain("No matching resource was found.");
    expect(root.querySelector('a[data-nav][href="/"]')).not.toBeNull();
  });

  it("reconnects at the same table, polls the result and restores history after reload", async () => {
    configure();
    const fake = new FakeContract();
    saveSession(window.localStorage, fake.sessionFor(ALICE));
    const alice = fake.tokenFor(ALICE);
    const bob = fake.tokenFor(BOB);

    await apiCall(fake, alice, "POST", "/v1/tables");
    const invitation = fake.createInvitation("tbl-1", ALICE);
    await apiCall(fake, bob, "POST", "/v1/invitations/accept", { token: invitation.token });
    await apiCall(fake, alice, "POST", "/v1/tables/tbl-1/games", {
      game_type: "rock_paper_scissors",
    });
    await apiCall(fake, alice, "POST", "/v1/tables/tbl-1/games/game-1/players");
    await apiCall(fake, bob, "POST", "/v1/tables/tbl-1/games/game-1/players");
    await apiCall(fake, alice, "POST", "/v1/tables/tbl-1/games/game-1/start");
    await apiCall(fake, alice, "POST", "/v1/tables/tbl-1/games/game-1/actions", {
      action: "choose",
      choice: "rock",
    });
    window.history.replaceState({}, "", "/tables/tbl-1");

    const app = createApp(fake.fetch, { pollIntervalMs: 15 });
    await app.start();
    await waitForText("Waiting for the other player…");
    expect(text()).toContain("In progress");
    expect(root.querySelector(".player-status")?.textContent).toBe("Rock");

    await apiCall(fake, bob, "POST", "/v1/tables/tbl-1/games/game-1/actions", {
      action: "choose",
      choice: "paper",
    });
    await waitForText("You lose");

    // A fresh page load recovers the resolved game from game history.
    app.dispose();
    const reloaded = createApp(fake.fetch, { pollIntervalMs: 15 });
    await reloaded.start();
    await waitForText("You lose");
    expect(text()).toContain("Paper");
    expect(window.location.pathname).toBe("/tables/tbl-1");
  });

  it("clears a rejected session and returns to the auth screen", async () => {
    configure();
    const fake = new FakeContract();
    saveSession(window.localStorage, fake.sessionFor(ALICE));
    window.history.replaceState({}, "", "/tables/tbl-1");
    const fetchImpl: FetchLike = async (input, init) => {
      const path = new URL(input, "https://server.test").pathname;
      if (path === "/v1/tables/tbl-1") {
        return new Response(
          JSON.stringify({ error: { code: "unauthenticated", message: "expired" } }),
          { status: 401, headers: { "Content-Type": "application/json" } },
        );
      }
      return fake.fetch(input, init);
    };
    const app = createApp(fetchImpl);
    await app.start();
    await waitForText("Your session expired.");
    expect(loadSession(window.localStorage)).toBeNull();
    expect(root.querySelector('[data-action="create-table"]')).toBeNull();
  });

  it("shows a connection warning when polling fails and clears it on recovery", async () => {
    configure();
    const fake = new FakeContract();
    saveSession(window.localStorage, fake.sessionFor(ALICE));
    await apiCall(fake, fake.tokenFor(ALICE), "POST", "/v1/tables");
    window.history.replaceState({}, "", "/tables/tbl-1");
    let failTable = false;
    const fetchImpl: FetchLike = async (input, init) => {
      const path = new URL(input, "https://server.test").pathname;
      if (failTable && path === "/v1/tables/tbl-1" && (init?.method ?? "GET") === "GET") {
        return new Response(
          JSON.stringify({ error: { code: "internal_error", message: "temporarily down" } }),
          { status: 500, headers: { "Content-Type": "application/json" } },
        );
      }
      return fake.fetch(input, init);
    };
    const app = createApp(fetchImpl, { pollIntervalMs: 15 });
    await app.start();
    await waitForText("Members");

    failTable = true;
    await waitForText("Connection interrupted");
    failTable = false;
    await vi.waitFor(() => {
      expect(text()).not.toContain("Connection interrupted");
    });
  });

  it("branches on conflict reasons and refreshes the latest game state", async () => {
    configure();
    const fake = new FakeContract();
    saveSession(window.localStorage, fake.sessionFor(ALICE));
    const alice = fake.tokenFor(ALICE);
    const bob = fake.tokenFor(BOB);
    await apiCall(fake, alice, "POST", "/v1/tables");
    await apiCall(fake, alice, "POST", "/v1/tables/tbl-1/games", {
      game_type: "rock_paper_scissors",
    });
    await apiCall(fake, alice, "POST", "/v1/tables/tbl-1/games/game-1/players");
    await apiCall(fake, bob, "POST", "/v1/invitations/accept", {
      token: fake.createInvitation("tbl-1", ALICE).token,
    });
    await apiCall(fake, bob, "POST", "/v1/tables/tbl-1/games/game-1/players");
    await apiCall(fake, alice, "POST", "/v1/tables/tbl-1/games/game-1/start");
    window.history.replaceState({}, "", "/tables/tbl-1");

    const fetchImpl: FetchLike = async (input, init) => {
      const path = new URL(input, "https://server.test").pathname;
      if (path === "/v1/tables/tbl-1/games/game-1/actions" && init?.method === "POST") {
        return new Response(
          JSON.stringify({
            error: {
              code: "conflict",
              message: "The player already submitted a different choice.",
              details: { reason: "choice_locked" },
            },
          }),
          { status: 409, headers: { "Content-Type": "application/json" } },
        );
      }
      return fake.fetch(input, init);
    };
    const app = createApp(fetchImpl);
    await app.start();
    await waitForText("Choose your move:");
    button('[data-action="choose"][data-choice="rock"]').click();
    await waitForText("Your choice is already locked in.");
    expect(text()).toContain("Choose your move:");
  });

  it("escapes names supplied by the server", async () => {
    configure();
    const fake = new FakeContract();
    fake.renameUser(ALICE, '<img src=x onerror="alert(1)">');
    setTelegram("init-alice");
    const app = createApp(fake.fetch);
    await app.start();
    button('[data-action="create-table"]').click();
    await waitForText("Members");
    expect(root.querySelector("img")).toBeNull();
    expect(text()).toContain('<img src=x onerror="alert(1)">');
  });
});
