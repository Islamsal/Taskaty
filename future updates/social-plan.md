# Taskaty Social Architecture Blueprint

> **Status:** Research & Architecture Blueprint — Awaiting approval before implementation.  
> **Author:** Eso  
> **Target App:** Taskaty (macOS 14+ native Swift / SwiftUI, English & Arabic localized)  
> **Scope Boundary:** **Part 1** defines the core zero-cost social system (Main Scope). **Part 2** is an explicitly separated **ASIDE / Future Phase** covering live task meetings, timezone scheduling, and secure WebRTC audio/video. No Swift source files are modified by this blueprint.

---

## Scope Separation at a Glance

| Track | Scope | Core Capabilities | Target Phase |
| :--- | :--- | :--- | :--- |
| **Part 1 — Main Social System** | **Core Scope** | BYO-Cloudflare zero-touch onboarding (OAuth PKCE + Token Template fallback), Host + Friend-Sponsored Guest + P2P Federation topology, rotatable `uCode` (`TSK-XXXX-XX`), Share Report (Snapshot / Daily Auto / Weekly & Monthly), pre-made nudges & curated emoji reactions (EN + AR), `CryptoKit` Ed25519 + X25519/AES-GCM E2EE, D1 schema & Worker API | **Phase 1 (Core Rollout)** |
| **Part 2 — Live Meetings & A/V** | **ASIDE / Separate Future Phase** | UTC + IANA timezone scheduling & counter-proposals (USA ↔ UAE DST-safe), zero-cost P2P WebRTC hosted on the user's Cloudflare Worker (free SQLite DO signaling + STUN + optional TLS/443 TURN), browser-launched calls (`NSWorkspace.shared.open`) with `#fragment` E2EE room keys | **Phase 2+ (Deferred / Separate Approval)** |

---

# Part 1 — Main Social System (Core Scope)

## 1. Executive Summary & 2026 Platform Comparison Matrix

### Architectural Thesis
Taskaty's social layer runs at **$0/month with no credit card required** by giving every willing user their own personal micro-hub on **Cloudflare Workers + D1 (SQLite)** — provisioned automatically from inside Taskaty in seconds — while allowing friends without a Cloudflare account to join as **E2EE-blind sponsored guests** on a Cloudflare-connected friend's hub and **graduate seamlessly** to their own hub later.

- **Zero central SaaS bill or shutdown risk:** Daily reports, nudges, reactions, and friend state never touch a central database. Each personal hub sits inside its owner's own 100,000 req/day Free tier.
- **Zero-trust privacy even when friend-hosted:** Every payload is end-to-end encrypted (`CryptoKit` X25519 + HKDF-SHA256 + AES-256-GCM) and signed (Ed25519) on the user's Mac before transmission. Even if User A hosts User B as a guest, User A's D1 database stores only opaque ciphertext for User B's interactions with User C.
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
  - OIDC Discovery: `https://dash.cloudflare.com/.well-known/openid-configuration`
  - JWKS: `https://dash.cloudflare.com/.well-known/jwks.json`
  - Scope Catalog: `GET https://api.cloudflare.com/client/v4/oauth/scopes`
- **Native macOS Configuration:**
  - Flow: Authorization Code + **PKCE (`code_challenge_method=S256`)**
  - Client auth: `token_endpoint_auth_method: "none"` (public native client — zero embedded secret)
  - Redirect URI: loopback `http://localhost:<ephemeral_port>/callback` handled via `ASWebAuthenticationSession` or an ephemeral local loopback listener
  - Supports `optional_scopes` for progressive permission requests (e.g., requesting only core hub scopes in Phase 1).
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
- **Fallback UX:** Clicking opens Cloudflare Dashboard pre-populated with exact permissions → user signs in → clicks **Continue to summary** → **Create Token** → pastes token once into Taskaty (no automatic callback).

### 2.3 Optional Flow — Claim Deployments vs. Why "Deploy to Cloudflare" Button Is Rejected
- **"Deploy to Cloudflare" Button (`https://deploy.workers.cloudflare.com/?url=https://github.com/OWNER/REPO`):** Auto-provisions Worker + D1 (`database_id = ""` auto-injected, running `wrangler d1 migrations apply DB --remote && wrangler deploy`) + Cron + `workers.dev`. **Rejected as primary UX** because it **requires a GitHub or GitLab account** (clones the repo into the user's Git account for Workers Builds CI/CD).
- **Optional — Claim Deployments (Temporary Accounts API, 2026):** `POST /client/v4/provisioning/previews/challenge` (or `wrangler deploy --temporary`) provisions a live Worker + **D1** + **Durable Objects** + KV with **zero GitHub and zero Cloudflare account upfront**, returning a live `*.workers.dev` URL plus a **60-minute Claim URL** (migrates permanently to the user's Cloudflare account if claimed within 60 minutes; automatically deleted otherwise). Useful as an optional *"Try Instant Hub → Claim in 60 min"* onboarding flow alongside primary OAuth PKCE.

### 2.4 Exact 6-Step Cloudflare REST API Provisioning Pipeline (Pure Swift `URLSession`)

All calls target `https://api.cloudflare.com` with `Authorization: Bearer <token>` and stay far below Cloudflare's `1,200 req / 5 min` control-plane rate limit (~6 requests total):

1. **List Accounts:**
   - `GET /client/v4/accounts`
   - Select the user's `account_id` (if multiple exist, present a picker in Taskaty).
2. **Check / Register Account `*.workers.dev` Subdomain:**
   - `GET /client/v4/accounts/{account_id}/workers/subdomain`
   - If `404` / unset: **`PUT`** `/client/v4/accounts/{account_id}/workers/subdomain` with body `{"subdomain": "<slug>"}`.
   - *(Important: HTTP method is **`PUT`**, not `POST`.)*
3. **Create D1 Database & Apply Schema DDL:**
   - `POST /client/v4/accounts/{account_id}/d1/database` with `{"name": "taskaty-hub-db"}` → extract `result.uuid`.
   - `POST /client/v4/accounts/{account_id}/d1/database/{database_id}/query` with `{"sql": "CREATE TABLE IF NOT EXISTS ..."}` (or `/raw` for compact array responses).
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
6. **Attach Daily Cleanup Cron Trigger (Optional, Recommended):**
   - `PUT /client/v4/accounts/{account_id}/workers/scripts/{script_name}/schedules` with `{"schedules": [{"cron": "0 4 * * *"}]}` (or pass `schedules` inside the Step 4 multipart `metadata`). Prunes expired envelopes, nonces, and rate-limit buckets once daily.

### 2.5 Least-Privilege Token Lifecycle & Operational Gotchas
- **Immediate Token Discard:** Immediately after Step 6 succeeds (and `/health` verifies the live Worker), Taskaty **permanently discards** the Cloudflare OAuth access/refresh token (or pasted API token) from memory and never stores it in Keychain. All daily social traffic authenticates strictly against the deployed Worker using Taskaty's own Ed25519 keypair. Re-authorization is only requested if the user explicitly triggers a Worker schema/code upgrade.
- **Browser Integrity Check (BIC) Gotcha:** Cloudflare enables BIC by default on `*.workers.dev` routes. Taskaty's `URLSession` **must** send a clean explicit `User-Agent` header (e.g., `Taskaty/1.0 (Macintosh; macOS)`) on every hub request to prevent false-positive `HTTP 403` blocks.
- **Avoid Card-Gated Add-ons:** Never auto-provision R2 or Workers Paid add-ons during onboarding; both require a credit card on file.

---

## 3. Zero-Cost Network Topology & Hybrid `uCode` Discovery

```mermaid
flowchart LR
    Dir["Thin $0 uCode Directory\n(1 Taskaty Worker + D1)\nLookup ONLY on Add / Migrate"]

    subgraph HubA["User A Personal Hub (Free Cloudflare)"]
        WA["taskaty-hub.subA.workers.dev\n+ D1 (E2EE Envelopes)"]
    end

    subgraph HubB["User B Personal Hub (Free Cloudflare)"]
        WB["taskaty-hub.subB.workers.dev\n+ D1 (E2EE Envelopes)"]
    end

    MacA["User A (Host)\nTaskaty.app"] <-->|"Ed25519 Signed HTTPS"| WA
    MacGuest["User C (Guest — No CF Account)\nTaskaty.app"] <-->|"Guest Slot (Ed25519)\nE2EE Ciphertext Only"| WA
    MacB["User B (Host)\nTaskaty.app"] <-->|"Ed25519 Signed HTTPS"| WB

    WA <-->|"Direct P2P Signed Webhooks\nPOST /inbox (Zero Central Relay)"| WB
    MacA -.->|"1-time uCode lookup\n(or offline taskaty://add QR)"| Dir
    MacB -.->|"1-time uCode lookup\n(or offline taskaty://add QR)"| Dir
```

### 3.1 Three Network Roles
1. **Host (User A — Free Cloudflare Account):**
   - Auto-provisions `https://taskaty-hub.<subA>.workers.dev` + D1.
   - Worker pins `OWNER_UID` and `OWNER_PUBKEY` (Ed25519). Host controls guest quota and friend rules.
2. **Guest / Sponsored Friend (User B — NO Cloudflare Account):**
   - **Requesting Hosting:** User B can tap **"Ask a Friend to Host Me"** in Taskaty, which generates a signed guest-request token (or sends via a friend's `uCode` / invite link) containing User B's `(user_id, ed25519_pub, x25519_pub, displayName)`.
   - **Scoped Guest Slot:** Host A approves in one click, creating a row in `guest_slots` bound strictly to User B's `ed25519_pub` (no password, configurable quota such as max 15 friends / 5 MB). User B can only read/write their own mailbox and permitted friendships.
   - **Hub-Blind Privacy:** Because every report, nudge, and reaction is E2EE between sender and recipient (Section 5.3), Host A's D1 database cannot decrypt User B's exchanges with any third friend C.
   - **Seamless Graduation:** Whenever User B later connects their own free Cloudflare account, Taskaty:
     1. Auto-provisions User B's personal hub (`taskaty-hub.<subB>.workers.dev`).
     2. Exports User B's friendships and re-publishes User B's self-signed directory record with the new `hub_url`.
     3. Emits Ed25519-signed `POST /inbox` (`kind: "endpoint_migrated"`) webhooks to every active friend's hub so all friends transparently switch delivery to User B's new hub with zero broken friendships.
3. **Host-to-Host Peer-to-Peer Federation (User A ↔ User B, Both on Cloudflare):**
   - Direct peer-to-peer signed HTTPS webhooks: `POST https://taskaty-hub.<subB>.workers.dev/inbox`.
   - Receiving Worker verifies the sender's Ed25519 signature against its local D1 `friendships` table via Web Crypto `crypto.subtle.verify` (`< 0.5 ms` CPU) and stores the E2EE envelope. Zero central relay ever touches traffic.

### 3.2 Hybrid `uCode` (`TSK-XXXX-XX`) Discovery
Pure short codes require a resolver; pure invite links require zero central infrastructure. Taskaty uses a **Hybrid** design that delivers both:

| Mechanism | How It Works | Role in Taskaty |
| :--- | :--- | :--- |
| **A. Ultra-Thin `$0` Global `uCode` Directory** *(Primary UX)* | Single Taskaty-run Cloudflare Worker + **D1** (never KV, due to KV's 1,000 writes/day limit) mapping `uCode → { user_id, hub_url, ed25519_pubkey, x25519_pubkey, sig, updated_at }`. Records are **self-signed** by the user's Ed25519 key (clients verify signature + TOFU-pin pubkey on first add). Queried **once** on "Add Friend" or hub migration — never during daily sync. | Enables effortless verbal/typed `TSK-XXXX-XX` lookup. A single `$0` Free Cloudflare account handles **100,000 lookups/day** (tens of thousands of users), scaling to 10M req/mo for `$5/mo` only if adoption explodes. |
| **B. Self-Contained Invite Link & QR** *(Serverless Fallback)* | Deep link `taskaty://add?d=<base64url>` (~150 chars) encoding `{ hub_url, ed25519_pubkey, x25519_pubkey, uCode, invite_nonce }`. Scannable via QR or pasted in Messages/WhatsApp. | **100% zero central server dependency** — immune to directory outages or MITM, ensuring Taskaty stays functional permanently even if the directory is offline. |

---

## 4. Core Product Features Specification (EN + AR Localized)

### 4.1 Rotatable Unique `uCode` (`TSK-XXXX-XX`) & Codebase Unification
- **Decouple Identity from Invite Code:**
  - Immutable primary key: `user_id = base32(SHA256(ed25519_pubkey))[0..16]`.
  - Mutable unique column: `u_code` (format `TSK-XXXX-XX`, 6 characters from unambiguous 32-char alphabet `ABCDEFGHJKLMNPQRSTUVWXYZ23456789`).
  - All `friendships`, `envelopes`, and `reactions` reference `user_id`, **never** `u_code`.
- **Safe Instant Rotation:** Calling `POST /me/rotate-ucode` replaces `u_code` on the user's hub and directory record immediately — killing leaked or scraped invite codes **without breaking any existing friendship**.
- **Entropy & Scaling Rule:** `32^6 ≈ 1.07 billion` combinations is safe against enumeration **only when paired with server-side rate limiting** (Section 5.4). If public directory size ever exceeds `100,000` users, bump newly generated codes to 8 characters (`TSK-XXXX-XXXX`, `32^8 ≈ 1.1 trillion` combinations).
- **Existing Codebase Unification:** Taskaty already persists `AppSettings.userICode` in `Sources/TaskatyCore/Models/AppSettings.swift` (using the exact `TSK-XXXX-XX` format and 32-char alphabet) and renders/copies it in `AvatarOrbitHeaderView.swift` and `ProfileDetailsView.swift`. Implementation will unify `userICode` → canonical `uCode` in UI and social protocol while preserving backward-compatible `CodingKeys` decoding for existing user settings files.

### 4.2 Consent-Based Friendships & Cadence Switching
Carried forward from `friends-and-performance-sharing.md`, every relationship change uses an explicit, atomic request state machine (`pending → accepted | declined | cancelled`):
- `friend_only` (`proposed_cadence = 'none'`): Connect as friends without automatic performance reports.
- `friend_and_share` (`proposed_cadence = 'daily' | 'weekly' | 'monthly' | 'yearly'`): Connect and agree on an automated report cadence.
- `cadence_change` (`proposed_cadence = 'none' | 'daily' | 'weekly' | 'monthly' | 'yearly'`): Request to change cadence or pause auto-sharing; applied atomically in one SQL transaction upon acceptance.
- `guest_host_request`: Request a Cloudflare-connected friend to allocate a sponsored guest slot.

### 4.3 "Share Report" — All 3 Modes (Unified Privacy-First E2EE Envelope)

All three modes travel through the same encrypted `envelopes` table using unencrypted routing metadata (`id, sender_id, recipient_id, kind, dedup_key, created_at, expires_at`) and an **AES-256-GCM ciphertext payload**:

| Mode | Trigger | `dedup_key` (Idempotency) | Decrypted JSON Payload (Inside E2EE) | Privacy Default |
| :--- | :--- | :--- | :--- | :--- |
| **1. One-Time Snapshot** | Manual click: *"Send Today's Snapshot"* / *"إرسال لقطة اليوم"* | `snap:<uuid>` | `{ "date": "2026-12-25", "tz": "Asia/Dubai", "completedCount": 6, "totalCount": 8, "tasks": [{"title": "...", "done": true, "priority": "high"}] }` | Explicit per-send user action (sender previews included tasks before sending). |
| **2. Automated Daily End-of-Day Report** | Local midnight rollover / end-of-day scheduler *(wake-safe: fires once on next Mac wake if asleep at midnight)* | `daily:<sender_local_YYYY-MM-DD>` | `{ "date": "2026-12-25", "tz": "America/New_York", "completedCount": 6, "totalCount": 8, "streak": 12, "tasks"?: [...] }` | **`tasks` omitted by default**; only included if sender explicitly enabled per-friend `include_task_titles = true`. |
| **3. Weekly & Monthly Performance Reports** *(+ optional Yearly)* | End of ISO week / calendar month (or on-demand refresh) | `weekly:<YYYY-Www>` / `monthly:<YYYY-MM>` | `{ "period": "2026-W52", "completedCount": 34, "totalCount": 40, "completionRate": 0.85, "streak": 12, "activeDays": 6, "highlights"?: [...] }` | **Honest aggregates only by default** (`share_detail_level: 'counts_only'`); optional per-friend `'titles_opt_in'` unlocks `highlights`. |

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

**Allowlisted Nudge Codes** (sent as tiny E2EE payload `{"nudgeCode": "...", "refDate"?: "YYYY-MM-DD"}`, rendered locally in the recipient's chosen language):

| `nudgeCode` | English (EN) | Arabic (AR) |
| :--- | :--- | :--- |
| `whats_on_schedule` | *What have you got on your schedule today?* | *ما الذي على جدولك اليوم؟* |
| `checking_in` | *Checking in — how's today going?* | *أطمئن عليك — كيف يسير يومك؟* |
| `crushed_today` | *Crushed today's list!* | *أنجزت قائمة اليوم بالكامل!* |
| `take_breather` | *Take a quick breather* | *خذ استراحة قصيرة* |
| `cheer_on` | *You've got this!* | *أنت قدّها!* |

**Curated Emoji Reactions:**
- Payload: `{"targetEnvelopeId": "<env_id>", "emojiCode": "fire"}`
- Strict enum allowlist: `fire` (🔥), `clap` (👏), `muscle` (💪), `heart` (❤️), `party` (🎉), `coffee` (☕).
- Stored via `INSERT ... ON CONFLICT(target_envelope_id, sender_id) DO UPDATE` so toggling/changing a reaction overwrites a single row instead of appending spam rows.

---

## 5. Zero-Trust Security & E2EE (Native macOS 14+ `CryptoKit`)

### 5.1 Key Architecture & macOS Keychain Storage
Every Taskaty installation generates **two separate Curve25519 keypairs** (never reusing signing keys for ECDH key agreement):
1. **Identity / Auth Key:** `Curve25519.Signing.PrivateKey` (Ed25519) — signs HTTP requests, directory records, and E2EE outer envelopes.
2. **E2EE Encryption Key:** `Curve25519.KeyAgreement.PrivateKey` (X25519) — performs per-message ephemeral ECDH with friends.
3. **macOS Keychain Persistence:** Apple's Keychain has **no native `SecKey` representation for Curve25519**. Following Apple's official `CryptoKit` Keychain pattern, Taskaty serializes `privateKey.rawRepresentation` (32 bytes) into **`kSecClassGenericPassword`** with **`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`**. An optional password-encrypted recovery QR/backup string lets users migrate their identity to a new Mac.

### 5.2 Passwordless Request Authentication (Zero Auth0/Clerk Cost)
Every authenticated API call (client → hub and hub → hub federation) carries 4 headers:
- `X-Taskaty-UID: <user_id>`
- `X-Taskaty-TS: <unix_seconds>` — Worker rejects if `|now - ts| > 300s`
- `X-Taskaty-Nonce: <16-byte-random-hex>` — short-TTL replay protection stored in `auth_nonces`
- `X-Taskaty-Sig: base64(Ed25519.sign(METHOD + "\n" + PATH + "\n" + TS + "\n" + NONCE + "\n" + SHA256_HEX(body)))`

Cloudflare Workers natively supports `crypto.subtle.verify("Ed25519", ...)` in **`< 0.3 ms` active CPU time** — comfortably inside the 10 ms Free CPU budget.

### 5.3 Per-Message E2EE Envelope (Hub-Blind & Friend-Hosted Safe)
1. **Key Exchange & Pinning:** During friend acceptance, peers exchange `(ed25519_pub, x25519_pub)` signed by `ed25519_priv` (defeating hub-level key substitution MITM) and expose an optional **6-digit safety fingerprint** derived from `SHA256(sorted(pubA, pubB))`.
2. **Encryption (Sender Mac → Recipient Mac):**
   - Generate a fresh ephemeral X25519 keypair `(ephPriv, ephPub)` for every envelope (per-message key isolation).
   - Compute `sharedSecret = try ephPriv.sharedSecretFromKeyAgreement(with: recipientX25519Pub)`.
   - Derive a 256-bit symmetric key via **HKDF-SHA256**:
     ```swift
     let key = sharedSecret.hkdfDerivedSymmetricKey(
         using: SHA256.self,
         salt: ephPub.rawRepresentation + recipientX25519Pub.rawRepresentation,
         sharedInfo: Data("taskaty-e2ee-v1".utf8),
         outputByteCount: 32
     )
     ```
   - Construct Additional Authenticated Data: `aad = "\(senderId)|\(recipientId)|\(kind)|\(envelopeId)"` (cryptographically binds ciphertext to sender, recipient, envelope kind, and envelope ID so a compromised hub cannot replay or re-route ciphertext).
   - Seal with **`AES.GCM.seal(plaintext, using: key, authenticating: aad)`**.
   - Sign `(ephPub.rawRepresentation || sealedBox.combined || aad)` with Sender's `ed25519_priv` to guarantee inner sender authenticity even across untrusted relays.

### 5.4 Rate Limiting, Blocking, `uCode` Rotation & Auto-TTL Pruning
- **Server-Side Rate Limits (Enforced in Worker + D1):**
  - `uCode` lookup: max **5 lookups / 15 min** per `user_id` + IP, with exponential lockout on `404` misses (defeats `TSK-XXXX-XX` brute-forcing).
  - Outgoing friend requests: max **10/day**, max **20 pending** total.
  - Nudges: max **1 nudge per friend per 30 min** (anti-harassment).
- **Atomic Block & Revoke:** `blocked_users (blocker_id, blocked_id)` is checked atomically on `/requests` and `/inbox`; blocking immediately deletes the friendship row and drops/returns `403` on future contact.
- **One-Click `uCode` Rotation:** `POST /me/rotate-ucode` replaces `users.u_code` immediately without touching `friendships`.
- **Auto-TTL Storage Hygiene:** Daily Cron (`0 4 * * *`) + lazy cleanup deletes snapshots/nudges older than **30 days**, monthly performance envelopes older than **13 months**, and `auth_nonces` older than **10 minutes** — keeping personal hubs permanently tiny (`< 10 MB`).

---

## 6. D1 SQL Schema, Worker API, Capacity Math & Implementation Blueprint

### 6.1 Personal Hub D1 Schema (Indexed for Minimal Rows Scanned)

> **D1 Indexing Rule:** Cloudflare D1 counts every **row scanned** toward the 5M rows read/day free limit. Every lookup, foreign key, and `created_at` sync query below is backed by an explicit index.

```sql
-- 1. Local Hub Users (Owner + Approved Sponsored Guests)
CREATE TABLE IF NOT EXISTS users (
  user_id       TEXT PRIMARY KEY,          -- base32(SHA256(ed25519_pub))[0..16]
  u_code        TEXT UNIQUE NOT NULL,      -- Rotatable TSK-XXXX-XX
  role          TEXT NOT NULL CHECK (role IN ('owner', 'guest')),
  display_name  TEXT NOT NULL,
  ed25519_pub   TEXT NOT NULL,             -- Base64 32-byte pubkey
  x25519_pub    TEXT NOT NULL,             -- Base64 32-byte pubkey
  max_friends   INTEGER NOT NULL DEFAULT 25,
  created_at    INTEGER NOT NULL,
  updated_at    INTEGER NOT NULL
);

-- 2. Sponsored Guest Slots & Quota Accounting
CREATE TABLE IF NOT EXISTS guest_slots (
  guest_user_id TEXT PRIMARY KEY REFERENCES users(user_id) ON DELETE CASCADE,
  approved_by   TEXT NOT NULL REFERENCES users(user_id),
  status        TEXT NOT NULL CHECK (status IN ('pending', 'active', 'migrated', 'revoked')),
  quota_bytes   INTEGER NOT NULL DEFAULT 5242880, -- 5 MB default
  created_at    INTEGER NOT NULL,
  updated_at    INTEGER NOT NULL
);

-- 3. Friend, Cadence-Switch & Guest-Hosting Requests
CREATE TABLE IF NOT EXISTS friend_requests (
  id               TEXT PRIMARY KEY,
  from_user_id     TEXT NOT NULL,
  to_user_id       TEXT NOT NULL,
  from_hub_url     TEXT NOT NULL,
  from_ed25519_pub TEXT NOT NULL,
  from_x25519_pub  TEXT NOT NULL,
  req_type         TEXT NOT NULL CHECK (req_type IN ('friend_only', 'friend_and_share', 'cadence_change', 'guest_host_request')),
  proposed_cadence TEXT NOT NULL CHECK (proposed_cadence IN ('none', 'daily', 'weekly', 'monthly', 'yearly')),
  status           TEXT NOT NULL CHECK (status IN ('pending', 'accepted', 'declined', 'cancelled')),
  created_at       INTEGER NOT NULL,
  updated_at       INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_fr_to_status ON friend_requests(to_user_id, status, updated_at);
CREATE INDEX IF NOT EXISTS idx_fr_from_created ON friend_requests(from_user_id, created_at);

-- 4. Active Friendships (Scoped per local user; supports both local & federated peers)
CREATE TABLE IF NOT EXISTS friendships (
  local_user_id       TEXT NOT NULL REFERENCES users(user_id) ON DELETE CASCADE,
  peer_user_id        TEXT NOT NULL,
  peer_hub_url        TEXT NOT NULL,       -- Same hub URL for local guests, remote URL for federated hosts
  peer_ed25519_pub    TEXT NOT NULL,
  peer_x25519_pub     TEXT NOT NULL,
  share_cadence       TEXT NOT NULL CHECK (share_cadence IN ('none', 'daily', 'weekly', 'monthly', 'yearly')),
  share_detail_level  TEXT NOT NULL DEFAULT 'counts_only' CHECK (share_detail_level IN ('counts_only', 'titles_opt_in')),
  include_task_titles INTEGER NOT NULL DEFAULT 0, -- 0 = false, 1 = true (for daily auto reports)
  updated_at          INTEGER NOT NULL,
  PRIMARY KEY (local_user_id, peer_user_id)
);
CREATE INDEX IF NOT EXISTS idx_friendships_peer ON friendships(peer_user_id);

-- 5. Unified E2EE Envelopes (Snapshots, Daily/Weekly/Monthly Reports, Nudges, Migrations)
CREATE TABLE IF NOT EXISTS envelopes (
  id           TEXT PRIMARY KEY,
  sender_id    TEXT NOT NULL,
  recipient_id TEXT NOT NULL,
  kind         TEXT NOT NULL CHECK (kind IN ('snapshot', 'daily_report', 'weekly_report', 'monthly_report', 'yearly_report', 'nudge', 'endpoint_migrated')),
  dedup_key    TEXT NOT NULL,              -- e.g. snap:<uuid>, daily:2026-12-25, weekly:2026-W52
  eph_x25519   TEXT NOT NULL,              -- Base64 ephemeral X25519 pubkey
  ciphertext   TEXT NOT NULL,              -- Base64 AES-256-GCM combined box
  inner_sig    TEXT NOT NULL,              -- Base64 Ed25519(eph_x25519 || ciphertext || aad)
  created_at   INTEGER NOT NULL,
  expires_at   INTEGER NOT NULL,
  UNIQUE (sender_id, recipient_id, dedup_key)
);
CREATE INDEX IF NOT EXISTS idx_env_recipient_created ON envelopes(recipient_id, created_at);
CREATE INDEX IF NOT EXISTS idx_env_expires ON envelopes(expires_at);

-- 6. Curated Emoji Reactions (1 Upserted Row per Envelope + Sender)
CREATE TABLE IF NOT EXISTS reactions (
  target_envelope_id TEXT NOT NULL REFERENCES envelopes(id) ON DELETE CASCADE,
  sender_id          TEXT NOT NULL,
  emoji_code         TEXT NOT NULL CHECK (emoji_code IN ('fire', 'clap', 'muscle', 'heart', 'party', 'coffee')),
  updated_at         INTEGER NOT NULL,
  PRIMARY KEY (target_envelope_id, sender_id)
);
CREATE INDEX IF NOT EXISTS idx_reactions_updated ON reactions(updated_at);

-- 7. Blocking, Replay Nonces & Rate Limits
CREATE TABLE IF NOT EXISTS blocked_users (
  blocker_id TEXT NOT NULL REFERENCES users(user_id) ON DELETE CASCADE,
  blocked_id TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (blocker_id, blocked_id)
);

CREATE TABLE IF NOT EXISTS auth_nonces (
  nonce      TEXT PRIMARY KEY,
  expires_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_nonces_expires ON auth_nonces(expires_at);

CREATE TABLE IF NOT EXISTS rate_limits (
  bucket_key   TEXT PRIMARY KEY,           -- e.g. ucode:<uid>:<ip>, nudge:<sender>:<recipient>
  hit_count    INTEGER NOT NULL,
  window_start INTEGER NOT NULL,
  locked_until INTEGER NOT NULL DEFAULT 0
);
```

### 6.2 Optional Ultra-Thin Global `uCode` Directory D1 Schema
```sql
CREATE TABLE IF NOT EXISTS directory_entries (
  u_code      TEXT PRIMARY KEY,            -- Rotatable TSK-XXXX-XX
  user_id     TEXT UNIQUE NOT NULL,        -- Immutable user_id
  hub_url     TEXT NOT NULL,               -- https://taskaty-hub.<sub>.workers.dev
  ed25519_pub TEXT NOT NULL,
  x25519_pub  TEXT NOT NULL,
  record_sig  TEXT NOT NULL,               -- Self-signed by user's Ed25519 key
  updated_at  INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_dir_updated ON directory_entries(updated_at);
```

### 6.3 Worker HTTP API Endpoints

| Surface | Method & Path | Auth | Behavior / Constraints |
| :--- | :--- | :--- | :--- |
| **Hub Health** | `GET /health` | None | Returns `{status: "ok", schemaVersion, workerVersion}` for post-provisioning verification. |
| **Profile & Rotation** | `POST /me/rotate-ucode` | Ed25519 (Owner/Guest) | Atomically updates `users.u_code`; leaves `friendships` untouched. |
| **Sync Delta** | `GET /sync?since=<ts>` | Ed25519 (Owner/Guest) | Returns new `friend_requests`, `friendships`, E2EE `envelopes`, and `reactions` since `<ts>` in 1 round-trip. |
| **Send Envelope** | `POST /envelopes` | Ed25519 (Owner/Guest) | Stores locally if recipient is on same hub, or forwards signed webhook to `peer_hub_url/inbox`. Enforces `dedup_key` idempotency and nudge cooldown (`1 / 30 min / friend`). |
| **Federation Inbox** | `POST /inbox` | Ed25519 (Peer or Pending Requester) | Receives signed federated `friend_requests`, `envelopes`, `reactions`, and `endpoint_migrated` updates; checks `blocked_users` atomically. |
| **Friend Requests** | `POST /requests`, `POST /requests/:id/respond` | Ed25519 | Creates (`max 10/day`, `max 20 pending`) or atomically accepts/declines/cancels `friend_only`, `friend_and_share`, `cadence_change`. |
| **Curated Reaction** | `PUT /envelopes/:id/reaction` | Ed25519 | Upserts allowlisted `emoji_code` (`fire\|clap\|muscle\|heart\|party\|coffee`); federates to peer hub if remote. |
| **Guest Hosting** | `POST /guests/request`, `POST /guests/:uid/approve`, `DELETE /guests/:uid` | Ed25519 (Owner for approve/revoke) | Manages sponsored friend slots (no Cloudflare account required for guest). |
| **Block User** | `POST /block/:peer_uid` | Ed25519 | Inserts into `blocked_users`, deletes active `friendships` row, rejects future traffic with `403`. |
| **Directory Lookup** | `GET /v1/lookup/:uCode` | Signed or IP-limited | Max **5 lookups / 15 min** per `user_id` + IP with exponential 404 lockout. Returns self-signed record. |
| **Directory Register** | `PUT /v1/register` | Self-signed Ed25519 | Upserts/rotates `u_code` and `hub_url` after verifying `record_sig` against `ed25519_pub` and `user_id`. |

### 6.4 2025/2026 Cloudflare Free-Tier Quotas & Capacity Math

**Verified 2025/2026 Cloudflare Free Plan Limits (No Credit Card Required, Resets `00:00 UTC`):**

| Product | Verified Free Quota | Taskaty Engineering Notes |
| :--- | :--- | :--- |
| **Workers Free** | **100,000 req/day** (account-wide); **10 ms CPU/req**; **100 scripts**; 50 subrequests/req; 128 MB RAM; 64 env vars (5 KB ea); unmetered static assets (25 MiB/file, 20K files) | 10 ms counts *active CPU only* (network & D1 I/O excluded). Native Web Crypto Ed25519 takes `< 0.3–0.5 ms`. Over-quota returns Error `1027` / `429` / `1102` (`$0` charged). |
| **D1 Free** | **5,000,000 rows read/day**; **100,000 rows written/day**; **5 GB storage/account** (500 MB/DB); **10 DBs/account**; 7-day Time Travel; 1,000 queries/invocation | Index all lookup & timestamp columns so every query scans `< 50` rows. |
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
  - Queried only on Add Friend / hub migration (~1–2 lookups per new friendship). **100,000 lookups/day** supports **tens of thousands of active users at `$0/mo`**. If ever exceeded, upgrading only the directory Worker to **$5/mo Workers Paid** raises capacity to **10M req/mo + 25B D1 reads + 50M D1 writes**.
- **Reference Centralized Baseline** *(from `friends-and-performance-sharing.md`)*: Even if run centrally without BYO-Cloudflare, a single free Workers + D1 account handles **6,666–20,000 DAU** (`5–15 req/day/DAU`) before hitting the 100K req/day ceiling. BYO-Cloudflare multiplies that horizontally across every Host's own free account.

### 6.5 Phased Implementation Blueprint (Ready for Approval)

#### Worker Packages (Bundled as Single-File ES Modules inside `Taskaty.app/Contents/Resources/`)
- `worker/hub/worker.js` — Personal Hub Worker (Ed25519 request verification, D1 schema router, `/inbox` federation, guest-slot scoping, rate limits, daily Cron pruning).
- `worker/directory/worker.js` — Optional thin `uCode` directory Worker deployed once by Eso on `esodevelops.com` (or `workers.dev`).

#### macOS Swift Modules (Aligning with Existing `TaskatyCore` + `Taskaty` Layout)
- **`Sources/TaskatyCore/Social/Crypto/`**
  - `SocialKeychainStore.swift` — Generates & stores Ed25519 + X25519 `rawRepresentation` in `kSecClassGenericPassword` (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`) + recovery export/import.
  - `SocialCryptoEngine.swift` — Ed25519 request signer + X25519/HKDF-SHA256/AES-256-GCM envelope sealer & verifier + 6-digit safety fingerprint.
- **`Sources/TaskatyCore/Social/Onboarding/`**
  - `CloudflareOAuthClient.swift` — PKCE (`S256`) flow via `ASWebAuthenticationSession` / loopback callback (`esodevelops.com` public client) + API Token Template URL builder fallback.
  - `CloudflareProvisioner.swift` — Pure `URLSession` 6-step provisioning pipeline (accounts → `PUT` subdomain → D1 create & DDL → multipart ES Module upload → `POST` enable script subdomain → Cron) + immediate token purge.
- **`Sources/TaskatyCore/Social/Sync/`**
  - `SocialModels.swift` — Codable DTOs for `uCode`, friendships, report payloads, nudges, reactions, guest slots, and `endpoint_migrated`.
  - `SocialHubClient.swift` — Signed HTTP client with explicit `User-Agent` (BIC-safe), `/sync` delta polling, `/envelopes` posting, and `uCode` directory + `taskaty://add` URI parser.
  - `ReportScheduler.swift` — Local midnight / wake-safe daily EOD generator + weekly/monthly aggregate compiler with `dedup_key` idempotency.
- **`Sources/Taskaty/Views/Social/`**
  - `SocialOnboardingSheet.swift` — 1-click "Connect Free Cloudflare" / "Ask a Friend to Host Me" / "Paste API Token" flows (EN + AR).
  - `FriendsDrawerView.swift` & `FriendDetailView.swift` — `uCode` display/copy/rotate (unified with `AvatarOrbitHeaderView` & `ProfileDetailsView`), QR invite sheet, Share Report actions, Nudge picker, Curated Reactions bar, and per-friend privacy toggles.

#### Execution Stages (Post-Approval)
1. **Stage 1A — Crypto, Keychain & Identity Unification:** `SocialKeychainStore`, `SocialCryptoEngine`, `userICode → uCode` unification + unit tests.
2. **Stage 1B — Hub Worker & Auto-Provisioner:** Bundle `worker/hub/worker.js`, implement `CloudflareOAuthClient` (PKCE + Token Template fallback) and `CloudflareProvisioner`, verify end-to-end against a free Cloudflare test account.
3. **Stage 1C — Federation, Guest Hosting & Directory:** Deploy thin `uCode` directory + implement `taskaty://add` fallback, friend requests, guest slots, and graduation webhooks.
4. **Stage 1D — Reports, Nudges, Reactions & Bilingual UI:** Build `ReportScheduler` (Snapshot / Daily Auto / Weekly & Monthly), EN + AR structured nudges, curated emoji reactions, and macOS SwiftUI views.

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
| **1. DIY P2P WebRTC on User's Cloudflare Worker** *(Recommended)* (`https://<hub>/meet/<room>#<key>`) | • **SQLite Durable Objects Free:** 100K req/day, 13,000 GB-s/day, 5 GB, **WebSocket Hibernation 20:1 msg ratio** (`$0` idle)<br>• **STUN (`stun.cloudflare.com:3478`):** Free & unlimited<br>• **Cloudflare Realtime TURN:** **1,000 GB/mo free** (pooled with SFU) | • **Workers + DO + STUN:** **NO card**<br>• **Cloudflare Realtime TURN (`rtc.live.cloudflare.com`):** **YES** — self-serve metered Realtime requires a verified payment method on file | Workers Paid **$5/mo**; Realtime TURN/SFU **$0.05/GB** past 1,000 GB | **True P2P DTLS-SRTP** (TURN relays only encrypted packets) + `#fragment` HMAC SDP auth + optional `RTCRtpScriptTransform` (SFrame) | **Best overall fit:** Direct P2P via free STUN works ~80–85% of calls with `$0` & no card. Adding optional Realtime TURN enables **TURN over TLS on TCP 443 (`turns:turn.cloudflare.com:443?transport=tcp`)**, critical for strict NATs & UAE networks. |
| **2. Cloudflare Realtime SFU & RealtimeKit** | • **SFU:** shares **1,000 GB/mo free** (TURN into SFU is free)<br>• **RealtimeKit:** **10,000 free A/V participant-mins/mo** (+10,000 audio-only) | **YES** (payment method required for metered Realtime products) | SFU **$0.05/GB**; RealtimeKit **$0.002/min** A/V (`$0.0005/min` audio) | DTLS-SRTP to SFU; requires client **SFrame / `RTCRtpScriptTransform`** for true E2EE | Overkill for 1-on-1 calls (P2P needs no SFU); good upgrade path only if Taskaty later adds 4+ person accountability rooms. |
| **3. LiveKit Cloud (Build Plan)** | **~5,000 WebRTC mins**, **50 GB** downstream, **5 concurrent sessions** (+1,000 AI agent mins) | **NO** (hard cap; pauses when exhausted, zero surprise bills) | **Ship: $50/mo** (steep cliff) | Native client SDK **E2EE** (`RTCRtpScriptTransform`) | Generous no-card sandbox, but **$50/mo** cliff once you pass 5 concurrent sessions or 50 GB/mo. |
| **4. Daily.co** | **10,000 free participant-mins/mo** (+`$15` credit if adding card) | **NO** to start/prototype | **$0.004 / participant-min** past 10K mins | DTLS-SRTP (SFU) + optional **true P2P E2EE** mode | Clean SDK and smooth pay-as-you-go ramp (`$0.004/min`) without a `$50` jump. |
| **5. Jitsi (`meet.jit.si`)** | Free ad-hoc browser calls, **95-minute cap** | **NO** (requires Google/GitHub/Facebook login for moderator) | Self-host VPS or **8x8 JaaS** | Optional E2EE toggle (SFrame) | **Poor UX:** Guests stall at *"Waiting for moderator"* until someone logs in with Google/GitHub/Facebook; **free iframe embedding is unsupported** and hits strict cutoffs (historically 5-min embed limit). |
| **6. VDO.Ninja** | **100% free** unlimited P2P + free geo-distributed public TURN (`&turn=...&relay`) | **NO** (no account) | Free / community-funded | P2P DTLS-SRTP + optional **`&e2ee&password=...`** | Zero infrastructure to operate, but relies on external `vdo.ninja` domain & community TURN uptime (reasonable optional fallback). |
| **7. Apple FaceTime Links** | **100% free**, unlimited; joinable via macOS native or Windows/Android Chrome/Edge (no Apple Account for guest) | **NO** (host needs Mac/iPhone/iPad) | `$0` forever | **Native Apple E2EE** | **⚠️ CRITICAL USA ↔ UAE BLOCKER:** Apple FaceTime is **blocked/restricted on UAE telecom networks (e& / Etisalat & du under TDRA VoIP regulations)** — fails for UAE users without a VPN. Never rely on FaceTime Links as the sole call option. |

---

## 2.3 Call Security & USA ↔ UAE Network Resilience

- **1-on-1 P2P DTLS-SRTP:** Media encryption keys are negotiated directly between Peer A and Peer B. Even when packets traverse a TURN relay, the relay only sees opaque encrypted SRTP frames.
- **`#fragment` Ephemeral Room Key Hygiene:** Meeting links use the format `https://<hub>/meet/<roomId>#<base64urlKey>`. Browsers strip the `#fragment` before making HTTP requests, so the 256-bit room secret **never appears in Worker logs, HTTP headers, or D1**. Both peers use the fragment key to:
  1. Authenticate SDP offers/answers via **HMAC**, preventing a signaling-hub MITM from substituting DTLS fingerprints.
  2. Optionally key **`RTCRtpScriptTransform` (SFrame)** if a future release upgrades to multi-party SFU rooms.
- **USA ↔ UAE DPI Resilience:** UAE ISPs (**e& / Etisalat** and **du**) block FaceTime and throttle raw UDP VoIP traffic via deep packet inspection. Running **TURN over TLS on TCP port 443 (`turns:turn.cloudflare.com:443?transport=tcp`)** encapsulates relayed media inside standard TLS/443 HTTPS-like traffic, making it dramatically more reliable than FaceTime Links or UDP-only STUN.

---

## 2.4 macOS Call UX — Default Browser (`NSWorkspace.shared.open`) vs. Embedded `WKWebView`

**Strong Recommendation: Launch calls in the user's default browser via `NSWorkspace.shared.open(url)`.**

| Dimension | Default Browser (`NSWorkspace.shared.open`) — **Recommended** | Embedded `WKWebView` (macOS 14/15) — *Not Recommended* |
| :--- | :--- | :--- |
| **Taskaty Permissions & Entitlements** | **Zero** camera/mic prompts or entitlements in Taskaty (`NSCameraUsageDescription`, `NSMicrophoneUsageDescription`, `com.apple.security.device.camera`, and `com.apple.security.device.audio-input` are **not needed**). | Requires both `Info.plist` usage descriptions **plus** App Sandbox camera & audio-input entitlements, plus implementing `WKUIDelegate.webView(_:requestMediaCapturePermissionFor:initiatedByFrame:type:decisionHandler:)`. |
| **WebRTC Quality & Features** | Full native Chrome/Safari/Arc camera pickers, hardware AEC, background blur, and screen sharing with zero WebView bugs. | Must serve strictly over `https://` (never `file://`) for Web Workers & `RTCRtpScriptTransform` (supported in macOS 14 Sonoma / 15 Sequoia WebKit); limited screen-sharing & device controls. |
| **Security Isolation** | Browser security updates ship independently of Taskaty; `#fragment` E2EE keys never enter the Taskaty process after launch. | Shares app sandbox surface with media codecs and WebRTC stack. |

---

# Part 3 — Verified 2025/2026 References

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
