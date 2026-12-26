# Taskaty Social Architecture Blueprint

> **Status:** Research & Architecture Blueprint — Awaiting approval before implementation.  
> **Author:** Eso  
> **Target App:** Taskaty (macOS 14+ native Swift / SwiftUI, English & Arabic localized)  
> **Scope Boundary:** **Part 1** defines the core zero-cost social system (Main Scope). **Part 2** is an explicitly separated **ASIDE / Future Phase** covering live task meetings, timezone scheduling, and secure WebRTC audio/video. No Swift source files are modified by this blueprint.

---

## Scope Separation at a Glance

| Track | Scope | Core Capabilities | Target Phase |
| :--- | :--- | :--- | :--- |
| **Part 1 — Main Social System** | **Core Scope** | **Own-Account-Only** BYO-Cloudflare zero-touch onboarding (single `Connect Cloudflare` OAuth PKCE button, **Zero-Standing-Privilege** immediate `POST /oauth2/revoke` & no `offline_access`, Token Template fallback), direct Host-to-Host P2P Federation (**Sponsored Guest / Friend's Hub removed**), rotatable `uCode` (`TSK-XXXX-XX`), Share Report (Snapshot / Daily Auto / Weekly & Monthly), pre-made nudges, **strict private 1:1 E2EE curated emoji reactions**, & **zero-cost E2EE peer profile avatars (D1 `profile_avatars` + Red-Dot Hover Invitations)** (EN + AR, Variation 1 `Balanced Wings` UI), `CryptoKit` Ed25519 + X25519/AES-GCM E2EE, D1 schema & Worker API | **Phase 1 (Core Rollout)** |
| **Part 2 — Live Meetings & A/V** | **ASIDE / Separate Future Phase** | UTC + IANA timezone scheduling & counter-proposals (USA ↔ UAE DST-safe), zero-cost P2P WebRTC hosted on the user's Cloudflare Worker (free SQLite DO signaling + STUN + optional TLS/443 TURN + 3-tier DPI fallback ladder), browser-launched calls (`NSWorkspace.shared.open`) with scrubbed `#fragment` E2EE room keys | **Phase 2+ (Deferred / Separate Approval)** |

---

# Part 1 — Main Social System (Core Scope)

## 1. Executive Summary & 2026 Platform Comparison Matrix

### Architectural Thesis
Taskaty's social layer runs at **$0/month with no credit card required** by giving **every user their own personal micro-hub** on their **own free Cloudflare account (Workers + D1 SQLite)** — provisioned automatically from inside Taskaty via a single `Connect Cloudflare` button in seconds.

- **Decision — Everyone Uses Their Own Free Cloudflare Account (Sponsored Guest / "Friend's Hub" Removed):** Sponsored guest hosting is **explicitly removed from the main rollout**. Even with end-to-end encrypted payloads, a host operating another user's hub can still observe social-graph and timing metadata (who messages whom, when, and envelope sizes) and unilaterally controls guest availability, quotas, and deletion. Requiring every user to connect their own `$0` no-card Cloudflare account eliminates host-metadata exposure entirely, removes multi-tenant guest-slot complexity, and keeps the UI radically simpler.
- **Zero central SaaS bill or shutdown risk:** Daily reports, nudges, reactions, and friend state never touch a central database. Each personal hub sits inside its owner's own 100,000 req/day Free tier.
- **Zero-trust privacy & zero standing Cloudflare access:** Every payload is end-to-end encrypted (`CryptoKit` X25519 + HKDF-SHA256 + AES-256-GCM) and signed (Ed25519) on the user's Mac before transmission. Cloudflare's temporary setup OAuth token is revoked unconditionally via `POST /oauth2/revoke` immediately after provisioning (see **§2.5 Zero-Standing-Privilege Invariant**).
- **Hard-stop billing safety:** Cloudflare Workers Free, D1 Free, SQLite Durable Objects Free, and Cron Triggers Free require **no credit card**, never auto-pause on inactivity, and fail closed at daily quota reset (`00:00 UTC`) with `$0` overage risk.

### 2026 Platform Comparison Matrix — Why BYO-Cloudflare Wins Uncontested

| Platform (2026 Status) | True `$0` (No CC)? | Verdict | Key Free-Tier Quotas & Operational Reality | Why It Wins / Fails for Taskaty |
| :--- | :--- | :--- | :--- | :--- |
| **Cloudflare (Workers + D1 + SQLite DO)** | **Yes** | **WINNER** | 100K Workers req/day (10 ms CPU), 5M D1 rows read/day, 100K D1 writes/day, 5 GB D1 storage, SQLite Durable Objects GA on Free (100K req/day, 13K GB-s/day, WebSocket Hibernation), 5 Cron Triggers. **Never pauses.** | **Uncontested fit:** Full REST API provisioning, **Self-Managed OAuth 2.0 PKCE** (live in 2026), API Token Template URLs, commercial & personal use allowed, hard-stop `$0` ceiling, smooth `$5/mo` upgrade if ever needed. |
| **Supabase Free** | Yes | **Poor fit** | 500 MB Postgres (shared Nano CPU), 50K MAU, 5 GB egress, 2-project cap. | **Auto-pauses after 7 days of inactivity** — breaks passive daily report delivery and host-to-host webhooks without fragile ping hacks. Steep `$25/mo` Pro jump. |
| **Firebase Spark** | Yes | **Poor fit** | Firestore 50K doc reads / 20K writes/day, Auth 3,000 DAU cap. | **Cloud Functions and new Cloud Storage buckets are blocked on Spark**, forcing Blaze + credit card (pay-as-you-go with **no automatic hard spend cutoff**). Complex GCP/IAM automation for end users. |
| **Apple CloudKit** | **No** (`$99/yr` Dev Program) | **Fallback only** | Scales with active iCloud users; `$0/mo` marginal server cost. | Requires `$99/yr` upfront Apple Developer Program, strict Apple/iCloud lock-in, no server-side compute for atomic federation, webhooks, or cross-platform/guest slots. |
| **Turso Free** | Yes | **Partial only** | 100 DBs, 5 GB storage, 500M reads / 10M writes/mo, clean Platform API. | **Database-only** — still requires a separate HTTPS compute/webhook runtime to verify signatures and route federation. |
| **GitHub (Actions / Pages / Gists)** | Yes | **Poor fit** | Free public/private repos & Actions minutes. | No live inbound HTTPS webhook receiver for private hubs; Actions polling has minute-level latency; tight per-token API rate limits; Gists violate ToS as an app backend. |
| **Deno Deploy** | — | **DISQUALIFIED** | Deno Deploy Classic shut down **July 20, 2026**; broader Deno Deploy service announced **sunset for April 2027**. | Platform sunsetting — non-starter for new architecture. |
| **Val Town** | — | **DISQUALIFIED** | Signups closed **Nov 10, 2026**; read-only **Dec 10, 2026**; hosted apps stop **January 10, 2027** (and had 0 private vals on Free). | Platform shutting down — non-starter for new architecture. |

---

## 2. Zero-Touch Automated Onboarding (Native macOS Swift)

Taskaty never asks users to install Node.js, Wrangler, Git, or paste Worker code. Setup runs via pure Swift `URLSession` against Cloudflare's REST API using a **two-tier authorization strategy** (plus one optional instant-preview flow).

### 2.1 Primary Path — Cloudflare Self-Managed OAuth 2.0 (PKCE) [Live in 2026]
Cloudflare supports third-party **Self-Managed OAuth Clients** with native public-client PKCE (no client secret embedded in `Taskaty.app`).

- **Official Endpoints:**
  - Authorize: `https://dash.cloudflare.com/oauth2/auth`
  - Token: `https://dash.cloudflare.com/oauth2/token`
  - Revoke: `https://dash.cloudflare.com/oauth2/revoke`
  - OIDC Discovery: `https://dash.cloudflare.com/.well-known/openid-configuration`
  - JWKS: `https://dash.cloudflare.com/.well-known/jwks.json`
  - Scope Catalog: `GET https://api.cloudflare.com/client/v4/oauth/scopes`
- **Hardened Native macOS PKCE & Loopback Flow:**
  - Flow: Authorization Code + **PKCE (`code_challenge_method=S256`)** with `token_endpoint_auth_method: "none"` (public native client — zero embedded secret) and **`offline_access` strictly omitted** (Taskaty **never** requests a refresh token).
  - **Why Temporary Write Scopes Are Required (~3 Seconds Only):** Cloudflare's per-Worker permission scoping only applies to *already-existing* scripts, and D1 permissions are strictly account-level. Consequently, initial creation of `taskaty-hub` and `taskaty-hub-db` requires temporary `workers_scripts:write` + `d1:write` (plus `account_settings:read`) solely during the ~3-second provisioning window — after which access is revoked unconditionally (see **§2.5**).
  - **Anti-Port-Squatting Loopback Listener:** Bind strictly to **`127.0.0.1:0`** (ephemeral OS-assigned port) — or, if Cloudflare's redirect validation requires `localhost`, bind **both `127.0.0.1` and `::1` atomically on the same port** — with **`SO_REUSEADDR = 0`** and **`SO_REUSEPORT = 0`** so no local process can hijack the callback socket.
  - **CSRF, Single-Use & Timeout Enforcement:** Generate a **256-bit CSPRNG `state`** token and verify it in constant time on callback; enforce exact `redirect_uri` equality, **single-use** authorization code exchange, and a hard **120-second** listener timeout. The local callback HTTP response must return `Cache-Control: no-store` and `Referrer-Policy: no-referrer`.
- **Public Promotion & Verified Domain Badge (`esodevelops.com`):**
  - Created under Cloudflare Dashboard `Manage account > OAuth clients` (or `POST /accounts/{account_id}/oauth_clients`).
  - Clients start as `private` (creator's account only) and promote **irreversibly** to `public` once three requirements are met:
    1. **DNS TXT verification of `client_uri` (`https://esodevelops.com`)** — domain locks after verification and displays Cloudflare's **verified domain badge** on the user's OAuth consent screen.
    2. `logo_uri` and application name (`Taskaty`).
    3. At least one non-identity API scope selected.
  - **Enterprise Caveat:** Organization administrators can restrict third-party apps under `Members > Settings > Public OAuth App access`. Personal free Cloudflare accounts allow public OAuth apps by default.

### 2.2 Fallback Path — Cloudflare API Token Template URLs (Zero-Domain / Open-Source Builds)
For self-compiled builds, corporate accounts with public OAuth restricted, or pre-verification testing, Taskaty opens a pre-filled Cloudflare API Token creation page:

- **User Token Template URL:**
  ```text
  https://dash.cloudflare.com/profile/api-tokens?permissionGroupKeys=<URL_ENCODED_JSON>&accountId=*&zoneId=all&name=Taskaty+Hub+Setup
  ```
- **Account Token Template URL:**
  ```text
  https://dash.cloudflare.com/?to=/:account/api-tokens&permissionGroupKeys=<URL_ENCODED_JSON>&name=Taskaty+Hub+Setup
  ```
- **Exact `permissionGroupKeys` JSON (3 Permissions Cover the Entire Provisioning Pipeline):**
  ```json
  [
    {"key": "account_settings", "type": "read"},
    {"key": "workers_scripts", "type": "edit"},
    {"key": "d1", "type": "edit"}
  ]
  ```
  - `account_settings:read` → `GET /client/v4/accounts`
  - `workers_scripts:edit` → Worker upload, Durable Object bindings/migrations, `workers.dev` subdomain registration & script enablement, Cron schedules
  - `d1:edit` → D1 database creation & `/query` schema DDL execution
- **Fallback UX:** Clicking opens Cloudflare Dashboard pre-populated with exact permissions → user signs in → clicks **Continue to summary** → **Create Token** → pastes token once into Taskaty (no automatic callback). Once setup finishes, Taskaty displays an explicit prompt encouraging the user to **delete/revoke the one-time API token** in Cloudflare Dashboard.

### 2.3 Optional Flow — Claim Deployments vs. Why "Deploy to Cloudflare" Button Is Rejected
- **"Deploy to Cloudflare" Button (`https://deploy.workers.cloudflare.com/?url=https://github.com/OWNER/REPO`):** Auto-provisions Worker + D1 (`database_id = ""` auto-injected, running `wrangler d1 migrations apply DB --remote && wrangler deploy`) + Cron + `workers.dev`. **Rejected as primary UX** because it **requires a GitHub or GitLab account** (clones the repo into the user's Git account for Workers Builds CI/CD).
- **Optional — Claim Deployments (Temporary Accounts API, 2026):** `POST /client/v4/provisioning/previews/challenge` (or `wrangler deploy --temporary`) provisions a live Worker + **D1** + **Durable Objects** + KV with **zero GitHub and zero Cloudflare account upfront**, returning a live `*.workers.dev` URL plus a **60-minute Claim URL** (migrates permanently to the user's Cloudflare account if claimed within 60 minutes; automatically deleted otherwise).
  - **60-Minute Cliff Guardrail:** While running on an unclaimed temporary account, Taskaty **locks the hub in Sandbox Preview mode** — **blocking real friend additions and global `uCode` directory registration** until the user completes the permanent Cloudflare claim. This guarantees a user can never build real friendships on a hub that silently evaporates at minute 60.

### 2.4 Exact Idempotent 6-Step Cloudflare REST API Provisioning Pipeline (Pure Swift `URLSession`)

All calls target `https://api.cloudflare.com` with `Authorization: Bearer <token>` and stay far below Cloudflare's `1,200 req / 5 min` control-plane rate limit (~6–8 requests total). Taskaty persists a local `ProvisioningState` tracking which resource IDs were **created in the current session** so retries are idempotent and user cancellation only rolls back (`DELETE`) resources newly created in that aborted attempt.

1. **List Accounts & Pre-Flight Existing Resources:**
   - `GET /client/v4/accounts` → select `account_id` (show account picker if multiple exist).
   - Pre-flight `GET /client/v4/accounts/{account_id}/d1/database?name=taskaty-hub-db` and `GET /client/v4/accounts/{account_id}/workers/scripts` to detect existing Taskaty resources before creating anything (preventing orphaned D1 databases from burning the 10-DB Free cap).
   - **Owner Safety Check:** If `taskaty-hub-db` or `taskaty-hub` already exists, inspect `schema_meta.owner_uid` via `/query`. If `owner_uid == local_uid`, idempotently reuse/upgrade. If `owner_uid` differs (or belongs to another Mac/script), **never overwrite silently** — prompt the user to either adopt/re-key or deploy under a non-colliding name (`taskaty-hub-2` / `taskaty-hub-db-2`).
2. **Check / Register Account `*.workers.dev` Subdomain:**
   - `GET /client/v4/accounts/{account_id}/workers/subdomain`
   - If `404` / unset: **`PUT`** `/client/v4/accounts/{account_id}/workers/subdomain` with body `{"subdomain": "<slug>"}`.
   - *(Important: HTTP method is **`PUT`**, not `POST`. If `409 Conflict` occurs on a taken slug, automatically retry with `taskaty-<hex8>`.)*
3. **Create (or Reuse) D1 Database & Apply Schema DDL:**
   - If absent: `POST /client/v4/accounts/{account_id}/d1/database` with `{"name": "taskaty-hub-db"}` → extract `result.uuid`.
   - Apply idempotent schema DDL & seed `schema_meta` (`schema_version`, `owner_uid`, `worker_version`): `POST /client/v4/accounts/{account_id}/d1/database/{database_id}/query` with `{"sql": "CREATE TABLE IF NOT EXISTS ..."}` (or `/raw` for compact array responses).
4. **Upload ES Module Worker + Bindings:**
   - `PUT /client/v4/accounts/{account_id}/workers/scripts/{script_name}` (`Content-Type: multipart/form-data`, default `script_name = "taskaty-hub"`).
   - **Part `metadata` (`application/json`):**
     ```json
     {
       "main_module": "worker.js",
       "compatibility_date": "2026-01-01",
       "bindings": [
         {"type": "d1_database", "name": "DB", "database_id": "<uuid>"},
         {"type": "plain_text", "name": "OWNER_UID", "text": "<user_id>"},
         {"type": "plain_text", "name": "OWNER_PUBKEY", "text": "<base64_ed25519_pub>"}
       ]
     }
     ```
   - *(Optional SQLite Durable Object for live WebSocket push or Phase 2 WebRTC signaling)*: append binding `{"type": "durable_object_namespace", "name": "HUB_ROOM", "class_name": "HubRoom"}` **and** `"migrations": {"new_tag": "v1", "new_sqlite_classes": ["HubRoom"]}`. **Critical Free-Plan Rule:** You **must** use `new_sqlite_classes` (not legacy `new_classes`), or Cloudflare rejects deployment with error **`10097`**.
   - **Part `worker.js` (`application/javascript+module`):** Single-file bundled ES Module Worker shipped inside `Taskaty.app/Contents/Resources/`.
5. **Enable `workers.dev` Subdomain on the Script:**
   - **`POST`** `/client/v4/accounts/{account_id}/workers/scripts/{script_name}/subdomain` with `{"enabled": true}` (`DELETE` disables).
   - Live personal hub endpoint: `https://taskaty-hub.<subdomain>.workers.dev`.
6. **Attach Daily Cleanup Cron Trigger & Verify Health:**
   - `PUT /client/v4/accounts/{account_id}/workers/scripts/{script_name}/schedules` with `{"schedules": [{"cron": "0 4 * * *"}]}` (or pass `schedules` inside Step 4 multipart `metadata`).
   - Call `GET https://taskaty-hub.<subdomain>.workers.dev/health` (0 D1 reads) to confirm live status and `schemaVersion`.

### 2.5 Zero-Standing-Privilege Invariant (Active Token Revocation), Zeroization & Operational Gotchas
- **Zero-Standing-Privilege Invariant (Mandatory):**
  1. **No Refresh Tokens:** Taskaty strictly omits `offline_access` from every OAuth authorization request — only a short-lived single-use access token is ever issued during initial setup.
  2. **Zero Persistence:** No Cloudflare OAuth token or API token is **ever** written to Keychain, `UserDefaults`, `state.json`, or disk.
  3. **Unconditional RFC 7009 Revocation:** The instant Step 6 completes — **and inside `defer`/error/cancel paths** — Taskaty unconditionally calls **`POST https://dash.cloudflare.com/oauth2/revoke`** to invalidate the temporary access token, then zeroes all token byte buffers in memory via `Data.resetBytes` / `memset_s`.
  4. **Data-Plane Isolation Forever After:** Forever afterward, Taskaty communicates **exclusively** with the user's own `https://taskaty-hub.<subdomain>.workers.dev` endpoint authenticated via Taskaty's local Ed25519 keypair — **zero standing permissions** on the user's Cloudflare account!
- **Browser Integrity Check (BIC) Gotcha:** Cloudflare enables BIC by default on `*.workers.dev` routes. Taskaty's `URLSession` **must** send a clean explicit `User-Agent` header (e.g., `Taskaty/1.0 (Macintosh; macOS)`) on every hub request to prevent false-positive `HTTP 403` blocks.
- **Avoid Card-Gated Add-ons:** Never auto-provision R2 or Workers Paid add-ons during onboarding; both require a credit card on file.

---

## 3. Zero-Cost Network Topology & Hybrid `uCode` Discovery

```mermaid
flowchart LR
    Dir["Thin $0 uCode Directory\n(1 Taskaty Worker + D1)\nSigned Lookup / Resolve ONLY"]

    subgraph HubA["User A Personal Hub (Own Free Cloudflare)"]
        WA["taskaty-hub.subA.workers.dev\n+ D1 (E2EE Envelopes)"]
    end

    subgraph HubB["User B Personal Hub (Own Free Cloudflare)"]
        WB["taskaty-hub.subB.workers.dev\n+ D1 (E2EE Envelopes)"]
    end

    MacA["User A\nTaskaty.app"] <-->|"Ed25519 Signed HTTPS"| WA
    MacB["User B\nTaskaty.app"] <-->|"Ed25519 Signed HTTPS"| WB

    MacA -->|"Direct Signed POST /inbox\n(Primary Peer Delivery)"| WB
    WA <-->|"Optional Outbox Relay\n(Detached Sender-Signed Envelope)"| WB
    MacA -.->|"Signed uCode lookup / resolve\n(or signed taskaty://add QR)"| Dir
    MacB -.->|"Signed uCode lookup / resolve\n(or signed taskaty://add QR)"| Dir
```

### 3.1 Solo-Hub Peer-to-Peer Topology (Sponsored Guest Mode Removed)
1. **Every User Is Their Own Host (Free Cloudflare Account, `$0`, No Card):**
   - Auto-provisions `https://taskaty-hub.<subA>.workers.dev` + D1 via the single `Connect Cloudflare` button.
   - Worker pins `OWNER_UID` and `OWNER_PUBKEY` (Ed25519). Zero multi-tenant guest data ever lives on another user's Cloudflare account.
2. **Why Sponsored Guest / "Friend's Hub" Mode Was Dropped:**
   - Even with E2EE payloads, a host running another user's inbox **still observes social-graph and timing metadata** (who messages whom, when, and envelope sizes) and holds unilateral control over deletion/availability. Dropping guest mode in the main rollout removes host-metadata risk, eliminates multi-tenant guest quota complexity, and keeps the `+` popover down to one crisp setup action.
   - *(Note: The optional `guest_slots` SQL table and `POST /migrations` certificate protocol remain documented purely as dormant schema/endpoint notes in case a user ever migrates across their own Cloudflare accounts.)*
3. **Host-to-Host Peer-to-Peer Federation (Decoupled Transport vs. Sender Auth + SSRF Defense):**
   - **Architectural Fix (Zero Hub Private Key Contradiction):** A personal Cloudflare Worker **never** holds its owner's or guest's Ed25519 private key (private keys stay exclusively in macOS Keychain). Therefore:
     - **Primary Delivery Path:** The sender's Mac POSTs the signed E2EE envelope **directly** to `peer_hub_url/inbox` (authenticated by the sender's Ed25519 HTTP signature over `/inbox` + inner envelope signature).
     - **Optional Hub Outbox Relay Fallback:** If a sender delegates delivery to their own hub (e.g., queued retry), the sender's Mac attaches a detached `envelope_auth_sig` covering target `(recipient_id, peer_hub_url, envelope_id, inner_sig)`. The receiving hub's `POST /inbox` **always** authenticates the sender's Ed25519 signature against `friendships.peer_ed25519_pub` (never trusting an unsigned hub header).
   - **Strict SSRF Validation on Every `hub_url` (`from_hub_url`, `peer_hub_url`, `migration_cert`, `taskaty://add`):**
     - Scheme must be strictly `https://`.
     - Hostname must match `^taskaty-hub(-[a-z0-9-]+)?\.[a-z0-9-]+\.workers\.dev$` (or an explicit allowlisted custom HTTPS domain strictly rejecting RFC1918 private ranges, loopback `127.0.0.0/8` / `::1`, link-local `169.254.0.0/16` / `fe80::/10`, and raw IP literals).
     - Any outbound Worker `fetch()` enforces `redirect: "manual"` (never follows redirects), `AbortSignal.timeout(5000)` (5s timeout), and **max 64 KB response size**.

### 3.2 Hybrid `uCode` (`TSK-XXXX-XX`) Discovery (Rollback- & Squatting-Resistant)

| Mechanism | How It Works | Role & Security Guarantees |
| :--- | :--- | :--- |
| **A. Ultra-Thin `$0` Global `uCode` Directory** *(Primary UX)* | Single Taskaty-run Cloudflare Worker + **D1** (never KV, due to KV's 1,000 writes/day limit) mapping `uCode → { user_id, hub_url, ed25519_pub, x25519_pub, seq, record_sig, updated_at }` plus `GET /v1/resolve/:user_id` for migration recovery. | • **Anti-rollback:** Strictly monotonic `seq` (rejects `new.seq <= old.seq`).<br>• **Anti-hijacking/squatting:** Verifies `user_id == deriveUserId(ed25519_pub)` and domain-separated `record_sig`; returns `409 Conflict` if `uCode` belongs to another `user_id`; holds a **30-day tombstone** on rotated `uCode`s; edge-cached rate limits + lightweight PoW/Turnstile on register.<br>• **Anti-enumeration:** `GET /v1/lookup/:uCode` **requires Ed25519-signed requests** from a Taskaty client + edge-cached IP/UID rate limits + **uniform-timing `404`**. Handles 100K lookups/day at `$0/mo` (scaling to 10M req/mo for `$5/mo`). |
| **B. Signed Self-Contained Invite Link & QR** *(Serverless Fallback)* | Deep link `taskaty://add?d=<base64url>` (~220 chars) encoding `{ hub_url, user_id, ed25519_pub, x25519_pub, uCode, invite_nonce, exp, sig }` signed by `ed25519_priv`. | **100% zero central server dependency** — immune to directory outages or MITM. On import, Taskaty verifies `sig`, `exp`, `user_id` derivation, `hub_url` SSRF allowlist, and strips control/BiDi characters. |

---

## 4. Core Product Features Specification (EN + AR Localized)

### 4.1 Rotatable Unique `uCode` (`TSK-XXXX-XX`) & Codebase Unification
- **Decouple Identity from Invite Code (130-Bit Collision Resistance):**
  - Immutable primary key: **`user_id = base32(SHA256(ed25519_pubkey))[0..26]`** (**26 base32 chars = 130 bits**, raising the birthday collision bound to `2^65` while matching ULID compactness; upgraded from 80 bits).
  - Mutable unique column: `u_code` (format `TSK-XXXX-XX`, 6 characters from unambiguous 32-char alphabet `ABCDEFGHJKLMNPQRSTUVWXYZ23456789`).
  - All `friendships`, `envelopes`, and `private_reactions` reference `user_id`, **never** `u_code`.
- **Safe Instant Rotation:** Calling `POST /me/rotate-ucode` replaces `u_code` on the user's hub and directory record (`seq++`), placing the retired `u_code` into a **30-day tombstone** — killing leaked/scraped codes immediately **without breaking any existing friendship**.
- **Entropy & Scaling Rule:** `32^6 ≈ 1.07 billion` combinations is safe against enumeration **only when paired with signed lookups and edge rate limiting** (Section 5.4). If public directory size ever exceeds `100,000` users, bump newly generated codes to 8 characters (`TSK-XXXX-XXXX`, `32^8 ≈ 1.1 trillion` combinations).
- **Display Name Sanitization:** Enforce `≤ 64 UTF-8 characters` and strip control characters plus Unicode BiDi override characters (`U+202A–U+202E`, `U+2066–U+2069`) on both Worker and Swift client.
- **Existing Codebase Unification:** Taskaty already persists `AppSettings.userICode` in `Sources/TaskatyCore/Models/AppSettings.swift` (using the exact `TSK-XXXX-XX` format and 32-char alphabet) and renders/copies it in `AvatarOrbitHeaderView.swift` and `ProfileDetailsView.swift`. Implementation will unify `userICode` → canonical `uCode` in UI and social protocol while preserving backward-compatible `CodingKeys` decoding for existing user settings files.

### 4.2 Consent-Based Friendships & Cadence Switching
Carried forward from `friends-and-performance-sharing.md`, every relationship change uses an explicit, atomic request state machine (`pending → accepted | declined | cancelled`) backed by D1 `env.DB.batch([...])` transactions:
- `friend_only` (`proposed_cadence = 'none'`): Connect as friends without automatic performance reports.
- `friend_and_share` (`proposed_cadence = 'daily' | 'weekly' | 'monthly' | 'yearly'`): Connect and agree on an automated report cadence.
- `cadence_change` (`proposed_cadence = 'none' | 'daily' | 'weekly' | 'monthly' | 'yearly'`): Request to change cadence or pause auto-sharing; applied atomically in one `env.DB.batch([...])` upon acceptance.
- `guest_host_request`: Request a Cloudflare-connected friend to allocate a sponsored guest slot.

### 4.3 "Share Report" — All 3 Modes (Unified Privacy-First E2EE Envelope)

All three modes travel through the encrypted `envelopes` table using unencrypted routing metadata (`id, sender_id, recipient_id, kind, dedup_key, pair_seq, server_seq, created_at, expires_at`) cryptographically bound via binary AAD to the **AES-256-GCM ciphertext payload**:

| Mode | Trigger | `dedup_key` (Idempotency) | Decrypted JSON Payload (Inside E2EE) | Privacy Default |
| :--- | :--- | :--- | :--- | :--- |
| **1. One-Time Snapshot** | Manual click: *"Send Today's Snapshot"* / *"إرسال لقطة اليوم"* | `snap:<uuid>` | `{ "pairSeq": 14, "date": "2026-12-25", "tz": "Asia/Dubai", "startUtc": "...", "endUtc": "...", "completedCount": 6, "totalCount": 8, "tasks": [{"title": "...", "done": true, "priority": "high"}] }` | Explicit per-send user action (sender previews included tasks before sending). |
| **2. Automated Daily End-of-Day Report** | Local midnight rollover via `Calendar.nextDate(..., matchingPolicy: .nextTimePreservingSmallerComponents)` *(DST- & wake-safe)* | `daily:<sender_local_YYYY-MM-DD>` | `{ "pairSeq": 15, "date": "2026-12-25", "tz": "America/New_York", "startUtc": "...", "endUtc": "...", "completedCount": 6, "totalCount": 8, "streak": 12, "tasks"?: [...] }` | **`tasks` omitted by default**; only included if sender explicitly enabled per-friend `include_task_titles = true`. |
| **3. Weekly & Monthly Performance Reports** *(+ optional Yearly)* | End of ISO-8601 week / calendar month (or on-demand refresh) | `weekly:<YYYY-Www>` / `monthly:<YYYY-MM>` | `{ "pairSeq": 16, "period": "2026-W52", "tz": "Asia/Dubai", "startUtc": "...", "endUtc": "...", "completedCount": 34, "totalCount": 40, "completionRate": 0.85, "streak": 12, "activeDays": 6, "highlights"?: [...] }` | **Honest aggregates only by default** (`share_detail_level: 'counts_only'`); optional per-friend `'titles_opt_in'` unlocks `highlights`. |

**Travel, International Date Line (IDL), DST & Long-Sleep Hardening (`ReportScheduler`):**
- **DST 23h/25h Days:** Never use naive 86,400-second timers; always compute next rollover via `Calendar.nextDate(after:matching:matchingPolicy: .nextTimePreservingSmallerComponents)`.
- **Westward IDL Crossing (Repeated Date):** Persist `lastReportedLocalDate` locally and treat `dedup_key` `HTTP 409` responses as **idempotent success** so repeating a local calendar date never enters a retry loop or double-sends.
- **Eastward IDL Crossing & Multi-Day Sleep Catch-Up:** Compute streaks over consecutive active periods without penalizing timezone skips, and **cap multi-day wake catch-up to at most 1 report for the last active day** (preventing a 10-day vacation wake from flooding 10 empty `0/0` reports).
- **ISO-8601 Week Canonicalization:** Always compute `weekly:<YYYY-Www>` keys and boundaries using **`Calendar(identifier: .iso8601)`** (never locale-dependent `Calendar.current`), guaranteeing identical week boundaries between UAE and USA Macs.

**Localized UI Copy (EN + AR):**

| UI Control | English (EN) | Arabic (AR) |
| :--- | :--- | :--- |
| One-Time Snapshot | *Send Today's Snapshot* | *إرسال لقطة مهام اليوم* |
| Daily Auto Report | *Automated Daily End-of-Day Report* | *تقرير يومي تلقائي في نهاية اليوم* |
| Weekly / Monthly Report | *Weekly & Monthly Performance Reports* | *تقارير الأداء الأسبوعية والشهرية* |
| Privacy Toggle (Default) | *Share numbers only (hide task titles)* | *مشاركة الإحصائيات فقط (إخفاء عناوين المهام)* |
| Privacy Toggle (Opt-In) | *Include task titles for this friend* | *تضمين عناوين المهام لهذا الصديق* |

### 4.4 Pre-Made Structured Nudges & Curated Emoji Reactions (Zero Chat Bloat)
Taskaty deliberately provides **no free-form chat box** — eliminating moderation liability, notification fatigue, and storage bloat.

**Allowlisted Nudge Codes** (sent as tiny E2EE payload `{"pairSeq": 17, "nudgeCode": "...", "refDate"?: "YYYY-MM-DD"}`, rendered locally in the recipient's chosen language):

| `nudgeCode` | English (EN) | Arabic (AR) |
| :--- | :--- | :--- |
| `whats_on_schedule` | *What have you got on your schedule today?* | *ما الذي على جدولك اليوم؟* |
| `checking_in` | *Checking in — how's today going?* | *أطمئن عليك — كيف يسير يومك؟* |
| `crushed_today` | *Crushed today's list!* | *أنجزت قائمة اليوم بالكامل!* |
| `take_breather` | *Take a quick breather* | *خذ استراحة قصيرة* |
| `cheer_on` | *You've got this!* | *أنت قدّها!* |

**Curated Emoji Allowlist (Strictly 6 Emojis):**
- Allowlisted enum: `fire` (🔥), `clap` (👏), `muscle` (💪), `heart` (❤️), `party` (🎉), `coffee` (☕).
- Decrypted pairwise E2EE payload (`kind = "reaction_1to1"`): `{"pairSeq": 18, "targetDay": "2026-12-25", "targetRef"?: "<env_id>", "emojiCode": "fire", "updatedAt": 1766659200}` (toggling/changing overwrites the single `(sender_id, recipient_id, target_day)` row).

---

### 4.5 Strict Private 1:1 Reaction Isolation Invariant

> **Non-Negotiable Privacy Invariant:** Reactions in Taskaty are strictly private **1:1 bilateral interactions**, never public likes, social counters, or group feeds.

1. **Visibility & Zero-Cross-Friend Rule:**
   - If **Eso** has 2+ friends (e.g., **Maya** and **Omar**), Eso sees each friend's reaction individually inside that friend's own 1:1 channel/popover (`Maya → Eso: 🔥`, `Omar → Eso: 💪`).
   - **Maya** sees **ONLY** the reaction Maya herself sent to Eso (`Maya → Eso: 🔥`) and Eso's direct 1:1 reaction to Maya (`Eso → Maya: 👏`). Maya **NEVER** sees Omar's reaction (`💪`), **NEVER** sees aggregate counts (e.g., `🔥 2`), and **NEVER** receives fan-out reaction feeds.
   - The identical isolation applies symmetrically to Omar and every other friend.
2. **Cryptographic Enforcement (`reaction_1to1` E2EE Envelope):**
   - Every reaction is transported and stored as a pairwise E2EE **`reaction_1to1`** envelope encrypted exclusively with the ephemeral X25519 + HKDF-SHA256 + AES-256-GCM session key between `(sender_id, recipient_id)` and signed with the sender's Ed25519 `inner_sig` (Verify-then-Decrypt; Section 5.3).
   - Friend B never holds the ciphertext, metadata, or decryption key to read or verify Friend A's reaction, and even a friend-hosted Cloudflare Hub sees only opaque ciphertext and cannot forge, inspect, or aggregate emojis.
3. **Anti-Inference & Side-Channel Guard:**
   - Shared daily snapshots, weekly/monthly performance reports, and friend profile summaries **MUST NEVER** include `total_reaction_count`, `reaction_counts`, `has_reactions`, or `last_reacted_at` fields.
   - Eliminating these side-channel fields guarantees Friend A cannot even *infer* whether Friend B (or anyone else) reacted to Eso's day.
4. **D1 Query & API Enforcement:**
   - Worker endpoints reading reactions **MUST** filter strictly to the bilateral pair `(caller_uid, peer_id)` using:
     `WHERE (sender_id = ?1 AND recipient_id = ?2) OR (sender_id = ?2 AND recipient_id = ?1)`
   - Aggregate or multi-peer queries (`GROUP BY emoji`, `COUNT(*)`, or unscoped `WHERE recipient_id = ?`) are **explicitly forbidden** for any non-owner caller, and reaction writes never fan out to third peers.
5. **UI Alignment — Variation 1 (`Balanced Wings`):**
   - The shipped macOS Taskaty app adopts **Variation 1 (`Balanced Wings`)** around the dead-center circular avatar (with Variations 2 & 3 preserved as design archives in `Prototypes/social-minimal-v2.html`).
   - All 6 curated emojis (`🔥 👏 💪 ❤️ 🎉 ☕`) are rendered strictly **1:1 inside each friend's dedicated popover/channel** — zero shared reaction ribbons and zero numeric reaction badges on the main canvas or friend cards.

---

### 4.6 Zero-Cost E2EE Peer Profile Avatars & Red-Dot Hover Invitations

To let invited recipients and accepted friends see each other's real profile photos at **100% `$0` (no credit card required for Eso or any user)** without exposing photos to `uCode` scraping, Taskaty stores encrypted thumbnails directly inside each user's existing BYO-Cloudflare D1 database (`profile_avatars`), paired with an instant **0-RTT E2EE invite preview** for Taskaty's **Red-Dot Hover Profile Invitation** UI (zero notification tab/box bloat).

#### 2026 Verified Free Avatar Storage Comparison Matrix

| Option | True `$0` (No CC)? | Verified 2026 Free Limits | Verdict & Trade-offs |
| :--- | :---: | :--- | :--- |
| **Cloudflare D1 `profile_avatars` BLOB + Client ETag / Isolate LRU / `caches.default`** | **YES** | `5 GB` total / `500 MB` DB, **`2 MB` max row/BLOB**, `5M` reads/day, `100K` writes/day. Never pauses. | **#1 WINNER.** Zero new accounts, reuses BYO-Cloudflare Hub, atomic SQL auth + E2EE ciphertext BLOB, `$0` hard cap (`500 MB` holds ~20,000 typical 20 KB avatars; a personal hub uses `< 1 MB` and `< 200` reads/month). |
| **Inline in E2EE Invite JSON ONLY** | **YES** | Bounded by envelope cap (`32–48 KB`) | **INSUFFICIENT ALONE / BEST AS HYBRID FAST-PATH.** Instant 0-RTT photo on pending invite hover, but cannot propagate later photo updates cleanly without re-pushing blobs to every friend. Combined with D1 `profile_avatars`. |
| **Cloudflare R2** | **NO (CC required)** | `10 GB` storage, `1M` Class A, `10M` Class B | **DISQUALIFIED.** Still requires a payment method on file in 2026 (metered overage billing). |
| **Cloudflare KV** | **YES** | `1 GB` storage, `100K` reads/day, **`1,000` writes/day** | **POOR FIT.** `1,000` writes/day account-wide ceiling + 60s eventual consistency + extra binding. |
| **Supabase Storage** | **YES** | `1 GB` storage, `5 GB/mo` egress, 2 projects | **POOR FIT.** **Auto-pauses after 7 days of inactivity** + extra account/auth layer. |
| **Firebase Storage** | **NO (Blaze CC)** | `5 GB` / `1 GB/day` (Blaze only) | **DISQUALIFIED.** Blocked on Spark free plan (`402`/`403`); mandates Blaze + credit card. |
| **Cloudinary** | **YES** | 25 shared credits/mo (`1 GB` storage or egress/credit) | **POOR FIT.** Separate vendor account; plaintext image CDN model incompatible with E2EE ciphertext + Taskaty Ed25519 peer auth. |
| **GitHub (Repo / Gists)** | **YES** | Public/private repos | **DISQUALIFIED.** Public = scrapable; private = requires GitHub account + OAuth; violates ToS as dynamic backend. |

> **Verified 2026 Cloudflare `caches.default` Nuance:** Cloudflare Workers Cache API (`caches.default`) is available on the Free plan, **but only persists on Custom Domain / Cloudflare Zone routes** — on `*.workers.dev` subdomains, `caches.default` calls are **no-ops**. Taskaty mitigates this cleanly:
> 1. **Custom Domains (e.g., `esodevelops.com`):** Worker checks `caches.default` keyed by `(user_id, avatar_hash)` *after* auth verification → **0 D1 reads on cache hit**.
> 2. **`*.workers.dev` Hubs:** Combines a small **in-isolate LRU map** (`16` entries / `~1 MB`) + **local Mac disk cache** (`PeerAvatars/<user_id>_<avatar_hash>.jpg`, `0600`) + `avatar_hash` piggybacked in `/sync` + `If-None-Match` (`304 Not Modified`). Clients only fetch when `avatar_hash` actually changes.

#### Two-Tier Avatar Strategy & Empirically Verified Codec
- **Tier 1 — Lossless Original (Private Only):** Stays byte-for-byte in `~/Library/Application Support/Taskaty/Avatars/profile_avatar_<uuid>.<ext>` (`≤ 25 MB`, `AvatarStorageManager`) plus private encrypted vault backup (`zero-cost-sync-backup-research.md`). Never shared with peers.
- **Tier 2 — Peer Profile Thumbnail (Shared E2EE):**
  - Pre-cropped using exact `ProfileAvatarConfig` (`cropOffsetX`, `cropOffsetY`, `cropScale`) math matching `ProfileAvatarView.swift`, rendered to **`256×256` px** (`2x` Retina for `52pt`/`36pt` circles), opaque 8-bit **sRGB** (`CGImageAlphaInfo.noneSkipLast`), EXIF orientation baked in, **100% EXIF/GPS/TIFF/IPTC/XMP/camera metadata stripped**.
  - **Mandatory Output Codec: JPEG (`public.jpeg`, `image/jpeg`)**, quality ladder `[0.80, 0.72, 0.62, 0.50]` (typical `12–28 KB`, **hard cap `65,536` bytes / `64 KB`**).
  - **Cross-Platform Justification (Empirically Verified):** Apple `ImageIO` (`CGImageDestinationCopyTypeIdentifiers()`) **cannot encode WebP** (`org.webmproject.webp` is decode-only on macOS), and clean Windows 10/11 installs cannot decode HEIC natively without Store HEIF + paid/OEM HEVC extensions. JPEG encodes natively in `ImageIO` (macOS 14–27 + iOS) and decodes natively on macOS, iOS, Windows, Android, and browsers with zero third-party dependencies.

#### Zero-Scraping E2EE Privacy Protocol (Pending Invites + Accepted Friends + Revocation)
1. **Upload Once Per Photo/Crop Change (`PUT /profile/avatar`):**
   - Sender's Mac generates a fresh random 256-bit `avatar_key` and computes `avatar_hash = sha256_hex(jpeg_bytes)`.
   - Seals `jpeg_bytes` with `AES-256-GCM` using `AAD = "taskaty-avatar-v1" || LP(user_id) || LP(avatar_hash) || LP(mime_type)` → `ciphertext_blob` (`≤ 65,568 B`).
   - Signs `avatar_sig = Ed25519.sign("taskaty-avatar-sig-v1" || LP(user_id) || LP(avatar_hash) || LP(mime_type) || UInt32BE(byte_size) || SHA256_RAW(ciphertext_blob))`.
   - Upserts 1 row in D1 `profile_avatars`. Even a compromised Host or D1 dump sees only opaque ciphertext.
2. **Red-Dot Hover Pending Invite Preview (Before Acceptance — Zero Scraping):**
   - Sender seals an E2EE `invite_preview_e2ee` payload (using §5.3 ephemeral X25519 + HKDF + AES-GCM + Ed25519 `inner_sig`) to Recipient's `x25519_pub` inside `friend_requests`:
     `{ displayName, avatarHash, avatarKeyB64, avatarMime, avatarHubUrl, inlineAvatarB64?, avatarGrant? }`.
   - **0-RTT Fast-Path (`≤ 24 KB`):** When `jpeg_bytes.count <= 24_576` (most `256×256` portraits), embeds `inlineAvatarB64` directly inside `invite_preview_e2ee` (cap `48 KB`) → recipient renders sender's real photo **instantly on red-dot hover with 0 extra network calls**.
   - **Fallback (`> 24 KB` up to `64 KB`):** Omits `inlineAvatarB64` and attaches a 7-day Ed25519-signed `avatarGrant` (`"taskaty-avatar-grant-v1" || LP(sender_uid) || LP(recipient_uid) || LP(avatar_hash) || UInt64BE(exp_7d)`). Recipient fetches `GET <sender_hub_url>/profile/avatar/<sender_uid>` with `X-Taskaty-Avatar-Grant` + Ed25519 request auth, verifies `avatar_sig`, decrypts with `avatar_key`, and verifies `SHA256(plaintext) == avatar_hash`.
   - **Zero Scraping Guarantee:** Guessing a `uCode` never yields an avatar URL or decryption key; `GET /profile/avatar/:user_id` strictly rejects unsigned callers (`401`) and non-friends without a valid `AvatarGrant` (`403`, never leaking photo existence).
3. **Ongoing Updates & Forward Secrecy on Revocation:**
   - On photo edit/re-crop, sender rotates to a brand-new `avatar_key` (so removed/blocked peers cannot decrypt new photos), upserts `PUT /profile/avatar` once, and pushes a tiny `~180 B` E2EE envelope (`kind = 'avatar_key_update'`, `dedup_key = 'avatar:<avatar_hash>'`) to accepted friends.
   - Friends compare `avatar_hash != cached_hash` and call `GET <peer_hub_url>/profile/avatar/<peer_uid>` with `If-None-Match: "<cached_hash>"` (`200` new ciphertext or `304 Not Modified`).

#### Red-Dot Hover Profile Invitation UX (Zero Notification Tab / Zero Banner Box)
- **Strict Minimalism Rule:** Taskaty has **NO notification tab, NO bell icon, and NO banner box** anywhere on the main canvas.
- **Presence Indicator:** When one or more pending invitations exist (`pendingInvites.count > 0`), Taskaty displays **ONLY a crisp red circle dot** pinned on the **top-right** of the user's dead-center circular profile photo (**top-left in Arabic RTL**).
- **Hover-to-Review Flow:** Hovering the user's dead-center profile photo calmly reveals the pending invitation card(s) right alongside **Balanced Wings**, displaying the **sender's actual circular profile photo** (rendered instantly via `invite_preview_e2ee` 0-RTT fast-path or `X-Taskaty-Avatar-Grant`), sanitized display name, proposed sharing cadence tag, counter (`1 / N` when multiple invites are pending), and direct **Accept** / **Decline** actions (EN + AR localized via `TaskatyStrings.swift`).

#### Incoming Defensive Decoding Rules (`PeerAvatarCodec`, Mandatory Before Any Pixel Allocation)
1. **Hard Byte Cap:** Reject empty or `bytes.count > 65_536` (`64 KB`) before touching `ImageIO`.
2. **Magic-Byte Whitelist:** Allow **only** JPEG (`FF D8 FF`), PNG (`89 50 4E 47 0D 0A 1A 0A`), WebP (`RIFF....WEBP`), or HEIC/HEIF (`ftyp` + `heic|heix|hevc|hevx|mif1|msf1`). Immediately reject SVG, PDF, GIF, TIFF, BMP, HTML, and polyglots.
3. **UTType Cross-Check (`kCGImageSourceShouldCache: false`):** Require `CGImageSourceGetCount >= 1` and verify `CGImageSourceGetType` matches the magic-byte family.
4. **Pre-Decode Decompression-Bomb Check:** Inspect `CGImageSourceCopyPropertiesAtIndex(source, 0, nil)` **before** decoding pixels; require `1 <= pixelWidth <= 512` and `1 <= pixelHeight <= 512` (`≤ 262,144` px ≈ `1 MB` max uncompressed).
5. **Bounded Clean Decode:** Decode frame `0` via `CGImageSourceCreateThumbnailAtIndex` (`maxPixelSize: 256`, `createThumbnailWithTransform: true`, `shouldCacheImmediately: true`) into an sRGB `CGImage`, and persist on disk with `0600` POSIX permissions under `PeerAvatars/`.

---

## 5. Zero-Trust Security & E2EE (Native macOS 14+ `CryptoKit`)

### 5.1 Key Architecture, Data Protection Keychain, Recovery Kit & Multi-Mac Policy
Every Taskaty installation generates **two separate Curve25519 keypairs** (never reusing signing keys for ECDH key agreement):
1. **Identity / Auth Key:** `Curve25519.Signing.PrivateKey` (Ed25519) — signs HTTP requests, directory records, `migration_cert`, reactions, and E2EE inner envelopes.
2. **E2EE Encryption Key:** `Curve25519.KeyAgreement.PrivateKey` (X25519) — performs per-message ephemeral ECDH with friends.
3. **macOS Data Protection Keychain Persistence:** Apple's Keychain has **no native `SecKey` representation for Curve25519**. Following Apple's official `CryptoKit` Keychain pattern, Taskaty serializes `privateKey.rawRepresentation` (32 bytes) into **`kSecClassGenericPassword`** with **`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`** and **`kSecUseDataProtectionKeychain: true`** (avoids legacy file-based login Keychain ACL prompts in signed/notarized builds; unsigned local dev builds fall back explicitly to legacy login Keychain when `keychain-access-groups` entitlement is absent). Sensitive key byte buffers are wiped via `Data.resetBytes` / `memset_s` immediately after use.
4. **Encrypted Recovery Kit & Clean Re-Key Flow:**
   - **Recovery Kit:** Optional export wrapping `{ed25519_priv, x25519_priv, hub_url, u_code}` in AES-256-GCM keyed either by a **256-bit random Recovery Key** (printable/QR) or a user passphrase stretched via **Argon2id** (or **PBKDF2-HMAC-SHA256 ≥ 600,000 iterations + 256-bit salt**).
   - **Multi-Mac Conflict Guidance:** Taskaty follows a **single-active-device** primary model; if keys are restored onto a second Mac, a `device_id` tie-breaker guards `ReportScheduler` and `uCode` updates against competing writes.
   - **Clean Re-Key (Lost Mac Without Backup):** User re-authorizes Cloudflare once to re-deploy their Worker with a fresh `OWNER_PUBKEY`/`OWNER_UID`; existing friends receive an explicit ***"Key Changed — Re-verify Safety Number"*** alert before trusting the new keypair.

### 5.2 Domain-Separated Passwordless Request Authentication (Zero Auth0/Clerk Cost)
Every authenticated API call carries 4 headers:
- `X-Taskaty-UID: <user_id>`
- `X-Taskaty-TS: <unix_seconds>` — Worker rejects in memory if `|now - ts| > 300s`
- `X-Taskaty-Nonce: <16-byte-random-hex>` — replay check in `auth_nonces(user_id, nonce)` **only after** signature passes
- `X-Taskaty-Sig`: Ed25519 signature over **domain-separated, length-prefixed** canonical bytes (`LP(x) = UInt32BE(len(x)) || x`):
  ```text
  sig_input = "taskaty-http-v1"
    || LP(METHOD_UPPER)
    || LP(HOST_LOWER)
    || LP(PATHNAME)
    || LP(CANONICAL_QUERY)
    || LP(UID)
    || LP(TS)
    || LP(NONCE)
    || SHA256_RAW(body)
  ```
  - Binding `HOST_LOWER` prevents cross-hub replay within the 300-second window.
  - Binding `CANONICAL_QUERY` (sorted lexicographically by UTF-8 key then value) prevents query-parameter tampering (e.g., `?cursor=0` replay amplification).
  - Length-prefixing eliminates newline/delimiter smuggling.
  - Cloudflare Workers verifies `crypto.subtle.verify("Ed25519", ...)` in **`< 0.3 ms` active CPU time** (well inside the 10 ms Free CPU budget).
- **Clock-Skew Recovery UX:** If `|now - ts| > 300s`, Worker immediately returns `HTTP 401 {"error": "clock_skew", "server_ts": <unix_seconds>}` (zero D1 writes). Taskaty displays a bilingual EN/AR alert instructing the user to enable macOS **Automatic Date & Time** — **never** silently re-signing with an untrusted server's timestamp.

### 5.3 Per-Message E2EE Envelope (Verify-then-Decrypt, Full Transcript Binding & Local Pin Authority)
1. **Key Exchange, Binding Proof & 12–16 Digit Safety Number:**
   - Every incoming friend request includes `from_user_id == deriveUserId(from_ed25519_pub)` plus a signed X25519 **key-binding proof** (`Ed25519.sign("taskaty-keybind-v1" || from_ed25519_pub || from_x25519_pub)`).
   - **Local Mac DB as Sole Security Authority:** Pinned peer `(ed25519_pub, x25519_pub)` and `blocked_users` live authoritatively in the local Mac database. `/sync` **never** silently overwrites a pinned peer key (triggers *"Key Changed — Re-verify Safety Number"*) and **never** unblocks a locally blocked peer even if a malicious Host edits D1 directly.
   - **Safety Number:** Upgraded to **12–16 decimal digits (`≥ 40–53 bits`)** derived from `SHA256("taskaty-safety-v1" || sorted(ed25519_A || x25519_A, ed25519_B || x25519_B))`, binding **both** signing and encryption keys and resisting MITM brute-force.
2. **Encryption (Sender Mac → Recipient Mac):**
   - Generate a fresh ephemeral X25519 keypair `(ephPriv, ephPub)` per envelope; compute `sharedSecret = try ephPriv.sharedSecretFromKeyAgreement(with: recipientX25519Pub)`. Reject all-zero shared secrets and **immediately zeroize `ephPriv`** after derivation.
   - Derive a 256-bit key via **HKDF-SHA256 with full peer-identity transcript binding**:
     ```swift
     let info = Data("taskaty-e2ee-v1".utf8)
         + ephPub.rawRepresentation
         + recipientX25519Pub.rawRepresentation
         + senderEd25519Pub.rawRepresentation
         + recipientEd25519Pub.rawRepresentation
     let key = sharedSecret.hkdfDerivedSymmetricKey(
         using: SHA256.self,
         salt: ephPub.rawRepresentation + recipientX25519Pub.rawRepresentation,
         sharedInfo: info,
         outputByteCount: 32
     )
     ```
   - Construct **length-prefixed binary AAD** binding `dedup_key` and monotonic `pair_seq` (blocking Host `dedup_key` poisoning and silent message dropping). This applies uniformly to reports, nudges, **and pairwise `reaction_1to1` envelopes** (with `dedup_key = "react:<target_day>"` so Friend B never receives ciphertext or keys for Friend A's reaction):
     ```text
     AAD = "taskaty-e2ee-v1" || LP(sender_id) || LP(recipient_id)
        || LP(kind) || LP(dedup_key) || LP(envelope_id) || UInt64BE(pair_seq)
     ```
   - Seal with **`AES.GCM.seal(plaintext, using: key, nonce: fresh96BitCSPRNGNonce, authenticating: AAD)`** (max `32 KB` ciphertext).
   - Sign with domain separation and length-prefixing:
     ```text
     inner_sig = Ed25519.sign("taskaty-env-sig-v1" || ephPub(32B) || LP(sealedBox.combined) || LP(AAD))
     ```
   - **Strict Verify-then-Decrypt:** Recipient Macs MUST verify `inner_sig` against locally pinned `peer_ed25519_pub` **before** invoking `AES.GCM.open`, and check `pair_seq` continuity to detect silent envelope drops by a Host (`gap > 1`).

### 5.4 Pre-D1 DDoS Defense, Rate Limiting, Atomic Blocking & Auto-TTL Pruning
- **Pre-D1 Anti-DDoS Pipeline (Protects 100K D1 Writes/Day Cap):**
  1. Reject bodies `> 32 KB`, malformed headers, and `|now - ts| > 300s` **purely in memory** (0 D1 reads/writes).
  2. Rate-limit all unauthenticated and signature-failed traffic via **in-isolate sliding window + Cloudflare `caches.default`** keyed on salted `SHA256(CF-Connecting-IP)` — **never write unauthenticated or signature-failed requests to D1**.
  3. Read/write D1 `auth_nonces(user_id, nonce)` **only after** Ed25519 signature verification succeeds against a known public key.
  4. Cap unknown pending `friend_requests` at **20** with strict edge IP limit (`3 / 10 min`) or valid `invite_nonce`.
- **Authenticated Quotas & Guest Enforcement:**
  - `uCode` lookup (signed): max **5 lookups / 15 min** per `user_id` + IP via edge cache, exponential lockout on `404` misses.
  - Outgoing friend requests: max **10/day**, max **20 pending** total.
  - Nudges: max **1 nudge per friend per 30 min** (anti-harassment).
  - Guest slots: max **`32 KB` ciphertext**, **`500 req/day`** per guest, and strict `used_bytes + size <= quota_bytes` check returning **`HTTP 507 Insufficient Storage`**.
- **Atomic Block Cleanup (`env.DB.batch([...])`):** `POST /block/:peer_uid` executes one atomic `env.DB.batch([...])` that inserts into `blocked_users`, deletes `friendships`, cancels pending `friend_requests`, and purges unread `envelopes` from the blocked peer.
- **Auto-TTL Storage Hygiene:** Daily Cron (`0 4 * * *`) + lazy cleanup deletes snapshots/nudges older than **30 days**, monthly performance envelopes older than **13 months**, `auth_nonces` older than **10 minutes**, and expired `migration_cert` / tombstones after **30 days**.

---

## 6. D1 SQL Schema, Worker API, Capacity Math & Implementation Blueprint

### 6.1 Personal Hub D1 Schema (Indexed for Minimal Rows Scanned & Monotonic Sync)

> **D1 Engineering Rules:** (1) Cloudflare D1 counts every **row scanned** toward the 5M rows read/day free limit — every lookup, foreign key, and `server_seq` cursor query is indexed. (2) Multi-statement atomic updates run via **`env.DB.batch([...])`** (never multi-roundtrip SQL `BEGIN`/`COMMIT`).

```sql
-- 0. Hub Metadata & Monotonic Sync Sequence Allocator
CREATE TABLE IF NOT EXISTS schema_meta (
  key   TEXT PRIMARY KEY,                  -- 'schema_version', 'owner_uid', 'worker_version'
  value TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS hub_sequences (
  name     TEXT PRIMARY KEY,               -- 'sync_seq'
  next_val INTEGER NOT NULL
);

-- 1. Local Hub Users (Owner + Approved Sponsored Guests)
CREATE TABLE IF NOT EXISTS users (
  user_id       TEXT PRIMARY KEY,          -- 26-char base32(SHA256(ed25519_pub)) = 130 bits
  u_code        TEXT UNIQUE NOT NULL,      -- Rotatable TSK-XXXX-XX
  role          TEXT NOT NULL CHECK (role IN ('owner', 'guest')),
  display_name  TEXT NOT NULL,             -- Sanitized <= 64 UTF-8 chars, no control/BiDi chars
  ed25519_pub   TEXT NOT NULL,             -- Base64 32-byte pubkey
  x25519_pub    TEXT NOT NULL,             -- Base64 32-byte pubkey
  max_friends   INTEGER NOT NULL DEFAULT 25,
  created_at    INTEGER NOT NULL,
  updated_at    INTEGER NOT NULL
);

-- 2. Sponsored Guest Slots, Enforced Byte Quotas & 30-Day Migration Grace
CREATE TABLE IF NOT EXISTS guest_slots (
  guest_user_id      TEXT PRIMARY KEY REFERENCES users(user_id) ON DELETE CASCADE,
  approved_by        TEXT NOT NULL REFERENCES users(user_id),
  status             TEXT NOT NULL CHECK (status IN ('pending', 'active', 'migrated', 'revoked')),
  quota_bytes        INTEGER NOT NULL DEFAULT 5242880, -- 5 MB enforced cap (507 on exceed)
  used_bytes         INTEGER NOT NULL DEFAULT 0,
  daily_req_limit    INTEGER NOT NULL DEFAULT 500,
  migration_cert     TEXT,                 -- Plaintext self-signed JSON cert during 30d grace
  migration_seq      INTEGER NOT NULL DEFAULT 0,
  grace_expires_at   INTEGER,              -- Unix ts (30 days post-graduation)
  created_at         INTEGER NOT NULL,
  updated_at         INTEGER NOT NULL
);

-- 3. Friend, Cadence-Switch & Guest-Hosting Requests
CREATE TABLE IF NOT EXISTS friend_requests (
  id                  TEXT PRIMARY KEY,
  from_user_id        TEXT NOT NULL,
  to_user_id          TEXT NOT NULL,
  from_hub_url        TEXT NOT NULL,          -- Validated HTTPS SSRF-safe URL
  from_ed25519_pub    TEXT NOT NULL,
  from_x25519_pub     TEXT NOT NULL,
  key_binding_sig     TEXT NOT NULL,          -- Ed25519("taskaty-keybind-v1" || ed25519 || x25519)
  req_type            TEXT NOT NULL CHECK (req_type IN ('friend_only', 'friend_and_share', 'cadence_change', 'guest_host_request')),
  proposed_cadence    TEXT NOT NULL CHECK (proposed_cadence IN ('none', 'daily', 'weekly', 'monthly', 'yearly')),
  invite_preview_e2ee TEXT,                   -- Optional Base64 E2EE JSON (<= 48 KB: displayName + avatarKey + optional inline <= 24 KB)
  status              TEXT NOT NULL CHECK (status IN ('pending', 'accepted', 'declined', 'cancelled')),
  server_seq          INTEGER NOT NULL,       -- Monotonic cursor for GET /sync?cursor=
  created_at          INTEGER NOT NULL,
  updated_at          INTEGER NOT NULL
);
CREATE UNIQUE INDEX IF NOT EXISTS idx_fr_pending_pair
  ON friend_requests(from_user_id, to_user_id) WHERE status = 'pending';
CREATE INDEX IF NOT EXISTS idx_fr_to_seq ON friend_requests(to_user_id, server_seq);
CREATE INDEX IF NOT EXISTS idx_fr_from_created ON friend_requests(from_user_id, created_at);

-- 4. Active Friendships (Scoped per local user; local Mac DB remains pin authority)
CREATE TABLE IF NOT EXISTS friendships (
  local_user_id       TEXT NOT NULL REFERENCES users(user_id) ON DELETE CASCADE,
  peer_user_id        TEXT NOT NULL,
  peer_hub_url        TEXT NOT NULL,       -- Validated HTTPS SSRF-safe URL
  peer_ed25519_pub    TEXT NOT NULL,
  peer_x25519_pub     TEXT NOT NULL,
  last_migration_seq  INTEGER NOT NULL DEFAULT 0,
  share_cadence       TEXT NOT NULL CHECK (share_cadence IN ('none', 'daily', 'weekly', 'monthly', 'yearly')),
  share_detail_level  TEXT NOT NULL DEFAULT 'counts_only' CHECK (share_detail_level IN ('counts_only', 'titles_opt_in')),
  include_task_titles INTEGER NOT NULL DEFAULT 0, -- 0 = false, 1 = true
  server_seq          INTEGER NOT NULL,
  updated_at          INTEGER NOT NULL,
  PRIMARY KEY (local_user_id, peer_user_id)
);
CREATE INDEX IF NOT EXISTS idx_friendships_peer ON friendships(peer_user_id);
CREATE INDEX IF NOT EXISTS idx_friendships_local_seq ON friendships(local_user_id, server_seq);

-- 5. Unified E2EE Envelopes (Snapshots, Daily/Weekly/Monthly Reports, Nudges, 1:1 Reactions, Avatar Key Rotations)
CREATE TABLE IF NOT EXISTS envelopes (
  id           TEXT PRIMARY KEY,
  sender_id    TEXT NOT NULL,
  recipient_id TEXT NOT NULL,
  kind         TEXT NOT NULL CHECK (kind IN ('snapshot', 'daily_report', 'weekly_report', 'monthly_report', 'yearly_report', 'nudge', 'reaction_1to1', 'avatar_key_update')),
  dedup_key    TEXT NOT NULL,              -- Bound inside binary AAD (e.g. avatar:<avatar_hash>)
  pair_seq     INTEGER NOT NULL,           -- Per-pair monotonic seq (detects silent drops)
  eph_x25519   TEXT NOT NULL,              -- Base64 ephemeral X25519 pubkey
  ciphertext   TEXT NOT NULL,              -- Base64 AES-256-GCM box (<= 32 KB)
  inner_sig    TEXT NOT NULL,              -- Verify-then-Decrypt Ed25519 signature
  payload_size INTEGER NOT NULL,           -- Bytes charged to guest_slots.used_bytes
  server_seq   INTEGER NOT NULL,           -- Monotonic cursor for GET /sync?cursor=
  created_at   INTEGER NOT NULL,
  expires_at   INTEGER NOT NULL,
  UNIQUE (sender_id, recipient_id, dedup_key)
);
CREATE INDEX IF NOT EXISTS idx_env_recipient_seq ON envelopes(recipient_id, server_seq);
CREATE INDEX IF NOT EXISTS idx_env_expires ON envelopes(expires_at);

-- 6. Strict Private 1:1 E2EE Reactions (1 Upserted Pairwise Row per Sender + Recipient + Day)
-- Stores ONLY pairwise E2EE ciphertext (kind = 'reaction_1to1') — never plaintext emoji_code
-- and never exposed to any third friend or aggregated into counts.
CREATE TABLE IF NOT EXISTS private_reactions (
  sender_id    TEXT NOT NULL,
  recipient_id TEXT NOT NULL,
  target_day   TEXT NOT NULL,              -- Local YYYY-MM-DD (or target_ref scope)
  target_ref   TEXT,                       -- Optional envelope_id reference inside the 1:1 pair
  pair_seq     INTEGER NOT NULL,           -- Bound inside binary AAD
  eph_x25519   TEXT NOT NULL,              -- Base64 ephemeral X25519 pubkey
  ciphertext   TEXT NOT NULL,              -- Base64 AES-256-GCM box for {"emojiCode": ...}
  inner_sig    TEXT NOT NULL,              -- Verify-then-Decrypt Ed25519 signature
  server_seq   INTEGER NOT NULL,
  updated_at   INTEGER NOT NULL,
  PRIMARY KEY (sender_id, recipient_id, target_day)
);
CREATE INDEX IF NOT EXISTS idx_priv_react_pair_recv ON private_reactions(recipient_id, sender_id, server_seq);
CREATE INDEX IF NOT EXISTS idx_priv_react_pair_send ON private_reactions(sender_id, recipient_id, server_seq);
CREATE INDEX IF NOT EXISTS idx_priv_react_recv_seq  ON private_reactions(recipient_id, server_seq);

-- 7. Blocking, Post-Auth Replay Nonces & Authenticated Quota Buckets
CREATE TABLE IF NOT EXISTS blocked_users (
  blocker_id TEXT NOT NULL REFERENCES users(user_id) ON DELETE CASCADE,
  blocked_id TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (blocker_id, blocked_id)
);

-- Written ONLY AFTER Ed25519 signature verification succeeds (never on unauth traffic)
CREATE TABLE IF NOT EXISTS auth_nonces (
  user_id    TEXT NOT NULL,
  nonce      TEXT NOT NULL,
  expires_at INTEGER NOT NULL,
  PRIMARY KEY (user_id, nonce)
);
CREATE INDEX IF NOT EXISTS idx_nonces_expires ON auth_nonces(expires_at);

-- Authenticated per-user/per-friend quotas ONLY (unauth DDoS blocked in isolate + caches.default)
CREATE TABLE IF NOT EXISTS rate_limits (
  bucket_key   TEXT PRIMARY KEY,           -- e.g. nudge:<sender>:<recipient>, guest_day:<uid>:<ymd>
  hit_count    INTEGER NOT NULL,
  window_start INTEGER NOT NULL,
  locked_until INTEGER NOT NULL DEFAULT 0
);

-- 8. Encrypted Peer Profile Avatars (1 upserted row per hub user; max <= 64 KB ciphertext)
CREATE TABLE IF NOT EXISTS profile_avatars (
  user_id         TEXT PRIMARY KEY REFERENCES users(user_id) ON DELETE CASCADE,
  avatar_hash     TEXT NOT NULL,           -- 64-char lowercase hex SHA-256 of plaintext thumbnail
  mime_type       TEXT NOT NULL CHECK (mime_type IN ('image/jpeg', 'image/png', 'image/heic', 'image/webp')),
  byte_size       INTEGER NOT NULL CHECK (byte_size > 0 AND byte_size <= 65568), -- <= 64 KB + 28B AES-GCM overhead
  ciphertext_blob BLOB NOT NULL,           -- Raw AES-256-GCM combined bytes (12B nonce || ct || 16B tag)
  avatar_sig      TEXT NOT NULL,           -- Base64 Ed25519("taskaty-avatar-sig-v1" || ... || SHA256(ciphertext_blob))
  server_seq      INTEGER NOT NULL,        -- Monotonic hub sync_seq
  updated_at      INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_profile_avatars_seq ON profile_avatars(user_id, server_seq);
```

**Authorized Pairwise 1:1 Reaction Query (Strict Isolation Enforcement):**
```sql
-- ?1 = authenticated caller's user_id (verified via Ed25519 X-Taskaty-UID)
-- ?2 = single requested peer_id (must exist in caller's active friendships)
SELECT sender_id, recipient_id, target_day, target_ref,
       pair_seq, eph_x25519, ciphertext, inner_sig, server_seq, updated_at
FROM private_reactions
WHERE (sender_id = ?1 AND recipient_id = ?2)
   OR (sender_id = ?2 AND recipient_id = ?1)
ORDER BY server_seq ASC;
```
> **Explicitly Forbidden Queries (Never Allowed in Worker Code):** Any `GROUP BY emoji`, `COUNT(*)`, cross-friend fan-out join, or unscoped `WHERE recipient_id = ?` query executed on behalf of a non-owner caller is strictly prohibited. Even on `GET /sync`, each caller receives only `private_reactions` rows where `sender_id = caller_uid OR recipient_id = caller_uid`, rendered strictly inside the matching 1:1 peer popover.

### 6.2 Optional Ultra-Thin Global `uCode` Directory D1 Schema
```sql
CREATE TABLE IF NOT EXISTS directory_entries (
  u_code      TEXT PRIMARY KEY,            -- Rotatable TSK-XXXX-XX
  user_id     TEXT UNIQUE NOT NULL,        -- 26-char base32 (130-bit) immutable user_id
  hub_url     TEXT NOT NULL,               -- Validated HTTPS SSRF-safe URL
  ed25519_pub TEXT NOT NULL,
  x25519_pub  TEXT NOT NULL,
  seq         INTEGER NOT NULL,            -- Strictly monotonic (rejects new.seq <= old.seq)
  record_sig  TEXT NOT NULL,               -- Ed25519("taskaty-dir-v1" || ... || seq || updated_at)
  updated_at  INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_dir_updated ON directory_entries(updated_at);

-- 30-day cooldown preventing immediate re-claim/squatting of rotated uCodes
CREATE TABLE IF NOT EXISTS directory_tombstones (
  u_code             TEXT PRIMARY KEY,
  retired_by_user_id TEXT NOT NULL,
  expires_at         INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_dir_tomb_expires ON directory_tombstones(expires_at);
```

### 6.3 Worker HTTP API Endpoints

| Surface | Method & Path | Auth | Behavior / Security Constraints |
| :--- | :--- | :--- | :--- |
| **Hub Health** | `GET /health` | None | **0 D1 reads.** Returns strictly `{"status":"ok","schemaVersion":1,"workerVersion":"1.0.0"}` (no `OWNER_UID`, `uCode`, or guest counts). |
| **Profile & Rotation** | `POST /me/rotate-ucode` | Ed25519 (Owner/Guest) | Atomically updates `users.u_code` via `env.DB.batch([...])`; leaves `friendships` untouched. |
| **Monotonic Cursor Sync** | `GET /sync?cursor=<server_seq>&limit=100` | Ed25519 (Owner/Guest) | Returns `{items, next_cursor, has_more}` across `friend_requests`, `friendships`, `envelopes`, and caller-scoped `private_reactions` (`sender_id = caller OR recipient_id = caller`) using hub-assigned monotonic `server_seq` (zero same-second drops; zero cross-friend leakage). |
| **Local Store / Outbox** | `POST /envelopes` | Ed25519 (Owner/Guest) | Stores locally if recipient shares this hub (enforcing `32 KB` cap, `used_bytes <= quota_bytes` → `507`, `dedup_key` idempotency, and `1 / 30 min` nudge cooldown). For remote peers, Macs POST directly to `peer_hub_url/inbox` (or attach detached `envelope_auth_sig` for SSRF-validated hub relay). |
| **Federation Inbox** | `POST /inbox` | Ed25519 (Sender / Inner Sig) | Pre-D1 body/skew/edge-cache guard; verifies sender's Ed25519 signature against `friendships.peer_ed25519_pub` (or `key_binding_sig` for new requests); upserts `reaction_1to1` into `private_reactions` with zero fan-out; returns **`410 Gone` + `migration_cert`** if recipient is a migrated guest in 30d grace. |
| **Hub Migration Cert** | `POST /migrations` | Self-signed `migration_cert` | Plaintext verified `migration_cert` (`migration_seq > last_migration_seq` + SSRF-validated `new_hub_url`); updates `friendships.peer_hub_url` even while the friend's Mac is offline. |
| **Friend Requests** | `POST /requests`, `POST /requests/:id/respond` | Ed25519 | Verifies `from_user_id` derivation + `key_binding_sig`; enforces `idx_fr_pending_pair`, `max 10/day`, `max 20 pending`; accepts atomically via `env.DB.batch([...])`. |
| **Private 1:1 Reactions** | `PUT /peers/:peer_id/reactions/:target_day`, `GET /peers/:peer_id/reactions` | Ed25519 | Upserts 1 pairwise E2EE `reaction_1to1` envelope per `(sender_id, recipient_id, target_day)` (zero fan-out, zero aggregates); `GET` enforces `WHERE (sender_id = ?1 AND recipient_id = ?2) OR (sender_id = ?2 AND recipient_id = ?1)` strictly. |
| **Encrypted Peer Avatar Upload** | `PUT /profile/avatar` | Ed25519 (Owner/Guest) | `application/octet-stream` raw `ciphertext_blob` (pre-D1 reject `> 65_568 B`), headers `X-Avatar-Hash`, `X-Avatar-Mime`, `X-Avatar-Sig`. Verifies `avatar_sig` (`< 0.3 ms`), enforces guest `used_bytes + delta <= quota_bytes` (`507`), upserts `profile_avatars` + bumps `hub_sequences` via `env.DB.batch([...])`, evicts isolate/edge cache. |
| **Encrypted Peer Avatar Fetch** | `GET /profile/avatar/:user_id` | Ed25519 (`caller == :user_id`, OR active `friendships`, OR valid 7d `X-Taskaty-Avatar-Grant`) | Rejects unsigned (`401`) or unauthorized (`403`, never leaks existence) pre-D1. Checks isolate LRU / custom-domain `caches.default` post-auth; supports `If-None-Match: "<avatar_hash>"` → **`304 Not Modified`**; else `200 OK` (`application/octet-stream`, `ETag`, `X-Avatar-Mime`, `X-Avatar-Sig`, `Cache-Control: private, max-age=86400, must-revalidate`, `X-Content-Type-Options: nosniff`). |
| **Delete Peer Avatar** | `DELETE /profile/avatar` | Ed25519 (Owner/Guest) | Deletes caller's `profile_avatars` row, refunds guest `used_bytes`, evicts isolate/edge cache → `204 No Content`. |
| **Guest Hosting** | `POST /guests/request`, `POST /guests/:uid/approve`, `DELETE /guests/:uid` | Ed25519 (Owner for approve/revoke) | Edge-cache throttled on request; manages sponsored guest slots, quotas, and 30d migration grace. |
| **Atomic Block** | `POST /block/:peer_uid` | Ed25519 | Single `env.DB.batch([...])`: inserts `blocked_users`, deletes `friendships`, cancels pending `friend_requests`, purges unread `envelopes`. |
| **Directory Lookup** | `GET /v1/lookup/:uCode` | **Ed25519 Signed** | Max **5 lookups / 15 min** per `user_id` + IP (edge-cached) + **uniform-timing `404`**. Returns self-signed record. |
| **Directory Resolve** | `GET /v1/resolve/:user_id` | **Ed25519 Signed** | Migration fallback when a peer's old hub returns `403`/`404`/`410`/DNS error for `> 24h`. |
| **Directory Register** | `PUT /v1/register` | Self-signed Ed25519 | Verifies `user_id == deriveUserId(ed25519_pub)`, `record_sig`, `new.seq > old.seq`, SSRF-safe `hub_url`, `409` ownership/tombstone check, edge-cache + lightweight PoW/Turnstile. |

### 6.4 2025/2026 Cloudflare Free-Tier Quotas & Capacity Math

**Verified 2025/2026 Cloudflare Free Plan Limits (No Credit Card Required, Resets `00:00 UTC`):**

| Product | Verified Free Quota | Taskaty Engineering Notes |
| :--- | :--- | :--- |
| **Workers Free** | **100,000 req/day** (account-wide); **10 ms CPU/req**; **100 scripts**; 50 subrequests/req; 128 MB RAM; 64 env vars (5 KB ea); unmetered static assets (25 MiB/file, 20K files) | 10 ms counts *active CPU only* (network & D1 I/O excluded). Native Web Crypto Ed25519 takes `< 0.3–0.5 ms`. Over-quota returns Error `1027` / `429` / `1102` (`$0` charged). |
| **D1 Free** | **5,000,000 rows read/day**; **100,000 rows written/day**; **5 GB storage/account** (500 MB/DB); **10 DBs/account**; 7-day Time Travel; 1,000 queries/invocation | Index all lookup & `server_seq` cursor columns so every query scans `< 50` rows. Pre-D1 edge filtering ensures unauthenticated floods consume **0** D1 writes. |
| **Durable Objects (SQLite) Free** | **GA on Free plan:** **100,000 req/day**; **13,000 GB-s/day**; **5,000,000 SQLite rows read/day**; **100,000 rows written/day**; **5 GB storage/account**; 100 classes | **WebSocket Hibernation (`ctx.acceptWebSocket()`)** incurs **0 duration while idle** (20:1 WS message ratio). SQLite storage billing activated Jan 2026 for Paid only; Free remains `$0` hard-capped. |
| **Workers KV Free** | 100,000 reads/day; **1,000 writes/day**; 1,000 deletes/day; 1 GB storage | **DO NOT USE** for social inbox or `uCode` directory due to the 1,000 writes/day ceiling — use D1 instead. |
| **Cron Triggers Free** | **5 Cron Triggers/account** (max 3/Worker); min 1/min; 15 min max wall time | 1 daily pruning cron (`0 4 * * *`) uses 20% of the free quota. |

**Capacity Math:**
- **Personal Hub (1 Host + up to 10 Sponsored Guests, ~15 req/day/user):**
  - Requests: `11 × 15` = **165 req/day** (**0.16%** of 100,000/day free cap).
  - D1 reads (~50 indexed rows/sync): **< 6,000 rows/day** (**0.12%** of 5M/day cap).
  - D1 writes: **< 200 rows/day** (**0.20%** of 100K/day cap).
  - Storage (with 30-day envelope TTL + 13-month monthly report retention): **< 5 MB** (**1%** of 500 MB/DB cap).
- **Ultra-Thin Global `uCode` Directory (Single `$0` Account):**
  - Queried only on Add Friend / migration fallback (~1–2 lookups per new friendship). **100,000 lookups/day** supports **tens of thousands of active users at `$0/mo`**. If ever exceeded, upgrading only the directory Worker to **$5/mo Workers Paid** raises capacity to **10M req/mo + 25B D1 reads + 50M D1 writes**.
- **Reference Centralized Baseline** *(from `friends-and-performance-sharing.md`)*: Even if run centrally without BYO-Cloudflare, a single free Workers + D1 account handles **6,666–20,000 DAU** (`5–15 req/day/DAU`) before hitting the 100K req/day ceiling. BYO-Cloudflare multiplies that horizontally across every Host's own free account.

### 6.5 Phased Implementation Blueprint (Ready for Approval)

#### Worker Packages (Bundled as Single-File ES Modules inside `Taskaty.app/Contents/Resources/`)
- `worker/hub/worker.js` — Personal Hub Worker (pre-D1 edge-cache rate limiting, canonical `taskaty-http-v1` Ed25519 verification, SSRF-validated `hub_url` guard, `server_seq` cursor `/sync`, `/inbox`, `/migrations`, pairwise E2EE `/peers/:peer_id/reactions`, `env.DB.batch([...])` atomic transitions, guest-slot byte/req quotas, daily Cron pruning).
- `worker/directory/worker.js` — Optional thin `uCode` directory Worker deployed once by Eso on `esodevelops.com` (monotonic `seq`, 30-day tombstones, signed `/v1/lookup` + `/v1/resolve`, uniform-timing `404`).

#### macOS Swift Modules (Aligning with Existing `TaskatyCore` + `Taskaty` Layout)
- **`Sources/TaskatyCore/Social/Crypto/`**
  - `SocialKeychainStore.swift` — Generates & persists Ed25519 + X25519 `rawRepresentation` in Data Protection Keychain (`kSecClassGenericPassword`, `kSecUseDataProtectionKeychain: true`, `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`) + Argon2id/PBKDF2-600K Recovery Kit export/import + `resetBytes` zeroization.
  - `SocialCryptoEngine.swift` — `taskaty-http-v1` canonical request signer, full-transcript HKDF + length-prefixed AAD + Verify-then-Decrypt AES-256-GCM envelope engine (reports, nudges, and `reaction_1to1`), `migration_cert`, key-binding proofs, and 12–16 digit Safety Numbers.
- **`Sources/TaskatyCore/Social/Onboarding/`**
  - `CloudflareOAuthClient.swift` — PKCE (`S256`) flow with anti-port-squatting loopback listener (`127.0.0.1:0` / dual-stack `SO_REUSEADDR=0`, 256-bit `state`, 120s timeout), active `POST /oauth2/revoke` on exit/defer, + API Token Template URL fallback.
  - `CloudflareProvisioner.swift` — Idempotent 6-step `URLSession` pipeline with pre-flight D1/script checks, `schema_meta.owner_uid` guard, `409` subdomain retry, `ProvisioningState` rollback, and Claim Deployments Sandbox lock.
- **`Sources/TaskatyCore/Social/Sync/`**
  - `SocialModels.swift` — Codable DTOs for 130-bit `user_id`, `uCode`, friendships, report payloads (`[startUtc, endUtc]`, zero reaction-count side channels), nudges, pairwise `reaction_1to1` envelopes, guest slots, and `migration_cert`.
  - `SocialHubClient.swift` — Direct-to-peer `/inbox` delivery + cursor `/sync?cursor=` poller with explicit `User-Agent` (BIC-safe), SSRF URL validator, clock-skew bilingual banner trigger, `410` auto-migration, and signed `taskaty://add` URI parser.
  - `ReportScheduler.swift` — `Calendar.nextDate` DST-safe midnight scheduler, `Calendar(identifier: .iso8601)` week lock, `lastReportedLocalDate` IDL guard (`409` idempotent success), and 1-report multi-day wake catch-up cap.
- **`Sources/TaskatyCore/Services/`**
  - `PeerAvatarCodec.swift` — Tier 1 → Tier 2 `256×256` sRGB JPEG thumbnail encoder (`ProfileAvatarConfig` crop fidelity, 100% metadata stripped, `[0.80, 0.72, 0.62, 0.50]` ladder `≤ 64 KB`), AES-256-GCM AAD encryptor/decryptor (`taskaty-avatar-v1`), and defensive incoming decoder (`≤ 64 KB`, magic-byte + UTType whitelist, `≤ 512×512` pre-decode bomb guard, bounded `256×256` output).
  - `PeerAvatarCache.swift` — Disk cache under `PeerAvatars/<user_id>_<avatar_hash>.jpg` with `0600` POSIX permissions + `If-None-Match` (`304`) coordination.
- **`Sources/Taskaty/Views/Social/`**
  - **Simplified Single-Button `+` Popover (`SocialPopoverView.swift` / `SocialOnboardingSheet.swift`):** Exposes **ONLY** three crisp controls — **`Connect Cloudflare`** (one button opening browser OAuth PKCE like Claude / Antigravity, zero standing privilege), **`Add friend (iCode)`**, and **`Your iCode`** (copy/rotate). **Explicitly omitted from the UI:** `Friend's Hub`, `Private Key`, and manual `your-hub.workers.dev` URL fields.
  - `BalancedWingsSocialHeaderView.swift` & `FriendPopoverView.swift` — Adopts **Variation 1 (`Balanced Wings`)** around the dead-center avatar (Variations 2 & 3 archived in `Prototypes/social-minimal-v2.html`), **Red-Dot Hover Profile Invitations** (zero notification tab/box; localized via `TaskatyStrings.swift` EN + AR), `uCode` display/copy/rotate (unified with `AvatarOrbitHeaderView` & `ProfileDetailsView`), signed QR invite sheet, 12–16 digit Safety Number sheet, Share Report actions, Nudge picker, **strictly 1:1 per-friend curated 6-emoji reaction bar (`🔥 👏 💪 ❤️ 🎉 ☕`, zero aggregate counts)**, and per-friend privacy toggles.

#### Execution Stages (Post-Approval)
1. **Stage 1A — Crypto, Data Protection Keychain & Identity Unification:** `SocialKeychainStore`, `SocialCryptoEngine`, 130-bit `user_id` + `userICode → uCode` unification + comprehensive unit tests.
2. **Stage 1B — Hardened Hub Worker & Idempotent Auto-Provisioner:** Bundle `worker/hub/worker.js`, implement `CloudflareOAuthClient` (PKCE + revoke + Token Template fallback) and `CloudflareProvisioner`, verify end-to-end against a free Cloudflare test account.
3. **Stage 1C — Federation, Guest Hosting, 30d Graduation & Directory:** Deploy thin `uCode` directory + implement signed `taskaty://add` fallback, direct `/inbox` delivery, guest quotas, `migration_cert`, and `/v1/resolve`.
4. **Stage 1D — Travel-Safe Reports, Nudges, Private 1:1 Reactions & Bilingual `Balanced Wings` UI:** Build `ReportScheduler`, EN + AR structured nudges, pairwise E2EE `reaction_1to1` reactions (enforcing strict 1:1 isolation), clock-skew banner, and Variation 1 (`Balanced Wings`) macOS SwiftUI views.

---
---

# Part 2 — ASIDE / Separate Future Phase: Live Task Meetings, Timezone Scheduling & Zero-Cost Secure Audio/Video

> **Scope Notice:** Everything in **Part 2** is an **independent future phase** deferred until after Part 1 ships and stabilizes. It introduces zero changes to Part 1's D1 schema, onboarding permissions, or macOS app entitlements.

## 2.1 Timezone-Aware Scheduling & Counter-Proposal State Machine (USA ↔ UAE)

### Canonical Scheduling Data Model (Never Store Static Offsets)
Static UTC offsets (e.g., `+04:00` or `-05:00`) break across Daylight Saving Time transitions. Every meeting proposal persists **only canonical UTC ISO-8601 timestamps plus both participants' IANA timezone identifiers** (with meeting agenda/title and `call_room_secret` encrypted inside the E2EE payload):

```json
{
  "meeting_id": "mtg_01J...",
  "friendship_id": "pair_hash",
  "revision": 2,
  "status": "counter_proposed",
  "proposed_start_utc": "2026-12-26T15:00:00Z",
  "duration_minutes": 25,
  "proposer_uid": "uid_uae",
  "proposer_tz": "Asia/Dubai",
  "recipient_uid": "uid_usa",
  "recipient_tz": "America/New_York",
  "reason_code": "counter_unavailable_try_this",
  "call_provider": "hub_webrtc",
  "call_room_id": "rm_9f8a...",
  "updated_at_utc": "2026-12-25T14:10:00Z"
}
```

### DST Handling & Dual-Timezone Rendering (USA ↔ UAE Example)
`America/New_York` shifts between **UTC-5 (EST, winter)** and **UTC-4 (EDT, summer)**, whereas `Asia/Dubai` remains **UTC+4 (GST) year-round** (no DST). The gap shifts between **+9 hours** (Nov–Mar) and **+8 hours** (Mar–Nov). Taskaty computes both display labels dynamically at the exact proposed `Date` instant via `TimeZone(identifier:)`:

- **Winter instant (`2026-12-26T15:00:00Z`):** `10:00 AM EST (You) · 7:00 PM GST (Friend)` *(+9h gap)*
- **Summer instant (`2026-06-26T15:00:00Z`):** `11:00 AM EDT (You) · 7:00 PM GST (Friend)` *(+8h gap)*

### Counter-Proposal State Machine

```mermaid
stateDiagram-v2
    [*] --> proposed
    proposed --> accepted : Recipient Accepts
    proposed --> declined : Recipient Declines
    proposed --> counter_proposed : Propose New Time (revision++, swap roles)
    counter_proposed --> accepted : Other Peer Accepts
    counter_proposed --> declined : Other Peer Declines
    counter_proposed --> counter_proposed : Counter Again (revision++, swap roles)
    proposed --> cancelled : Either Party Cancels
    counter_proposed --> cancelled : Either Party Cancels
    accepted --> cancelled : Either Party Cancels
    proposed --> expired : now > start + duration
    counter_proposed --> expired : now > start + duration
```

- **`accepted`:** Locks `proposed_start_utc` and unlocks the call join button 10 minutes before start.
- **`counter_proposed`:** Swaps `proposer_uid ↔ recipient_uid`, increments `revision`, sets new `proposed_start_utc`, and attaches a structured localized counter-proposal prompt (no free-text required):

| Action / Prompt | English (EN) | Arabic (AR) |
| :--- | :--- | :--- |
| Accept | *Accept Time* | *قبول الموعد* |
| Decline | *Decline* | *رفض* |
| Propose New Time | *Propose New Time* | *اقتراح وقت آخر* |
| `counter_unavailable_try_this` | *Sorry, I won't be available at this time — what about [time]?* | *عذراً، لن أكون متاحاً في هذا الوقت — ما رأيك في [الوقت]؟* |

---

## 2.2 2025/2026 Zero-Cost & Secure Audio/Video Comparison Matrix

| Solution | 2025/2026 Free Quota | Credit Card Required? | Overages / Paid Tier | Encryption (E2EE) | Critical 2025/2026 Caveats |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **1. DIY P2P WebRTC on User's Cloudflare Worker** *(Recommended)* (`https://<hub>/meet/<room>#<key>`) | • **SQLite Durable Objects Free:** 100K req/day, 13,000 GB-s/day, 5 GB, **WebSocket Hibernation 20:1 msg ratio** (`$0` idle)<br>• **STUN (`stun.cloudflare.com:3478`):** Free & unlimited<br>• **Cloudflare Realtime TURN:** **1,000 GB/mo free** (pooled with SFU) | • **Workers + DO + STUN:** **NO card**<br>• **Cloudflare Realtime TURN (`rtc.live.cloudflare.com`):** **YES** — self-serve metered Realtime requires a verified payment method on file | Workers Paid **$5/mo**; Realtime TURN/SFU **$0.05/GB** past 1,000 GB | **True P2P DTLS-SRTP** (TURN relays only encrypted packets) + directional HKDF HMAC signaling auth + DTLS-SAS + optional `RTCRtpScriptTransform` (SFrame) | **Best overall fit:** Direct P2P via free STUN works ~80–85% of calls with `$0` & no card. Adding optional Realtime TURN enables **TURN over TLS on TCP 443 (`turns:turn.cloudflare.com:443?transport=tcp`)**, critical for strict NATs & UAE networks. |
| **2. Cloudflare Realtime SFU & RealtimeKit** | • **SFU:** shares **1,000 GB/mo free** (TURN into SFU is free)<br>• **RealtimeKit:** **10,000 free A/V participant-mins/mo** (+10,000 audio-only) | **YES** (payment method required for metered Realtime products) | SFU **$0.05/GB**; RealtimeKit **$0.002/min** A/V (`$0.0005/min` audio) | DTLS-SRTP to SFU; requires client **SFrame / `RTCRtpScriptTransform`** for true E2EE | Overkill for 1-on-1 calls (P2P needs no SFU); good upgrade path only if Taskaty later adds 4+ person accountability rooms. |
| **3. LiveKit Cloud (Build Plan)** | **~5,000 WebRTC mins**, **50 GB** downstream, **5 concurrent sessions** (+1,000 AI agent mins) | **NO** (hard cap; pauses when exhausted, zero surprise bills) | **Ship: $50/mo** (steep cliff) | Native client SDK **E2EE** (`RTCRtpScriptTransform`) | Generous no-card sandbox, but **$50/mo** cliff once you pass 5 concurrent sessions or 50 GB/mo. |
| **4. Daily.co** | **10,000 free participant-mins/mo** (+`$15` credit if adding card) | **NO** to start/prototype | **$0.004 / participant-min** past 10K mins | DTLS-SRTP (SFU) + optional **true P2P E2EE** mode | Clean SDK and smooth pay-as-you-go ramp (`$0.004/min`) without a `$50` jump. |
| **5. Jitsi (`meet.jit.si`)** | Free ad-hoc browser calls, **95-minute cap** | **NO** (requires Google/GitHub/Facebook login for moderator) | Self-host VPS or **8x8 JaaS** | Optional E2EE toggle (SFrame) | **Poor UX:** Guests stall at *"Waiting for moderator"* until someone logs in with Google/GitHub/Facebook; **free iframe embedding is unsupported** and hits strict cutoffs (historically 5-min embed limit). |
| **6. VDO.Ninja** | **100% free** unlimited P2P + free geo-distributed public TURN (`&turn=...&relay`) | **NO** (no account) | Free / community-funded | P2P DTLS-SRTP + optional **`&e2ee&password=...`** | Zero infrastructure to operate, but relies on external `vdo.ninja` domain & community TURN uptime (reasonable optional fallback). |
| **7. Apple FaceTime Links** | **100% free**, unlimited; joinable via macOS native or Windows/Android Chrome/Edge (no Apple Account for guest) | **NO** (host needs Mac/iPhone/iPad) | `$0` forever | **Native Apple E2EE** | **⚠️ CRITICAL USA ↔ UAE BLOCKER:** Apple FaceTime is **blocked/restricted on UAE telecom networks (e& / Etisalat & du under TDRA VoIP regulations)** — fails for UAE users without a VPN. Never rely on FaceTime Links as the sole call option. |

---

## 2.3 Call Security Hardening & USA ↔ UAE 3-Tier Network Resilience

- **1-on-1 P2P DTLS-SRTP + SAS Verification:** Media keys negotiate directly between Peer A and Peer B (TURN relays only encrypted SRTP packets). Both peers also display a short **DTLS-fingerprint Short Authentication String (SAS)** in the call UI for out-of-band MITM verification.
- **Scrubbed `#fragment` Hygiene & Host JS-Integrity Boundary:**
  - Meeting URLs pass the 256-bit ephemeral secret in `#fragment` (`https://<origin>/meet/<roomId>#<base64urlKey>`), which browsers never transmit in HTTP requests.
  - **Line 1 of `/meet` bootstrap JS** reads `location.hash` into an in-memory closure and immediately executes **`history.replaceState(null, "", location.pathname)`** — preventing `#key` leakage into browser history, iCloud/Google Tab Sync, or accidental screen shares.
  - `/meet` responses enforce **`Referrer-Policy: no-referrer`**, strict CSP (`script-src 'self'`, zero third-party scripts), and a **2-hour single-use room TTL**.
  - **Host JS-Integrity Boundary:** Because an untrusted Host serving `/meet` HTML/JS could inject JS to read `#fragment`, **sponsored Guest calls (and high-assurance calls) serve static `/meet` assets from a signed, SRI-pinned `meet.esodevelops.com` origin** and connect to the Worker Durable Object strictly as a blind WebSocket signaling relay.
- **Directional HKDF Signaling Auth (Anti-Reflection & Anti-Rogue-ICE):**
  - Derive distinct subkeys from the room secret via HKDF: `sdp-caller-v1`, `sdp-callee-v1`, and `sframe-v1`.
  - HMAC-authenticate **every** signaling message (`offer`, `answer`, `ice-candidate`, `bye`) with a strictly monotonic `seq` number (preventing offer reflection, replay, and rogue ICE candidate injection).
- **TURN Credential Billing-Abuse Guard:**
  - Store the Cloudflare Realtime API token strictly in **Worker Secrets** (never `plain_text` bindings or client bundles).
  - Gate TURN minting behind a **room-scoped signed auth ticket** validated against an **`accepted` meeting window** (`start - 10m .. end + 30m`), enforcing short TURN credential TTL (**`≤ 900–3600s`**) plus per-room and daily mint caps.
- **USA ↔ UAE DPI Resilience — 3-Tier Fallback Ladder:**
  UAE ISPs (**e& / Etisalat** and **du**) block FaceTime and throttle raw UDP VoIP via DPI, and strict corporate firewalls can occasionally block even `turns:443`. Taskaty implements an explicit 3-tier ladder:
  1. **Tier 1:** Direct P2P via `stun.cloudflare.com:3478` (~80–85% of calls, `$0`, no card).
  2. **Tier 2:** Relayed P2P via **TURN over TLS on TCP port 443 (`turns:turn.cloudflare.com:443?transport=tcp`)**, disguised as standard TLS/443 HTTPS traffic.
  3. **Tier 3:** Automatic **audio-only bitrate downgrade**, plus a **15-second ICE-failure diagnostic** (replacing infinite spinners) that surfaces a clear firewall/DPI notice and offers a one-click external fallback call link.

---

## 2.4 macOS Call UX — Default Browser (`NSWorkspace.shared.open`) vs. Embedded `WKWebView`

**Strong Recommendation: Launch calls in the user's default browser via `NSWorkspace.shared.open(url)`.**

| Dimension | Default Browser (`NSWorkspace.shared.open`) — **Recommended** | Embedded `WKWebView` (macOS 14/15) — *Not Recommended* |
| :--- | :--- | :--- |
| **Taskaty Permissions & Entitlements** | **Zero** camera/mic prompts or entitlements in Taskaty (`NSCameraUsageDescription`, `NSMicrophoneUsageDescription`, `com.apple.security.device.camera`, and `com.apple.security.device.audio-input` are **not needed**). | Requires both `Info.plist` usage descriptions **plus** App Sandbox camera & audio-input entitlements, plus implementing `WKUIDelegate.webView(_:requestMediaCapturePermissionFor:initiatedByFrame:type:decisionHandler:)`. |
| **WebRTC Quality & Features** | Full native Chrome/Safari/Arc camera pickers, hardware AEC, background blur, and screen sharing with zero WebView bugs. | Must serve strictly over `https://` (never `file://`) for Web Workers & `RTCRtpScriptTransform` (supported in macOS 14 Sonoma / 15 Sequoia WebKit); limited screen-sharing & device controls. |
| **Security Isolation** | Browser security updates ship independently of Taskaty; `#fragment` E2EE keys never enter the Taskaty process after launch. | Shares app sandbox surface with media codecs and WebRTC stack. |

---

# Part 3 — Security & Rare Edge-Cases Hardening Summary

Every architectural, cryptographic, quota, and edge-case finding identified during the red-team security review (`#221`) is integrated across Parts 1 and 2 as summarized below:

| # | Severity | Threat / Edge Case | Integrated Architectural Mitigation |
| :---: | :---: | :--- | :--- |
| **1** | **CRITICAL** | Hub-to-hub signing contradiction (hub lacks user's private key) & SSRF via `peer_hub_url` | Decoupled transport vs. sender auth (direct Mac → `peer_hub_url/inbox` primary, detached sender-signed `envelope_auth_sig` relay fallback; `/inbox` verifies inner sender Ed25519 sig) + strict `https://` `workers.dev` / allowlist SSRF guard (`redirect: "manual"`, 5s timeout, 64 KB cap). *(§3.1, §6.3)* |
| **2** | **CRITICAL** | Unauthenticated DDoS exhausting D1 100K writes/day quota | Pre-D1 memory guard (`32 KB` cap, skew check) + in-isolate & `caches.default` salted-IP rate limiting; **zero D1 writes on unauthenticated/failed traffic**; D1 `auth_nonces(user_id, nonce)` written only post-Ed25519 verification; max 20 pending unknown requests with edge IP cap (`3/10m`). *(§5.4, §6.1)* |
| **3** | **CRITICAL** | AAD missing `dedup_key`/`pair_seq`, delimiter ambiguity & unsigned plaintext reactions | Length-prefixed binary AAD (`"taskaty-e2ee-v1" || LP(...) || UInt64BE(pair_seq)`), domain-separated `inner_sig` with strict **Verify-then-Decrypt**, and pairwise E2EE `reaction_1to1` rows in `private_reactions` (zero plaintext emojis or Host forgery). *(§4.4, §4.5, §5.3, §6.1)* |
| **4** | **CRITICAL** | Directory rollback, `uCode` squatting/hijacking, unsigned lookups & weak 6-digit TOFU | Monotonic `seq` on `directory_entries`, `user_id` derivation & `409` ownership checks, **30-day `directory_tombstones`**, edge-cache + PoW/Turnstile on register, **Ed25519-signed `/v1/lookup`** with uniform-timing `404`, **12–16 digit Safety Numbers** binding Ed25519+X25519, and signed/expiring `taskaty://add` links. *(§3.2, §5.3, §6.2)* |
| **5** | **CRITICAL** | Guest graduation E2EE contradiction & offline-friend / vanished-host race | Plaintext self-signed **`migration_cert`** (verifiable by offline hubs), **30-day Dual-Inbox Grace Window** returning **`410 Gone` + `migration_cert`**, plus directory **`GET /v1/resolve/:user_id`** fallback after `>24h` delivery failure. *(§3.1, §6.1, §6.3)* |
| **6** | **HIGH** | OAuth loopback port-squatting, missing `state`/timeout, unrevoked tokens & legacy Keychain | `127.0.0.1:0` (or atomic dual-stack) with `SO_REUSEADDR=0`/`SO_REUSEPORT=0`, 256-bit constant-time `state`, exact `redirect_uri`, single-use code, 120s timeout, `no-store`/`no-referrer`, active **`POST /oauth2/revoke`** (incl. `defer`), `resetBytes`/`memset_s` zeroization, and **`kSecUseDataProtectionKeychain: true`**. *(§2.1, §2.5, §5.1)* |
| **7** | **HIGH** | Provisioning non-atomicity, orphaned D1 DBs & script/subdomain collisions | Pre-flight `GET /d1/database` & `GET /workers/scripts`, `schema_meta.owner_uid` check before overwrite (prompting to adopt or use `taskaty-hub-2`), `409` subdomain retry (`taskaty-<hex8>`), and session-scoped `ProvisioningState` rollback. *(§2.4, §6.1)* |
| **8** | **HIGH** | Ed25519 request canonicalization missing `HOST`/`QUERY`, smuggling & clock-skew lockout | Length-prefixed `"taskaty-http-v1"` signing `METHOD`, `HOST_LOWER`, `PATHNAME`, sorted `CANONICAL_QUERY`, `UID`, `TS`, `NONCE`, and `SHA256_RAW(body)`; `401 clock_skew` surfaces bilingual macOS Automatic Date & Time banner (never auto-re-signs with server time). *(§5.2)* |
| **9** | **HIGH** | Malicious Host silent drops, D1 tampering & unenforced guest quotas | Per-pair monotonic `pair_seq` drop detection, **local Mac DB as sole authority** for peer key pins & blocks, enforced `32 KB` ciphertext + `500 req/day` + `used_bytes <= quota_bytes` (`507`), and explicit Host metadata threat boundary. *(§1, §3.1, §5.3, §5.4)* |
| **10** | **HIGH** | Static HKDF `info`, unspecified recovery KDF, key loss & multi-Mac races | Full-transcript HKDF `info` binding both peers' keys, 96-bit CSPRNG nonce, all-zero ECDH rejection + `ephPriv` zeroization, **Argon2id / PBKDF2-600K** (or 256-bit key) Recovery Kit, single-active-device / `device_id` tie-breaker, and Clean Re-Key flow. *(§5.1, §5.3)* |
| **11** | **HIGH** | Part 2 `#fragment` history leak, partial SDP auth, TURN billing abuse & Host JS trust | Line-1 `history.replaceState` + `no-referrer` + strict CSP + 2h room TTL, directional HKDF subkeys (`sdp-caller-v1`/`sdp-callee-v1`/`sframe-v1`) HMAC-signing all signaling messages (`offer`/`answer`/`ice-candidate`/`bye`) + `seq` + DTLS-SAS, ticket-gated short-TTL (`≤900–3600s`) TURN in Worker Secrets, and SRI-pinned `meet.esodevelops.com` for guest calls. *(§2.3)* |
| **12** | **MEDIUM** | `GET /sync?since=<ts>` same-second & clock-skew message loss | Hub-assigned monotonic **`server_seq`** across synced tables with paginated `GET /sync?cursor=<server_seq>&limit=100` returning `{items, next_cursor, has_more}`. *(§6.1, §6.3)* |
| **13** | **MEDIUM** | `friend_requests` key spoofing, duplicate pending floods & incomplete block cleanup | Verified `from_user_id` derivation + `key_binding_sig`, partial unique index `idx_fr_pending_pair`, atomic **`env.DB.batch([...])`** block cleanup (blocking + friendship + requests + unread envelopes), and `display_name` control/BiDi stripping (`U+202A–U+202E`, `U+2066–U+2069`). *(§4.1, §5.4, §6.1)* |
| **14** | **MEDIUM** | `user_id` 80-bit birthday margin & `GET /health` info leakage | Upgraded `user_id` to **26 base32 chars (130 bits)** (`2^65` birthday bound); `GET /health` strictly **0 D1 reads** with zero owner/user metadata. *(§4.1, §6.1, §6.3)* |
| **15** | **RARE** | Timezone travel, International Date Line, DST 23h/25h days & long-sleep report flood | `Calendar.nextDate(..., matchingPolicy: .nextTimePreservingSmallerComponents)`, `lastReportedLocalDate` + `409` idempotent success, **1-report multi-day wake catch-up cap**, `[startUtc, endUtc]` payload bounds, and **`Calendar(identifier: .iso8601)`** week keys. *(§4.3, §6.5)* |
| **16** | **RARE** | Strict corporate/UAE DPI blocking `turns:443` & Claim Deployments 60-min deletion cliff | 3-tier Part 2 fallback ladder (`stun:3478` → `turns:443/tcp` → audio-only downgrade + 15s ICE-failure diagnostic with external fallback link); Claim Deployments locked in Sandbox Preview mode (blocking real friends/directory) until permanently claimed. *(§2.3, §2.3 Aside)* |
| **17** | **INVARIANT** | Cross-friend reaction leakage, aggregate count exposure & side-channel inference | **Strict Private 1:1 Reaction Isolation:** Pairwise E2EE `reaction_1to1` envelopes in `private_reactions(sender_id, recipient_id, target_day)`, Worker queries strictly scoped to `(sender_id = ?1 AND recipient_id = ?2) OR (sender_id = ?2 AND recipient_id = ?1)`, forbidden `GROUP BY`/`COUNT(*)`/fan-out, zero `total_reaction_count`/`last_reacted_at` in shared snapshots, and 1:1 per-friend curated 6-emoji rendering in Variation 1 (`Balanced Wings`). *(§4.5, §5.3, §6.1, §6.3)* |
| **18** | **PRIVACY / DoS** | Avatar scraping via `uCode`, decompression bombs, EXIF/GPS leaks & `*.workers.dev` cache miss | **Zero-Cost E2EE Peer Avatars (`D1 profile_avatars`):** Tier 2 `256×256` metadata-stripped sRGB JPEG (`≤ 64 KB`), per-upload AES-256-GCM `avatar_key` + `avatar_sig` (rotated on edit for forward secrecy), 0-RTT inline E2EE invite preview (`≤ 24 KB`) or 7d `X-Taskaty-Avatar-Grant` (`401`/`403` non-existence-leaking), `PeerAvatarCodec` magic-byte/UTType + `≤ 512×512` pre-decode bomb guard, and isolate LRU + client `ETag`/`304` + custom-domain `caches.default`. *(§4.6, §6.1, §6.3, §6.5)* |
| **19** | **PRIVACY / UX** | Friend-hosted metadata exposure & standing Cloudflare OAuth privilege | **Solo-Hub Only + Zero-Standing-Privilege Invariant:** Sponsored Guest / `Friend's Hub` removed from main rollout (eliminating host timing/social-graph metadata risk). OAuth strictly omits `offline_access`, stores zero tokens on disk/Keychain, and unconditionally calls `POST /oauth2/revoke` (RFC 7009) after the ~3s setup; `+` popover reduced to `Connect Cloudflare`, `Add friend (iCode)`, and `Your iCode`. *(§1, §2.1, §2.5, §3.1, §6.5)* |

---

# Part 4 — Verified 2025/2026 References

### Cloudflare Onboarding, Provisioning & Free-Tier Quotas
- Cloudflare Self-Managed OAuth Overview: https://developers.cloudflare.com/fundamentals/oauth/
- Create a Self-Managed OAuth Client: https://developers.cloudflare.com/fundamentals/oauth/create-oauth-client/
- Integrate with Cloudflare OAuth: https://developers.cloudflare.com/fundamentals/oauth/integrate-with-cloudflare/
- Cloudflare API Token Template URLs: https://developers.cloudflare.com/fundamentals/api/how-to/api-token-template-urls/
- Cloudflare Claim Deployments (Temporary Accounts API): https://developers.cloudflare.com/workers/platform/claim-deployments/
- Cloudflare Workers Limits: https://developers.cloudflare.com/workers/platform/limits/
- Cloudflare Workers Pricing: https://developers.cloudflare.com/workers/platform/pricing/
- Cloudflare D1 Pricing & Free Tier: https://developers.cloudflare.com/d1/platform/pricing/
- Cloudflare Durable Objects Pricing (SQLite Free Plan & WebSocket Hibernation): https://developers.cloudflare.com/durable-objects/platform/pricing/
- Cloudflare Workers KV Limits: https://developers.cloudflare.com/kv/platform/limits/

### Apple `CryptoKit` & macOS Security / WebKit
- Storing `CryptoKit` Keys in the Keychain: https://developer.apple.com/documentation/cryptokit/storing_cryptokit_keys_in_the_keychain
- `Curve25519.KeyAgreement` (X25519): https://developer.apple.com/documentation/cryptokit/curve25519/keyagreement
- `Curve25519.Signing` (Ed25519): https://developer.apple.com/documentation/cryptokit/curve25519/signing
- `WKUIDelegate` Media Capture Permissions: https://developer.apple.com/documentation/webkit/wkuidelegate/3763087-webview
- MDN `RTCRtpScriptTransform` (SFrame E2EE): https://developer.mozilla.org/en-US/docs/Web/API/RTCRtpScriptTransform

### Phase 2 (Aside) Audio/Video Providers
- Cloudflare Realtime Pricing (1,000 GB Free Tier): https://developers.cloudflare.com/realtime/pricing/
- Cloudflare Realtime TURN & STUN (`stun.cloudflare.com:3478`, `turns:turn.cloudflare.com:443?transport=tcp`): https://developers.cloudflare.com/realtime/turn/
- LiveKit Cloud Pricing: https://livekit.io/pricing
- Daily.co Pricing: https://www.daily.co/pricing/
- Daily.co Security & E2EE: https://www.daily.co/security/
- Jitsi Blog (Moderator Auth & Platform Policies): https://jitsi.org/blog/
- Jitsi Handbook (Embedding Policies): https://jitsi.github.io/handbook/
- VDO.Ninja Privacy & Security (E2EE): https://docs.vdo.ninja/guides/privacy-and-security
- VDO.Ninja TURN Servers: https://docs.vdo.ninja/common-errors-and-known-issues/turn-servers
- Apple FaceTime Web Links: https://support.apple.com/en-us/109364
