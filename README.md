# symposion-client

Mobile-first **Godot Web** client for Symposion tables and the permanent, free
rock-paper-scissors reference scenario.

The client authenticates through an identity integration channel, lets a user
create a table, invite people by link or QR code, join a table, select
rock-paper-scissors, join as a player, submit a private choice, wait for the
organizer to explicitly reveal every choice, view all revealed choices, reconnect
and play again at the same table. The organizer plays under the same game rules
as every other player and performs the reveal as an organizer operation.

The client is deliberately thin: it renders recipient-specific state returned
by the authoritative server and submits user intentions. It never calculates
winners, outcomes, permissions or RPS rules locally. The server records the
submitted choices and has no winner/outcome calculation.

## Runtime and architecture

- **Godot 4.7.2 Web export** (`project.godot`, `src/`, `export_presets.cfg`):
  the application UI and logic run in Godot; the Web export produces the HTML,
  wasm, pck and JS shell assets in `dist/`.
- **Browser integration boundary** (`src/browser_bridge.gd`,
  `src/web_bridge.gd`, `web/symposion.js`): a small GDScript boundary supplies
  configuration, history paths, browser storage, Telegram Mini App launch data
  and QR rendering. `web/symposion.js` is browser plumbing, not an application
  runtime; `web/vendor/qrcode.js` is a bundled MIT QR encoder.
- **Domain adapter** (`src/contract/`): consumes the published Symposion `/v1`
  wire protocol (wire version 1, pinned published contract release `v1.1.0`,
  contract version `1.1.0`). It validates `GET /v1/protocol`, validates
  recipient replies, ignores unknown fields, and maps error codes and conflict
  reasons. It never sees Telegram data.
- **Identity integration channel** (`src/integrations/auth_channel.gd`,
  `src/integrations/telegram.gd`): `AuthChannel` is the boundary; Telegram is
  one implementation channel that reads `initData` and exchanges it at the
  fixed integration endpoint for an opaque bearer token. Telegram is an
  integration channel, not the domain boundary: domain requests use only
  `Authorization: Bearer <token>`. The exchange endpoint is `POST /api/v1/auth/telegram`.
  On every Telegram launch the current `initData` is verified by the server
  before any stored bearer is reused; a stored session is bound to its
  `user.id` and is never used for a different account or when the launch
  credential is missing or invalid.
- **State refresh**: request/response snapshots. The table view polls the
  server (every 2 seconds in `src/main.gd`) and fetches the current or latest
  game view. Choices are private before explicit organizer
  reveal; reveal is atomic on the server and visible to all authorized table
  members. The client never renders another player's choice before reveal.
- **Reconnect and session recovery**: the session is persisted through browser
  storage; a reload reads the current table and resolves the active game or
  latest game history for the revealed result. Outside Telegram a stored
  session is reused on reload; inside Telegram the launch credential is always
  verified first. A failed or expired Telegram credential clears the stored
  bearer and shows relaunch instructions. A `Reset session` control is
  available from every screen; it clears the bearer and account-specific UI,
  polling and in-flight state while preserving a pending invitation, then
  re-authenticates with the current credential. Invite links use path routes
  (`/join/<public_id>/<token>`, `/tables/<table_id>`) as the web fallback so
  Telegram launch hash data is not conflicted, or configurable `t.me` Mini App
  deep links with a `startapp` invitation payload. Legacy token-only
  `/join/<token>` and `join_` payload links remain accepted.

Routes: `/` (create or join), `/join/<public_id>/<token>` (accept invitation;
legacy `/join/<token>` accepted), `/tables/<table_id>` (table name/rename,
members, invitation/QR and game state).

## Protocol behavior

- The client implements wire protocol **version 1** (`/v1`) against published
  contract release **`v1.1.0`** (contract version `1.1.0`), including the
  separated table, generic game-session and rock-paper-scissors game-type
  layers:
  - each table view has an editable `name` (default `Table`) and an immutable,
    non-secret `public_id` (for example `A7F2`). The client renders them as
    `{name} ({public_id})`, for example `Table (A7F2)` or
    `Friday Games (A7F2)`, and reuses the same label helper for future table
    listings; parentheses are presentation only. The organizer renames open
    tables with `POST /v1/tables/{table_id}/rename` and `{"name":"..."}`;
    names are trimmed 1-64 character non-unique strings without control
    characters, `400 invalid_request` reports invalid names,
    `403 not_organizer` rejects other members and `409 table_closed` rejects
    closed tables. Other members see the new name on refresh;
  - Home lists the authenticated user's open tables from `GET /v1/tables`
    (`TableList` ordered oldest first). The list is refreshed on every Home
    entry and after leaving or closing a table; it shows loading, empty and
    error states (with retry), renders each entry as `{name} ({public_id})`
    with the caller's table role (`Organizer` or `Member`) and table status
    (`Open`), and selects directly into `/tables/{table_id}` without an
    invitation. Membership is never taken from browser-local storage: closed
    tables, departed memberships and other users' tables appear only as
    excluded by the authoritative server response;
  - invitation links include the non-secret `public_id` so a link can be
    correlated with its table (`/join/<public_id>/<token>` and a versioned
    `join2_` Telegram `startapp` payload); invitation authorization still uses
    only the opaque invitation token, and existing token-only `/join/<token>`
    and `join_` links remain valid;
  - `game_type` is an explicit discriminator; generic game status values are
    `open`, `active`, `completed` and `cancelled`. Game-type action requests
    include `game_type: "rock_paper_scissors"` together with `action` and
    `choice`;
  - two or more players with no fixed maximum; the organizer may play on equal
    terms or remain an observer;
  - organizer table authority is independent of game role: an observing
    organizer can reveal but cannot submit a player action (`403 not_a_player`);
    a non-organizer player or observer cannot reveal (`403 not_organizer`);
  - three choice controls: Rock, Paper and Scissors;
  - submitted choices remain private until explicit organizer reveal, even when
    every player has already submitted; the game stays `active`;
  - `POST /v1/tables/{table_id}/games/{game_id}/reveal` is organizer-only and
    moves the game atomically to generic terminal status `completed`, the
    revealed state for RPS; every authorized table member sees every submitted
    choice; the client shows no winner or outcome;
  - repeat play creates a new game at the same table.
- Table membership actions are explicit and distinct from Home navigation:
  - a non-organizer member can leave with `DELETE
    /v1/tables/{table_id}/members/{participant_id}` using their own participant
    ID; the client navigates home and clears the table context only after the
    server confirms, and contract conflicts such as `active_game_member` keep
    the member on the table with a diagnostic notice;
  - the organizer can close the table with `POST /v1/tables/{table_id}/close`
    after an explicit confirmation; closing is terminal, revokes invitations and
    cancels open or active games on the server; the organizer cannot leave and
    must close instead (there is no organizer transfer);
  - after a successful close, a remote closure observed by a participant, or
    direct navigation to a closed table, the client clears table, game and
    invitation state, replaces the route with Home, refreshes My tables and
    shows a table-closed notice instead of a closed table or cancelled game
    screen. Session epoch guards discard stale in-flight responses and polling
    cannot restore the closed table. Closing or cancelling a game alone keeps
    everyone on the open table;
  - the Home control only navigates and never leaves the table.
- At startup the client calls public `GET /v1/protocol` and verifies
  `wire_version` matches the client protocol version (`1`) and
  `rock_paper_scissors` is advertised. A mismatch fails closed.
- Unknown JSON fields, unknown future game types (generic fallback view with
  only generic fields), unknown error codes and unknown conflict reasons are
  handled safely without misinterpreting them; only `rock_paper_scissors` is
  offered in the UI. Conflict responses require a reason, and unknown reasons
  fall back to the server diagnostic message.
- Table member entries preserve the additive Telegram `display_name` and
  nullable `username` profile fields when present. Member lists render the
  display name and username instead of opaque participant ids; game player
  labels resolve the same profile data from the table members and fall back to
  `You` for self or the raw id only when the profile is missing.

## Configuration

Runtime configuration is generated by the container entrypoint into
`/config.js`; no rebuild is needed to change deployment values.

| Environment variable | Required | Default | Meaning |
| --- | --- | --- | --- |
| `SYMPOSION_SERVER_URL` | No | empty (same origin) | Base URL of the Symposion server, without `/v1`. Example: `https://symposion.example`. When empty, the browser calls its own origin. |
| `SYMPOSION_TELEGRAM_APP_URL` | No | empty (web fallback) | Telegram Mini App base link: `https://t.me/<botusername>` for a Main Mini App or `https://t.me/<botusername>/<app_short_name>` for a named Mini App. When set, invite links and QR codes use `<base>?startapp=join2_<base64url(payload)>` containing the invitation token and public table identifier; when empty, HTTPS web invite links (`/join/<public_id>/<token>`) are used. Legacy token-only links remain accepted. |

The container listens on port `8080` as unprivileged user `101` and exposes
`GET /healthz` for liveness/readiness probes. Runtime values are validated by
the entrypoint; invalid characters or whitespace stop the container with an error.

### Deployment contract and tenant coordination

`SYMPOSION_SERVER_URL` empty plus an ingress that routes `/v1` and the fixed
Telegram auth path to `symposion-server`, with all other paths to
`symposion-client`, is the intended same-origin deployment. This preserves the
existing container contract used by `flux2-tenant-disafronov#10`:

- port `8080`, UID/GID `101`, `/healthz`;
- optional `SYMPOSION_SERVER_URL` and `SYMPOSION_TELEGRAM_APP_URL`;
- static Web export served by nginx, same-origin server routes.

No tenant manifest change is required for the Godot Web runtime. If the server
is deployed on a separate origin, that server must allow CORS from the client
origin (including the `Authorization` header and JSON content type).

### Telegram Mini App setup

1. Register the Mini App in `@BotFather` and point its URL at the client's
   public URL (root `/`):
   - **Main Mini App**: `/mybots` -> select the bot -> **Bot Settings** ->
     **Configure Mini App** -> **Enable Mini App**, then enter the public URL.
     The deep link base is `https://t.me/<botusername>`.
   - **Named (direct link) Mini App**: `/newapp`, select the bot, choose a
     3-30 character short name (`A-Z`, `a-z`, `0-9`, `_`), and enter the public
     URL. The deep link base is `https://t.me/<botusername>/<app_short_name>`.
   If `@BotFather` requests a domain, set the host of the public URL without
   scheme or path.
2. Set `SYMPOSION_TELEGRAM_APP_URL` to that deep link base to make invitation
   links and QR codes open the Mini App with the invitation payload:
   `<base>?startapp=join2_<base64url(payload)>` carrying the invitation token
   and public table identifier; legacy `join_` token payloads remain accepted.
   Leave it empty to keep normal HTTPS web invite links
   (`/join/<public_id>/<token>`, legacy `/join/<token>`) as the fallback.
3. Make `SYMPOSION_TELEGRAM_BOT_TOKEN` available to the **server**; the server
   validates Telegram `initData` HMAC and freshness and issues session tokens.
   The client image contains no bot token or other secret.
4. The client loads `https://telegram.org/js/telegram-web-app.js` before the
   other integration scripts and sends `Telegram.WebApp.initData` (or
   `tgWebAppData` launch parameter fallback) to the fixed auth endpoint.
   Outside Telegram it shows a sign-in prompt and no bypass.
5. Telegram passes a `startapp` value as
   `Telegram.WebApp.initDataUnsafe.start_param` and the `tgWebAppStartParam` GET
   parameter. `TelegramIntegration` accepts both legacy `join_` payloads with
   unpadded base64url UTF-8 token data and `join2_` payloads carrying the
   invitation token plus non-secret public table identifier, and safely ignores
   malformed payloads. After authentication the app consumes a valid payload
   once and enters the existing join flow, for cold starts and existing
   sessions, without repeating the join on later navigation. Invitation
   authorization remains server-side and the `/v1` domain contract is
   unchanged.

#### Session isolation and recovery

Telegram Mini App accounts on the same phone can share origin `localStorage`.
The client therefore treats the stored bearer as untrusted until the current
launch identity is established:

- when Telegram provides `initData`, or the page runs inside Telegram, the app
  exchanges the credential at the auth endpoint before using or keeping a
  session; the verified `user.id` replaces any stored session bound to another
  account, and account-specific tables, games, invitations, polling and
  in-flight responses are discarded;
- missing, invalid or expired `initData` fails closed: the stored bearer is
  cleared and the sign-in screen explains that the Mini App must be closed and
  reopened from Telegram; clearing Telegram app data or signing out of Telegram
  itself is never required;
- outside Telegram, with no provider credential, a stored session is reused for
  the existing web fallback reload behavior;
- the always-available `Reset session` action clears the stored bearer and all
  account-specific UI, polling and in-flight state while keeping a pending
  invite route or `startapp` invite, then re-runs authentication.

#### Real Telegram smoke test

Run these steps against a deployed HTTPS server and client; they are not
available in the automated development environment:

1. Configure the server bot token and the client environment
   (`SYMPOSION_TELEGRAM_APP_URL`, and
   `SYMPOSION_SERVER_URL` if not same-origin); confirm `https://<public>/healthz`.
2. From account A, open the Main Mini App or named app link in Telegram, create
   a table and create an invitation. Confirm the table heading shows
   `Table (<public_id>)`, the displayed link and QR code use
   `https://t.me/...?startapp=join2_...`, the QR code decodes to the same URL,
   and the plain web fallback
   `https://<public>/join/<public_id>/<token>` still responds. Rename the table
   as organizer and confirm members see `New name (<public_id>)` after
   refresh while `/join/<token>` legacy links still join.
3. From a fresh account B, open the invited `t.me` link (or scan the QR code
   with the phone camera) so Telegram launches the Mini App with the start
   parameter. Confirm Telegram sign-in succeeds and the client automatically
   accepts the invitation and shows the table.
4. Re-launch the same link with an existing B session and confirm the
   invitation is accepted once. Navigate back to home and confirm the client
   does not join again. Open a link with a tampered `startapp` value and confirm
   it is ignored rather than routed.
5. Open the plain web fallback `/join/<public_id>/<token>` outside Telegram and
   confirm it shows the sign-in prompt instead of authenticating.
6. On the same phone, keep two Telegram accounts signed in and launch the same
   Mini App URL first as account A (create a table and invitation), then as
   account B. Confirm B authenticates as B and never shows A's table, bearer or
   private choices; then switch back to A and confirm A authenticates as A
   again. This multi-account WebView storage-sharing check requires a real
   telephone and is not covered by the automated environment.

## Development

Requires Godot 4.7.2 with Web export templates. GDScript tooling uses
`gdtoolkit==4.5.0` (`gdlint`, `gdformat`); in the lab CI image it is provided by
`ghcr.io/disafronov/godot-ci`.

```sh
make import       # refresh Godot class cache
make test         # run the GDScript test runner
make format-check # gdformat --check
make lint         # gdlint
make build        # export Web build into dist/ and copy browser helpers
make check-export # verify the exported Web payload
make all          # checks + build + export verification
```

Set `GODOT`, `GDLINT` and `GDFORMAT` when the tools are not on `PATH` (for
example `uvx --from gdtoolkit==4.5.0 gdlint`).

## Container image

The repository inherits the shared semantic-docker workflow
(`.github/workflows/docker.yml`), which builds and publishes
`ghcr.io/disafronov/symposion-client` for `linux/amd64` and `linux/arm64`.
The builder stage uses the pinned Godot CI image (`linux/amd64`) to export the
Web build, then the runtime stage serves the static export with the unprivileged
nginx image. The export and nginx containers remain separate from the
authoritative server image.

Manual build and run:

```sh
docker build -t symposion-client .
docker run --rm -p 8080:8080 \
  -e SYMPOSION_SERVER_URL=https://symposion.example \
  symposion-client
```

The image serves static assets with security headers, a content security policy
sized for the Godot Web shell (including WebAssembly and the JavaScriptBridge
eval path), cache-revalidation headers and no-store runtime configuration.

## Tests

`make test` runs the dependency-free Godot test runner (`tests/run_tests.gd`):

- configuration validation, protocol versions, route/invite parsing including
  public table identifiers and legacy token-only links, and Telegram `startapp`
  payload encoding/validation for legacy and current payloads;
- session persistence, expiry and corrupt storage handling;
- the `/v1` contract adapter: paths, bodies including the `game_type` action
  discriminator and table rename request, bearer separation, table names,
  public identifiers and additive member profile fields, error envelope and
  conflict reasons, malformed responses, unknown fields, generic future game
  views, unknown error codes/reasons and URL encoding;
- Telegram as an isolated identity channel, launch start-parameter parsing and
  QR rendering;
- app state flows: Telegram channel auth, cross-account A to B to A launches
  with shared storage, same-account launch verification, missing, invalid and
  expired `initData` fail-closed behavior, Telegram invitation deep-link cold
  start, existing session without provider credential, pending invite survival
  across failed auth and session reset, single join after navigation and
  ignored invalid payload, table creation, table name display and organizer
  rename with validation errors, non-organizer and closed-table guards, member
  refresh of the updated name, invitation/QR with public identifier and legacy
  link compatibility, join by link and pasted link, three-player RPS, private
  choices before reveal, explicit organizer reveal, reveal rejection before all
  submissions, organizer table authority independent of game role, no
  winner/outcome fields, repeat play, reconnect from completed history, member
  leave success/conflict, organizer leave guard and close returning to My
  tables, non-organizer close guard, remote table closure for participants,
  closed direct route redirect, game-only cancellation keeping the open table,
  stale in-flight poll protection, session expiry, 401 re-authentication
  recovery, explicit session reset clearing account state and ignoring
  in-flight poll results, and polling recovery;
- UI screens: always-accessible `Reset session` action on normal and error
  screens, table name with public identifier heading, organizer rename
  input/button, three Rock/Paper/Scissors controls, organizer-only reveal and
  start controls (including an observing organizer), non-organizer hiding of
  organizer controls including rename, member leave action and conflict notice,
  organizer close confirmation/cancel/failure flow and table-closed notice back
  on Home, completed choice visualization without outcome calculation, safe
  unknown game-type rendering, Telegram member names and usernames with
  absent-username and missing-profile fallbacks, invite link/QR with web fallback
  and Telegram deep-link targets, My tables states, and auth/fatal/join-error
  screens.

Docker Engine is not required for `make test`; the export can be checked
locally with `make build check-export`, while image publication is left to the
inherited workflow.
