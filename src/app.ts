// Application controller: routing, Telegram authentication, `/v1` contract
// calls and periodic state refresh. All game outcomes come from the server.

import { buildInviteUrl, ConfigError, readConfig, type AppConfig } from "./config";
import { ContractClient } from "./contract/client";
import { ContractError, type FetchLike } from "./contract/http";
import {
  RPS_GAME_TYPE,
  type AuthSession,
  type GameView,
  type ProtocolInfo,
  type TableView,
} from "./contract/types";
import { checkProtocol } from "./contract/version";
import {
  activateTelegramWebApp,
  DEFAULT_TELEGRAM_AUTH_PATH,
  readTelegramInitData,
  TelegramAuth,
} from "./integrations/telegram";
import { renderQrSvg } from "./qr";
import { extractInviteCode, parseRoute } from "./routing";
import { clearSession, loadSession, saveSession } from "./session";
import { renderScreen, type Screen, type ViewContext } from "./ui/views";

const DEFAULT_POLL_INTERVAL_MS = 2000;

/** Construction options, mainly for tests that provide a fake DOM/fetch. */
export interface AppOptions {
  root: HTMLElement;
  win?: Window;
  fetchImpl?: FetchLike;
  pollIntervalMs?: number;
  qrRenderer?: (text: string) => Promise<string>;
}

function defaultFetch(input: string, init?: RequestInit): Promise<Response> {
  return globalThis.fetch(input, init);
}

// Contract conflict reasons are stable identifiers; user-facing diagnostics
// branch on them instead of relying on the server's non-normative message.
const CONFLICT_MESSAGES: Record<string, string> = {
  table_closed: "This table is closed.",
  game_in_progress: "A game is already in progress at this table.",
  game_state_invalid: "The game state changed. Please try again.",
  game_full: "The game already has two players.",
  not_enough_players: "Two players are needed before the game can start.",
  choice_locked: "Your choice is already locked in.",
  active_game_member: "A player in an active game cannot leave the table.",
  organizer_must_close: "The organizer must close the table instead of leaving.",
};

function errorMessage(error: unknown): string {
  if (error instanceof ContractError) {
    const mapped = error.reason ? CONFLICT_MESSAGES[error.reason] : undefined;
    if (error.status === 409 && mapped) {
      return mapped;
    }
    return error.message;
  }
  if (error instanceof Error) {
    return error.message;
  }
  return "Something went wrong. Please try again.";
}

/**
 * Owns the single-page client lifecycle.
 *
 * The client authenticates through the Telegram integration boundary, renders
 * recipient-specific `/v1` state and submits user intentions. It never
 * computes game outcomes or permissions locally.
 */
export class App {
  private readonly root: HTMLElement;
  private readonly win: Window;
  private readonly fetchImpl: FetchLike;
  private readonly pollIntervalMs: number;
  private readonly qrRenderer: (text: string) => Promise<string>;
  private readonly client: ContractClient;
  private readonly telegramAuth: TelegramAuth;

  private config: AppConfig = {
    serverUrl: "",
    publicUrl: "",
    wireVersion: 1,
    telegramAuthPath: DEFAULT_TELEGRAM_AUTH_PATH,
  };
  private configError: string | null = null;
  private protocol: ProtocolInfo | null = null;
  private session: AuthSession | null = null;
  private table: TableView | null = null;
  private game: GameView | null = null;
  private invitationToken: string | null = null;
  private screen: Screen = { kind: "loading" };
  private busy = false;
  private notice: string | null = null;
  private pollError: string | null = null;
  private pollTimer: number | null = null;
  private qrCache = new Map<string, string>();
  private started = false;
  private disposed = false;

  constructor(options: AppOptions) {
    this.root = options.root;
    this.win = options.win ?? window;
    this.fetchImpl = options.fetchImpl ?? defaultFetch;
    this.pollIntervalMs = options.pollIntervalMs ?? DEFAULT_POLL_INTERVAL_MS;
    this.qrRenderer = options.qrRenderer ?? renderQrSvg;
    try {
      this.config = readConfig(this.win);
    } catch (error) {
      this.configError =
        error instanceof ConfigError ? error.message : "The client configuration is invalid.";
    }
    this.client = new ContractClient(this.config.serverUrl, this.fetchImpl);
    this.telegramAuth = new TelegramAuth(
      this.config.serverUrl,
      this.config.telegramAuthPath,
      this.fetchImpl,
    );
  }

  /** Start listeners, load configuration and render the initial route. */
  async start(): Promise<void> {
    if (this.started) {
      return;
    }
    this.started = true;
    this.root.addEventListener("click", this.handleClick);
    this.root.addEventListener("submit", this.handleSubmit);
    this.win.addEventListener("popstate", this.handlePopState);

    if (this.configError) {
      this.screen = {
        kind: "fatal",
        title: "Configuration error",
        message: this.configError,
      };
      this.render();
      return;
    }

    activateTelegramWebApp(this.win);
    await this.boot();
  }

  /** Stop timers and remove DOM/window listeners. */
  dispose(): void {
    this.disposed = true;
    this.stopPolling();
    this.root.removeEventListener("click", this.handleClick);
    this.root.removeEventListener("submit", this.handleSubmit);
    this.win.removeEventListener("popstate", this.handlePopState);
  }

  private async boot(): Promise<void> {
    this.stopPolling();
    this.table = null;
    this.game = null;
    this.invitationToken = null;
    this.busy = false;
    this.notice = null;
    this.pollError = null;
    this.screen = { kind: "loading" };
    this.render();

    this.session = loadSession(this.win.localStorage);
    this.client.setToken(this.session?.access_token ?? null);

    try {
      this.protocol = await this.client.protocol();
    } catch (error) {
      this.showFatal("Cannot reach the server", errorMessage(error));
      return;
    }

    const compatibility = checkProtocol(this.protocol, this.config.wireVersion);
    if (!compatibility.compatible) {
      this.showFatal("Incompatible server protocol", compatibility.message);
      return;
    }
    if (!this.protocol.game_types.includes(RPS_GAME_TYPE)) {
      this.showFatal(
        "Unsupported server",
        "The server does not advertise the rock_paper_scissors reference game.",
      );
      return;
    }

    if (!this.session) {
      const initData = readTelegramInitData(this.win);
      if (initData) {
        const authenticated = await this.authenticate(initData, true);
        if (!authenticated) {
          return;
        }
      }
    }

    if (!this.session) {
      this.screen = { kind: "auth" };
      this.render();
      return;
    }

    await this.resolveRoute();
  }

  private async authenticate(initData: string, renderFailure: boolean): Promise<boolean> {
    try {
      const session = await this.telegramAuth.authenticate(initData);
      this.session = session;
      this.client.setToken(session.access_token);
      saveSession(this.win.localStorage, session);
      return true;
    } catch (error) {
      if (renderFailure) {
        this.screen = { kind: "auth", message: errorMessage(error) };
        this.render();
      }
      return false;
    }
  }

  private async resolveRoute(): Promise<void> {
    this.stopPolling();
    if (!this.session) {
      this.screen = { kind: "auth" };
      this.render();
      return;
    }
    const route = parseRoute(this.win.location.pathname);
    switch (route.name) {
      case "home":
        this.screen = { kind: "home" };
        this.render();
        return;
      case "join":
        await this.joinTable(route.code);
        return;
      case "table":
        await this.loadTable(route.id);
        return;
      case "not_found":
        this.screen = { kind: "not-found" };
        this.render();
        return;
    }
  }

  private async joinTable(token: string): Promise<void> {
    this.screen = { kind: "joining", code: token };
    this.render();
    try {
      const table = await this.client.acceptInvitation(token);
      this.win.history.replaceState({}, "", `/tables/${encodeURIComponent(table.table_id)}`);
      await this.loadTable(table.table_id);
    } catch (error) {
      if (this.handleUnauthorized(error)) {
        return;
      }
      this.screen = { kind: "join-error", code: token, message: errorMessage(error) };
      this.render();
    }
  }

  private async loadTable(tableId: string): Promise<void> {
    this.stopPolling();
    this.screen = { kind: "loading" };
    this.table = null;
    this.game = null;
    this.invitationToken = null;
    this.busy = false;
    this.notice = null;
    this.pollError = null;
    this.render();
    try {
      const table = await this.client.getTable(tableId);
      const game = await this.resolveVisibleGame(table, null);
      let invitationToken: string | null = null;
      if (
        this.session &&
        table.organizer_id === this.session.user.id &&
        table.status === "open"
      ) {
        invitationToken = await this.loadLatestInvitationToken(table.table_id);
      }
      this.table = table;
      this.game = game;
      this.invitationToken = invitationToken;
      this.renderTable();
      this.schedulePoll();
    } catch (error) {
      if (this.handleUnauthorized(error)) {
        return;
      }
      this.showFatal("Cannot load table", errorMessage(error));
    }
  }

  private async loadLatestInvitationToken(tableId: string): Promise<string | null> {
    try {
      const list = await this.client.listInvitations(tableId);
      const last = list.invitations[list.invitations.length - 1];
      return last ? last.token : null;
    } catch (error) {
      if (error instanceof ContractError && error.status === 401) {
        throw error;
      }
      return null;
    }
  }

  private async resolveVisibleGame(
    table: TableView,
    previousGame: GameView | null,
  ): Promise<GameView | null> {
    if (table.current_game_id) {
      return this.client.getGame(table.table_id, table.current_game_id);
    }
    if (previousGame && (previousGame.status === "resolved" || previousGame.status === "cancelled")) {
      return previousGame;
    }
    const games = await this.client.listGames(table.table_id);
    const last = games[games.length - 1];
    if (!last) {
      return null;
    }
    return this.client.getGame(table.table_id, last.game_id);
  }

  private async createTable(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    if (this.screen.kind === "home") {
      this.screen = { ...this.screen, busy: true, notice: undefined };
    }
    this.render();
    try {
      const table = await this.client.createTable();
      this.win.history.pushState({}, "", `/tables/${encodeURIComponent(table.table_id)}`);
      await this.loadTable(table.table_id);
    } catch (error) {
      this.busy = false;
      if (this.handleUnauthorized(error)) {
        return;
      }
      this.screen = { kind: "home", notice: errorMessage(error), busy: false, inviteValue: "" };
      this.render();
    }
  }

  private async createInvitation(): Promise<void> {
    if (
      this.busy ||
      !this.table ||
      !this.session ||
      this.table.organizer_id !== this.session.user.id ||
      this.table.status !== "open"
    ) {
      return;
    }
    const tableId = this.table.table_id;
    this.busy = true;
    this.notice = null;
    this.renderTable();
    try {
      const invitation = await this.client.createInvitation(tableId);
      this.busy = false;
      if (!this.table || this.table.table_id !== tableId) {
        return;
      }
      this.invitationToken = invitation.token;
      this.renderTable();
    } catch (error) {
      this.busy = false;
      if (this.handleUnauthorized(error)) {
        return;
      }
      if (error instanceof ContractError && error.status === 409) {
        await this.refreshTableQuietly(tableId);
      }
      this.notice = errorMessage(error);
      this.renderTable();
    }
  }

  private async createGame(gameType: string): Promise<void> {
    if (
      this.busy ||
      !this.table ||
      !this.session ||
      this.table.organizer_id !== this.session.user.id ||
      this.table.status !== "open"
    ) {
      return;
    }
    const tableId = this.table.table_id;
    this.busy = true;
    this.notice = null;
    this.renderTable();
    try {
      const game = await this.client.createGame(tableId, gameType);
      this.busy = false;
      if (!this.table || this.table.table_id !== tableId) {
        return;
      }
      this.applyGame(game);
      this.renderTable();
      this.schedulePoll();
    } catch (error) {
      this.busy = false;
      if (this.handleUnauthorized(error)) {
        return;
      }
      if (error instanceof ContractError && error.status === 409) {
        await this.refreshTableQuietly(tableId);
      }
      this.notice = errorMessage(error);
      this.renderTable();
    }
  }

  private async joinGame(): Promise<void> {
    if (this.busy || !this.table || !this.game || this.game.status !== "open") {
      return;
    }
    if (this.game.you.role === "player") {
      return;
    }
    const tableId = this.table.table_id;
    const gameId = this.game.game_id;
    this.busy = true;
    this.notice = null;
    this.renderTable();
    try {
      const game = await this.client.joinGame(tableId, gameId);
      this.busy = false;
      if (!this.table || this.table.table_id !== tableId) {
        return;
      }
      this.applyGame(game);
      this.renderTable();
      this.schedulePoll();
    } catch (error) {
      this.busy = false;
      if (this.handleUnauthorized(error)) {
        return;
      }
      if (error instanceof ContractError && error.status === 409) {
        await this.refreshTableQuietly(tableId);
      }
      this.notice = errorMessage(error);
      this.renderTable();
    }
  }

  private async startGame(): Promise<void> {
    if (
      this.busy ||
      !this.table ||
      !this.game ||
      !this.session ||
      this.game.status !== "open" ||
      this.table.organizer_id !== this.session.user.id
    ) {
      return;
    }
    const tableId = this.table.table_id;
    const gameId = this.game.game_id;
    this.busy = true;
    this.notice = null;
    this.renderTable();
    try {
      const game = await this.client.startGame(tableId, gameId);
      this.busy = false;
      if (!this.table || this.table.table_id !== tableId) {
        return;
      }
      this.applyGame(game);
      this.renderTable();
      this.schedulePoll();
    } catch (error) {
      this.busy = false;
      if (this.handleUnauthorized(error)) {
        return;
      }
      if (error instanceof ContractError && error.status === 409) {
        await this.refreshTableQuietly(tableId);
      }
      this.notice = errorMessage(error);
      this.renderTable();
    }
  }

  private async choose(choice: string): Promise<void> {
    if (this.busy || !this.table || !this.game || this.game.status !== "active") {
      return;
    }
    if (this.game.you.role !== "player") {
      return;
    }
    const tableId = this.table.table_id;
    const gameId = this.game.game_id;
    this.busy = true;
    this.notice = null;
    this.renderTable();
    try {
      const game = await this.client.submitChoice(tableId, gameId, choice);
      this.busy = false;
      if (!this.table || this.table.table_id !== tableId) {
        return;
      }
      this.applyGame(game);
      this.renderTable();
      this.schedulePoll();
    } catch (error) {
      this.busy = false;
      if (this.handleUnauthorized(error)) {
        return;
      }
      if (error instanceof ContractError && error.status === 409) {
        await this.refreshTableQuietly(tableId);
      }
      this.notice = errorMessage(error);
      this.renderTable();
    }
  }

  private applyGame(game: GameView): void {
    this.game = game;
    if (this.table) {
      this.table = {
        ...this.table,
        current_game_id:
          game.status === "open" || game.status === "active" ? game.game_id : null,
      };
    }
  }

  private async refreshTableQuietly(tableId: string): Promise<boolean> {
    try {
      const table = await this.client.getTable(tableId);
      if (!this.table || this.table.table_id !== tableId) {
        return false;
      }
      const game = await this.resolveVisibleGame(table, this.game);
      this.table = table;
      this.game = game;
      this.pollError = null;
      return true;
    } catch (error) {
      this.handleUnauthorized(error);
      return false;
    }
  }

  private async retryAuth(): Promise<void> {
    const initData = readTelegramInitData(this.win);
    if (!initData) {
      this.screen = {
        kind: "auth",
        message: "Open this page inside Telegram to sign in.",
      };
      this.render();
      return;
    }
    this.screen = { kind: "loading" };
    this.render();
    const authenticated = await this.authenticate(initData, true);
    if (authenticated) {
      await this.resolveRoute();
    }
  }

  private handleUnauthorized(error: unknown): boolean {
    if (!(error instanceof ContractError) || error.status !== 401) {
      return false;
    }
    this.stopPolling();
    this.session = null;
    this.table = null;
    this.game = null;
    this.invitationToken = null;
    this.busy = false;
    this.client.setToken(null);
    clearSession(this.win.localStorage);
    this.screen = {
      kind: "auth",
      message: "Your session expired. Open this page in Telegram to sign in again.",
    };
    this.render();
    return true;
  }

  private async copyInvite(button: HTMLElement): Promise<void> {
    const token = this.invitationToken;
    const fallbackUrl = token
      ? buildInviteUrl(this.config.publicUrl, this.win.location.origin, token)
      : "";
    const url = button.dataset.inviteUrl ?? fallbackUrl;
    if (!url) {
      return;
    }
    const input = this.root.querySelector<HTMLInputElement>("#invite-link");
    try {
      if (this.win.navigator.clipboard?.writeText) {
        await this.win.navigator.clipboard.writeText(url);
      } else {
        input?.select();
        this.win.document.execCommand?.("copy");
      }
      button.textContent = "Copied";
      this.win.setTimeout(() => {
        if (button.isConnected) {
          button.textContent = "Copy link";
        }
      }, 1500);
    } catch {
      input?.select();
      button.textContent = "Select & copy";
    }
  }

  private readonly handleClick = (event: Event): void => {
    const target = event.target as Element | null;
    const actionElement = target?.closest?.("[data-action]") as HTMLElement | null;
    if (actionElement) {
      if (actionElement.hasAttribute("disabled")) {
        return;
      }
      const action = actionElement.dataset.action;
      switch (action) {
        case "retry-boot":
          void this.boot();
          return;
        case "retry-route":
          void this.resolveRoute();
          return;
        case "retry-auth":
          void this.retryAuth();
          return;
        case "create-table":
          void this.createTable();
          return;
        case "create-invite":
          void this.createInvitation();
          return;
        case "create-game": {
          const gameType = actionElement.dataset.gameType;
          if (gameType) {
            void this.createGame(gameType);
          }
          return;
        }
        case "join-game":
          void this.joinGame();
          return;
        case "start-game":
          void this.startGame();
          return;
        case "choose": {
          const choice = actionElement.dataset.choice;
          if (choice) {
            void this.choose(choice);
          }
          return;
        }
        case "copy-invite":
          void this.copyInvite(actionElement);
          return;
        default:
          return;
      }
    }

    const link = target?.closest?.("a[data-nav]") as HTMLAnchorElement | null;
    if (link) {
      event.preventDefault();
      this.navigate(link.getAttribute("href") ?? "/");
      void this.resolveRoute();
    }
  };

  private readonly handleSubmit = (event: Event): void => {
    const form = (event.target as Element | null)?.closest?.(
      'form[data-form="join"]',
    ) as HTMLFormElement | null;
    if (!form) {
      return;
    }
    event.preventDefault();
    const input = form.querySelector<HTMLInputElement>('input[name="invite"]');
    const value = input?.value ?? "";
    const code = extractInviteCode(value);
    if (!code) {
      if (this.screen.kind === "home") {
        this.screen = {
          ...this.screen,
          notice: "Enter a valid invite link or code.",
          inviteValue: value,
        };
      }
      this.render();
      return;
    }
    this.navigate(`/join/${encodeURIComponent(code)}`);
    void this.resolveRoute();
  };

  private readonly handlePopState = (): void => {
    void this.resolveRoute();
  };

  private navigate(path: string): void {
    this.win.history.pushState({}, "", path);
  }

  private schedulePoll(): void {
    this.stopPolling();
    if (this.disposed || this.pollIntervalMs <= 0 || !this.table || this.screen.kind !== "table") {
      return;
    }
    this.pollTimer = this.win.setTimeout(() => {
      void this.poll();
    }, this.pollIntervalMs);
  }

  private stopPolling(): void {
    if (this.pollTimer !== null) {
      this.win.clearTimeout(this.pollTimer);
      this.pollTimer = null;
    }
  }

  private async poll(): Promise<void> {
    this.pollTimer = null;
    if (this.disposed || !this.table || this.screen.kind !== "table") {
      return;
    }
    if (this.busy || this.win.document.hidden) {
      this.schedulePoll();
      return;
    }
    const tableId = this.table.table_id;
    try {
      const table = await this.client.getTable(tableId);
      if (this.disposed || !this.table || this.table.table_id !== tableId || this.screen.kind !== "table") {
        return;
      }
      const game = await this.resolveVisibleGame(table, this.game);
      if (this.disposed || !this.table || this.table.table_id !== tableId || this.screen.kind !== "table") {
        return;
      }
      const changed =
        JSON.stringify({ table, game }) !== JSON.stringify({ table: this.table, game: this.game });
      const hadError = this.pollError !== null;
      this.table = table;
      this.game = game;
      this.pollError = null;
      if (changed || hadError) {
        this.renderTable();
      }
    } catch (error) {
      if (this.handleUnauthorized(error)) {
        return;
      }
      if (this.screen.kind === "table" && this.table?.table_id === tableId) {
        const message = errorMessage(error);
        if (this.pollError !== message) {
          this.pollError = message;
          this.renderTable();
        }
      }
    } finally {
      if (!this.disposed && this.screen.kind === "table" && this.table?.table_id === tableId) {
        this.schedulePoll();
      }
    }
  }

  private renderTable(): void {
    if (!this.table || !this.session) {
      return;
    }
    this.screen = {
      kind: "table",
      table: this.table,
      game: this.game,
      invitationToken: this.invitationToken,
      busy: this.busy,
      pollError: this.pollError,
      notice: this.notice,
    };
    this.render();
  }

  private render(): void {
    if (this.disposed) {
      return;
    }
    const ctx: ViewContext = {
      config: this.config,
      origin: this.win.location.origin,
      protocol: this.protocol,
      session: this.session,
    };
    this.root.innerHTML = renderScreen(this.screen, ctx);
    this.decorateQr();
  }

  private decorateQr(): void {
    if (this.screen.kind !== "table") {
      return;
    }
    const container = this.root.querySelector<HTMLElement>(".invite-qr");
    if (!container) {
      return;
    }
    const url = container.dataset.inviteUrl;
    if (!url) {
      return;
    }
    const cached = this.qrCache.get(url);
    if (cached) {
      container.innerHTML = cached;
      return;
    }
    void this.qrRenderer(url)
      .then((svg) => {
        this.qrCache.set(url, svg);
        if (this.disposed) {
          return;
        }
        const current = this.root.querySelector<HTMLElement>(".invite-qr");
        if (current && current.dataset.inviteUrl === url) {
          current.innerHTML = svg;
        }
      })
      .catch(() => {
        if (this.disposed) {
          return;
        }
        const current = this.root.querySelector<HTMLElement>(".invite-qr");
        if (current && current.dataset.inviteUrl === url) {
          current.innerHTML = '<span class="qr-placeholder">QR unavailable</span>';
        }
      });
  }

  private showFatal(title: string, message: string): void {
    this.screen = { kind: "fatal", title, message };
    this.render();
  }
}
