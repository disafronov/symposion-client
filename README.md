# symposion-client

Mobile-first **Godot Web** client for Symposion tables and generic requests.

The client authenticates through an identity integration channel, lets a user
create a table, invite people by link or QR code, join a table, compose and answer
generic requests, and reconnect to current table and request state. Hosts can
compose requests manually or from a bundled declarative host-side profile; the
permanent, free rock-paper-scissors profile is only a bundled artifact over the
same generic request API. Participants receive self-contained authorized requests
and never load profiles.

The client is deliberately thin: it renders recipient-specific state returned by
the authoritative server and submits user intentions. It never calculates
permissions, results, winners or outcomes locally.

## Runtime and architecture

- **Godot 4.7.2 Web export** (`project.godot`, `src/`, `export_presets.cfg`):
  the application UI and logic run in Godot; the Web export produces the HTML,
  wasm, pck and JS shell assets in `dist/`. Bundled profile artifacts under
  `profiles/` are included in the exported pack.
- **Browser integration boundary** (`src/browser_bridge.gd`,
  `src/web_bridge.gd`, `web/symposion.js`): a small GDScript boundary supplies
  configuration, history paths, browser storage, Telegram Mini App launch data
  and QR rendering. `web/symposion.js` is browser plumbing, not an application
  runtime; `web/vendor/qrcode.js` is a bundled MIT QR encoder.
- **Domain adapter** (`src/contract/`): consumes the published Symposion `/api/v3`
  wire protocol (wire version 3, pinned contract dependency release `v4.0.0`,
  contract version `3.0.0`). The pinned contract snapshot lives in `contract/`
  and `src/contract/contract_metadata.gd` is generated from its OpenAPI
  `ProtocolInfo.wire_version.const`, canonical `/api/v3/protocol` endpoint and
  exact dependency release tag; the client has no runtime network dependency
  for metadata. It validates `GET /api/v3/protocol`, validates recipient
  replies, ignores unknown fields, tolerates future field types and visibility
  identifiers safely, and maps error codes and conflict reasons. It never sees
  Telegram data.
- **Host profile tooling** (`src/profiles/profile_toolkit.gd`): generic
  host-side artifact loader and request composer. It loads declarative profile
  JSON files from `res://profiles` and validates `request_template`,
  `host_participation` and `minimum_recipients` using the same generic request
  content shapes as `CreateRequestRequest`. Composition emits an ordinary
  generic request payload with no profile discriminator; servers never retrieve
  or execute profiles, and participants never load them.
- **Bundled profile artifacts** (`profiles/`): `profiles/rock_paper_scissors.json`
  is a separate built-in declarative artifact with `host_participation:
  "optional"`, `minimum_recipients: 2`, one `single_choice` field (`rock`,
  `paper`, `scissors`) and `hidden_until_reveal` visibility. It is not
  database-backed and there is no profile retrieval API.
- **Identity integration channel** (`src/integrations/auth_channel.gd`,
  `src/integrations/telegram.gd`): `AuthChannel` is the boundary; Telegram is
  one implementation channel that reads `initData` and exchanges it at the fixed
  integration endpoint for an opaque bearer token. Telegram is an integration
  channel, not the domain boundary: domain requests use only
  `Authorization: Bearer <token>`. The exchange endpoint is
  `POST /api/v1/auth/telegram`. On every Telegram launch the current `initData`
  is verified by the server before any stored bearer is reused; a stored session
  is bound to its `user.id` and is never used for a different account or when
  the launch credential is missing or invalid.
- **State refresh**: request/response snapshots. The table view polls the server
  (every 2 seconds in `src/main.gd`) and refreshes table, request list and the
  selected request view. Hidden response content remains private to its
  submitter until explicit host reveal; reveal is atomic on the server and
  visible to all authorized readers. Session epoch and request-detail guards
  discard stale in-flight results.
- **Reconnect and session recovery**: the session is persisted through browser
  storage; a reload reads the current table, request summaries and selected
  request history. Outside Telegram a stored session is reused on reload;
  inside Telegram the launch credential is always verified first. A failed or
  expired Telegram credential clears the stored bearer and shows relaunch
  instructions. A `Reset session` control is available at the bottom of every
  screen; it clears the bearer and account-specific UI, polling and in-flight
  state while preserving a pending invitation, then re-authenticates with the
  current credential. Invite links use path routes
  (`/join/<public_id>/<token>`, `/tables/<table_id>`) as the web fallback so
  Telegram launch hash data is not conflicted, or configurable `t.me` Mini App
  deep links with a `startapp` invitation payload. Legacy token-only
  `/join/<token>` and `join_` payload links remain accepted.

Routes: `/` (home table list and create table), `/join/<public_id>/<token>`
(accept invitation; legacy `/join/<token>` accepted), `/tables/<table_id>`
(table name/rename, members, invitation/QR, requests and host composition).

## Home UX

- The Home screen keeps the `Symposion` heading and a concise game-independent
  description.
- Existing open tables are the first functional content, with no `My tables`
  heading and no empty-section or empty-state message. Loading, error and retry
  states remain distinct from an empty result.
- `Create a table` immediately follows the table list, or the heading when the
  user has no open tables.
- The manual `Join a table` token/link form was removed. Invitation deep links,
  Telegram `startapp` payloads and QR join handling remain supported for both
  browser and Telegram flows.
- `Reset session` is visually secondary at the bottom of the screen and remains
  available on normal and error screens.
- The scroll viewport spans the available app viewport width, so the vertical
  scrollbar aligns with its right edge; cards and fixed header/footer chrome
  retain their horizontal padding independently of the scrollbar.

## Protocol behavior

- The client implements wire protocol **version 3** (`/api/v3`) against pinned
  contract dependency release **`v4.0.0`** (contract version `3.0.0`), using
  the generic table -> request -> response contract:
  - table roles are `host` and `member`; member lists mark the host as
    `[Host]`. The marker is presentation only. Each table view has an editable
    `name` (default `Table`) and an immutable non-secret `public_id` rendered as
    `{name} ({public_id})`. The host renames open tables with
    `POST /api/v3/tables/{table_id}/rename` and `{"name":"..."}`;
  - Home lists the authenticated user's open tables from `GET /api/v3/tables`
    ordered oldest first, showing the caller's role (`Host` or `Member`) and
    status (`Open`), and opens `/tables/{table_id}` directly without an
    invitation;
  - invitation links include the non-secret `public_id` so a link can be
    correlated with its table (`/join/<public_id>/<token>` and a versioned
    `join2_` Telegram `startapp` payload); invitation authorization still uses
    only the opaque invitation token, and existing token-only `/join/<token>`
    and `join_` links remain valid;
  - generic requests have explicit authorized `recipients`, self-contained
    `title` and `content`, ordered typed `fields`, and `response_visibility`
    (`hidden_until_reveal` or `host_visible`). Version 3 fields are
    `single_choice` and `free_text`. Response content is a JSON object keyed by
    the declared field keys. There is no game, session, player, round or profile
    discriminator;
  - request lifecycle statuses are `open`, `closed`, `revealed` and `cancelled`.
    Collection closure, atomic reveal and cancellation are distinct host
    actions. The first accepted response is locked; identical retry while open
    is idempotent and different content returns `409 response_locked`. Late
    retry after closure/reveal/cancellation returns `409 request_state_invalid`.
  - visibility is server-filtered per requester. Under `hidden_until_reveal`
    response content is visible only on the submitter's own entry until reveal,
    including to the host. Under `host_visible` the host may read submitted
    content immediately while other recipients see only their own until reveal.
    Cancellation never newly discloses hidden content. The client shows no
    computed winner or outcome;
  - the host is a recipient only when explicitly included and then answers under
    identical rules. A non-recipient host keeps host authority for close,
    reveal and cancel but receives no submit action;
  - participants receive self-contained requests, read title/content/fields,
    submit one response and see a recorded confirmation without waiting for
    other participants or opening a separate game/join flow;
  - hosts compose manually or from a bundled profile. Both create the same
    ordinary generic request payload. A host-side profile keeps the host
    participation control visible in `optional` (editable), `required` (checked
    and disabled) and `prohibited` (unchecked and disabled) states, with the
    profile explanation shown when present. `minimum_recipients` is enforced
    during composition;
  - repeated requests at the same table are plain new requests with no game
    restart or table recreation; no cross-request response leakage.
- Table membership actions are explicit and distinct from Home navigation:
  - a non-host member leaves with
    `DELETE /api/v3/tables/{table_id}/members/{participant_id}` using their own
    participant ID; the client navigates home and clears table/request context
    only after the server confirms;
  - the host closes the table with `POST /api/v3/tables/{table_id}/close` after an
    explicit confirmation; closing is terminal, revokes invitations and cancels
    open or closed requests; the host cannot leave and must close instead;
  - after a successful close, a remote closure observed by a participant, or
    direct navigation to a closed table, the client clears table, request and
    invitation state, replaces the route with Home, refreshes the table list
    and shows a table-closed notice. Session epoch guards discard stale in-flight
    responses and polling cannot restore the closed table. Cancelling or closing
    a single request alone keeps everyone on the open table;
  - the Home control only navigates and never leaves the table.
- At startup the client calls public `GET /api/v3/protocol` and verifies
  `wire_version` matches the client protocol version (`3`), and that the known
  `single_choice` / `free_text` field types and `hidden_until_reveal` /
  `host_visible` response visibilities are advertised. A mismatch fails closed.
- Unknown JSON fields, unknown future field types, unknown response visibility
  modes, unknown error codes and unknown conflict reasons are handled safely
  without misinterpreting known behavior. Requests with an unknown field type or
  visibility render a safe unsupported notice and no submit control. Conflict
  responses require a reason, and unknown reasons fall back to the server
  diagnostic message.
- Table member entries preserve the additive Telegram `display_name` and
  nullable `username` profile fields when present. Member lists and response
  entries render display names and usernames with safe `You`/raw-id fallbacks.

## Configuration

Runtime configuration is generated by the container entrypoint into
`/config.js`; no rebuild is needed to change deployment values.

| Environment variable | Required | Default | Meaning |
| --- | --- | --- | --- |
| `SYMPOSION_SERVER_URL` | No | empty (same origin) | Base URL of the Symposion server, without `/api/v3`. Example: `https://symposion.example`. When empty, the browser calls its own origin. |
| `SYMPOSION_TELEGRAM_APP_URL` | No | empty (web fallback) | Telegram Mini App base link: `https://t.me/<botusername>` for a Main Mini App or `https://t.me/<botusername>/<app_short_name>` for a named Mini App. When set, invite links and QR codes use `<base>?startapp=join2_<base64url(payload)>` containing the invitation token and public table identifier; when empty, HTTPS web invite links (`/join/<public_id>/<token>`) are used. Legacy token-only links remain accepted. |

The container listens on port `8080` as unprivileged user `101` and exposes
`GET /healthz` for liveness/readiness probes. Runtime values are validated by
the entrypoint; invalid characters or whitespace stop the container with an error.

### Deployment contract and tenant coordination

`SYMPOSION_SERVER_URL` empty plus an ingress that routes `/api` to
`symposion-server`, with all other paths to `symposion-client`, is the intended
same-origin deployment. The stable `/api` namespace covers versioned wire
routes (`/api/v3/...`) and the fixed Telegram auth route
(`/api/v1/auth/telegram`); operational `/healthz` and `/readyz` probes remain
outside the application API namespace. This preserves the existing container
contract used by `flux2-tenant-disafronov#10`:

- port `8080`, UID/GID `101`, `/healthz`;
- optional `SYMPOSION_SERVER_URL` and `SYMPOSION_TELEGRAM_APP_URL`;
- static Web export served by nginx, same-origin server routes.

The ingress route moves from the legacy `/v3` prefix to `/api`, so the client
release must be coordinated with the server and ingress rollout; the server may
keep legacy `/v3` routes during rolling migration until consumers move to
`/api/v3`. If the server is deployed on a separate origin, that server must
allow CORS from the client origin (including the `Authorization` header and
JSON content type).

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
   authorization remains server-side and the `/api/v3` domain contract is unchanged.

#### Session isolation and recovery

Telegram Mini App accounts on the same phone can share origin `localStorage`.
The client therefore treats the stored bearer as untrusted until the current
launch identity is established:

- when Telegram provides `initData`, or the page runs inside Telegram, the app
  exchanges the credential at the auth endpoint before using or keeping a
  session; the verified `user.id` replaces any stored session bound to another
  account, and account-specific tables, requests, invitations, profiles,
  polling and in-flight responses are discarded;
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
   (`SYMPOSION_TELEGRAM_APP_URL`, and `SYMPOSION_SERVER_URL` if not same-origin);
   confirm `https://<public>/healthz`.
2. From account A, open the Main Mini App or named app link in Telegram, create
   a table and create an invitation. Confirm Home keeps the `Symposion` heading,
   shows open tables without a `My tables` heading or empty message, has no
   manual join form, and places `Create a table` after the table list. Confirm
   the table heading shows `Table (<public_id>)`, the displayed link and QR
   code use `https://t.me/...?startapp=join2_...`, and the plain web fallback
   `https://<public>/join/<public_id>/<token>` still responds.
3. From a fresh account B, open the invited `t.me` link (or scan the QR code
   with the phone camera) so Telegram launches the Mini App with the start
   parameter. Confirm Telegram sign-in succeeds and the client automatically
   accepts the invitation and shows the table.
4. Re-launch the same link with an existing B session and confirm the
   invitation is accepted once. Navigate back to home and confirm the client
   does not join again. Open a link with a tampered `startapp` value and confirm
   it is ignored rather than routed.
5. As account A, compose a request from the bundled Rock-paper-scissors profile
   with explicit recipients (test host participating and observing) and confirm
   the host participation control reflects the profile capability. Also compose
   a manual request. As account B, confirm no profile or composition UI is
   shown, answer the self-contained request and confirm a recorded confirmation
   appears immediately. Confirm hidden choices stay hidden until account A
   explicitly reveals, and confirm a repeated request works without restarting
   or recreating the table.
6. Open the plain web fallback `/join/<public_id>/<token>` outside Telegram and
   confirm it shows the sign-in prompt instead of authenticating.
7. On the same phone, keep two Telegram accounts signed in and launch the same
   Mini App URL first as account A (create a table and invitation), then as
   account B. Confirm B authenticates as B and never shows A's table, bearer,
   requests or responses; then switch back to A and confirm A authenticates as
   A again. This multi-account WebView storage-sharing check requires a real
   telephone and is not covered by the automated environment.
8. Measure QR-to-interactive and submit-to-confirmation on supported real mobile
   Telegram hosts and report actual device results separately from desktop
   emulation. These device measurements are not available in the automated
   development environment.

## Development

Requires Godot 4.7.2 with Web export templates. GDScript tooling uses
`gdtoolkit==4.5.0` (`gdlint`, `gdformat`); in the lab CI image it is provided by
`ghcr.io/disafronov/godot-ci`.

```sh
make contract-metadata # regenerate src/contract/contract_metadata.gd
make contract-check    # verify pinned metadata, fixtures and profile consistency
make import            # refresh Godot class cache
make test              # run the GDScript test runner
make format-check      # gdformat --check
make lint              # gdlint
make build             # export Web build into dist/ and copy browser helpers
make check-export      # verify the exported Web payload and bundled profile
make all               # checks + build + export verification
```

The pinned contract snapshot is under `contract/` (`contract/SOURCE.md`
records the upstream release, commit and contents). Wire metadata is generated
from `contract/protocol/openapi.json` and `contract/RELEASE`; `make check`
verifies the generated module, fixtures, canonical protocol handshake and
bundled profile against the pinned snapshot.

Set `GODOT`, `GDLINT` and `GDFORMAT` when the tools are not on `PATH` (for
example `uvx --from gdtoolkit==4.5.0 gdlint`).

## Container image

The repository inherits the shared semantic-docker workflow
(`.github/workflows/docker.yml`), which builds and publishes
`ghcr.io/disafronov/symposion-client` for `linux/amd64` and `linux/arm64`.
The builder stage uses the pinned Godot CI image (`linux/amd64`) to export the
Web build, then the runtime stage serves the static export with the unprivileged
nginx image. The export and nginx containers remain separate from the
authoritative server image. `.github/workflows/check.yml` runs the pinned
contract metadata checks together with `make all` on pull requests and `rc`/`main`
pushes.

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

- pinned contract metadata consistency: the generated `ContractMetadata`
  module, OpenAPI `ProtocolInfo.wire_version.const`, canonical `/api/v3`
  protocol endpoint and exact `v4.0.0` dependency release tag; contract fixtures
  use canonical `/api/v3` paths with no legacy fixture path rewriting and the
  canonical protocol discovery handshake matches the generated capabilities;
- configuration validation, protocol versions, route/invite parsing including
  public table identifiers and legacy token-only links, and Telegram `startapp`
  payload encoding/validation for legacy and current payloads;
- bundled profile discovery and validation, generic declarative composition for
  RPS and future profiles, host participation `optional`/`required`/`prohibited`
  states, minimum recipient constraints, no profile discriminator in payloads,
  and manual/profile payload equivalence;
- session persistence, expiry and corrupt storage handling;
- the `/api/v3` contract adapter: paths, bodies, bearer separation, host/member
  table names, public identifiers and additive member profile fields, generic
  request creation/list/detail, explicit recipients, typed `single_choice` and
  `free_text` fields, response locking, idempotent retry, stale late retry
  rejection, close/reveal/cancel lifecycle, cancellation without disclosure,
  `hidden_until_reveal` and `host_visible` filtering for host/recipient/observer,
  consecutive requests without restart, table closure cancellation and readable
  history, error envelope and conflict reasons, malformed responses, unknown
  fields, future field types and visibilities, unknown error codes/reasons and
  URL encoding;
- Telegram as an isolated identity channel, launch start-parameter parsing and
  QR rendering;
- app state flows: Telegram channel auth, cross-account A to B to A launches
  with shared storage, same-account launch verification, missing, invalid and
  expired `initData` fail-closed behavior, Telegram invitation deep-link cold
  start, pending invite survival across failed auth and session reset, single
  join after navigation and ignored invalid payload, table creation, table name
  display and host rename, member refresh, invitation/QR with public identifier
  and legacy link compatibility, host profile and manual composition, host as
  recipient and non-recipient, participant submission/confirmation, reveal and
  visibility, repeated requests, reconnect from request history, stale request
  selection and poll protection, session expiry and 401 re-authentication
  recovery, explicit session reset clearing account state including profiles
  and ignoring in-flight poll results, member leave, host leave guard and close
  returning to the home table list, remote table closure for participants,
  closed direct route redirect, request-only cancellation keeping the open
  table, polling recovery and home table list states;
- UI screens: Home layout with the `Symposion` heading, no `My tables` heading
  or empty-state message, Create table placement and no manual join form,
  always-available secondary `Reset session` at the bottom, table name with
  public identifier heading, `[Host]` member marker, host rename input/button,
  bundled profile cards with host participation and recipient controls
  (including disabled fixed states with explanation), manual field/recipient
  composition, participant request rendering with `single_choice`/`free_text`
  inputs and recorded confirmation, host-only close/reveal/cancel actions,
  hidden and host-visible response rendering without outcomes, safe unknown
  field type/visibility rendering, closed table return and table-closed notice,
  invite section toggle persistence, invite link/QR with web fallback and
  Telegram deep-link targets, member profile rendering with fallbacks,
  scrollbar alignment with the viewport edge and preserved content/chrome
  padding, and auth/fatal/join-error screens.

Docker Engine is not required for `make test`; the export can be checked
locally with `make build check-export`, while image publication is left to the
inherited workflow. Docker Engine is unavailable in this development
environment, so Docker-dependent checks were not run locally.
