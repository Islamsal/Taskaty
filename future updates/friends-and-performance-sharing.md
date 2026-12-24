# Friends & Performance Sharing — Architecture & Zero-Cost Feasibility Report

> **Status:** Planned future feature (research complete — **not** yet implemented in Taskaty).
> **Privacy principle:** Zero task titles, notes, or private workspace contents ever leave a user's Mac — only honest aggregate period counters (`completedCount`, `totalCount`, `streak`).

---

## 1. Product Specification

Users can connect with friends and optionally share honest productivity performance summaries on a mutually agreed cadence:

1. **Friend-only invite** (`req_type = 'friend_only'`, `proposed_cadence = 'none'`):
   - Example: *"eso invites you to be his friend"*
2. **Friend + performance-sharing invite** (`req_type = 'friend_and_share'`, `proposed_cadence = 'weekly' | 'monthly' | 'yearly'`):
   - Example: *"eso invites you to be his friend and share your performances weekly together"* (inviter chooses `weekly`, `monthly`, or `yearly`; receiver must explicitly accept).
3. **Switching cadence later via a new request** (`req_type = 'cadence_change'`, `proposed_cadence = 'weekly' | 'monthly' | 'yearly' | 'none'`):
   - Either friend can request to change the shared cadence (or pause sharing with `'none'`). The change only takes effect atomically when the receiver accepts.

---

## 2. Executive Answer — Can It Stay $0?

- **Can this run at `$0/month`?** **Yes — genuinely `$0/month` with no credit card required** for personal use, friends, betas, and even thousands of daily active users (**~6,600–20,000 DAU** on Cloudflare Workers + D1), because performance sharing only syncs tiny aggregate numbers (`< 300 bytes`).
- **Will it stay `$0` literally forever regardless of growth?** **No.** Every true-`$0` tier has a hard ceiling. Once crossed, free tiers **hard-stop (return errors, `$0` surprise bill)** until the quota resets (daily) or you choose to upgrade.
- **Only exception at high scale:** **Apple CloudKit** offers `$0/month` marginal server cost scaling with active users, **but** requires an existing **$99/year Apple Developer Program** membership (already needed anyway to notarize/distribute a macOS app outside the sandbox).

---

## 3. Verified Free-Tier Comparison Matrix

| Platform | True `$0` (No CC)? | Verified Free Quotas | Hard Ceiling & Overage Behavior | First Paid Step | Estimated Free Ceiling (5–15 req/day/DAU)* | Major Caveats |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Cloudflare Workers + D1 (SQLite)** | **Yes** (no card) | • **100K Workers req/day** (10 ms CPU/req)<br>• **D1:** 5M rows read/day, 100K rows written/day, 5 GB total (500 MB/DB, 10 DBs)<br>• **KV:** 100K reads/day, 1K writes/day, 1 GB<br>*(Resets 00:00 UTC)* | **Hard stop** (HTTP 429 / query errors until 00:00 UTC). **Zero surprise bills.** Data stays intact. | **$5/mo** Workers Paid (10M req/mo, 25B D1 reads, 50M D1 writes, 5 GB; `$0.30/M` extra req) | **6,600 – 20,000 DAU** (~13K–60K MAU) | Must implement lightweight auth (e.g., Ed25519 keypair or magic-link JWT in Worker). Do **not** use KV for user writes (1K/day cap); use **D1**. |
| **Apple CloudKit (Public + Shared DB)** | **No** (requires **$99/yr** Apple Dev Program) | • Up to **1 PB** free public storage (legacy baseline: 100 MB DB, 10 GB assets, 2 GB/mo transfer, **40 RPS** scaling dynamically with active users)<br>• Private/Shared DB uses each user's personal iCloud quota | **Automatic throttling** (`CKErrorShouldThrottleClient` / HTTP 503 + `retryAfter`); Apple retired legacy overage billing calculator | **$99/yr** Apple Dev Program (marginal CloudKit cost = `$0/mo`) | **Scales with active users** (tens of thousands+ DAU for tiny records) | **$99/yr upfront**, macOS/Apple-only (requires iCloud sign-in), no server-side business logic for atomic cadence transitions, awkward username search (requires custom Public DB `UserProfile` directory). |
| **Firebase Spark (Firestore + Auth)** | **Yes** (no card) | • **50K doc reads/day**, **20K doc writes/day**, **20K deletes/day**<br>• 1 GiB storage, 10 GiB/mo egress<br>• Auth: **50K MAU**, **3,000 DAU cap** on Spark<br>*(Resets 00:00 PT)* | **Spark = Hard stop** (`RESOURCE_EXHAUSTED`, `$0` bills).<br>**Blaze = Pay-as-you-go with NO automatic hard cutoff!** | **Blaze** (`$0.03–$0.06/100K` reads, `$0.09–$0.18/100K` writes, `$0.15–$0.18/GiB`) | **~380 – 2,000 DAU** (~750–4,000 MAU) *(Auth hard-capped at 3K DAU)* | **Per-document billing trap:** reading 10 friends' docs = 10 reads per poll. Blaze budget alerts do **not** stop runaway bills. No SMS auth on Spark. |
| **Supabase Free (Postgres + Auth + RLS)** | **Yes** (no card) | • **500 MB** Postgres DB (shared Nano CPU / ~500 MB RAM)<br>• **50K MAU**, **5 GB** egress (+5 GB cached), unlimited API req, 2 projects | **>500 MB DB → Read-Only Mode** (writes fail). Egress/MAU → Fair Use throttling. **Zero bills.** | **$25/mo** Pro (8 GB DB, 250 GB egress, 100K MAU, **Spend Cap ON by default**) | **~2,000 – 5,000 DAU** practical (Nano CPU); ~11K–33K DAU on 5 GB egress; ~15K–18K users on 500 MB DB | **7-day inactivity auto-pause:** if 0 API calls for 7 days, DB sleeps and breaks client calls until manually unpaused. Steep jump to **$25/mo**. |
| **Zero-Server / P2P** *(WebRTC, iCloud Files, Nostr, Gist)* | **Yes** | Free / community-hosted | Unreliable delivery, relay pruning, NAT failures, or ToS bans | N/A (requires paid relays/TURN eventually) | N/A | **Poor fit** for offline macOS friend invites & atomic cadence switching (see Section 6). |

*\*Assuming a typical desktop productivity app ratio of `MAU ≈ 2× to 3× DAU`.*

---

## 4. Ultra-Lightweight Data Protocol (4 Tables, `< 300 bytes` / sync)

Zero task titles, notes, or private data leave the user's Mac — only honest aggregate period counters.

```sql
-- 1. Users (~120 B/row)
CREATE TABLE users (
  id           TEXT PRIMARY KEY,        -- ULID / UUID
  handle       TEXT UNIQUE NOT NULL,    -- e.g. "eso"
  display_name TEXT NOT NULL,
  auth_hash    TEXT NOT NULL,           -- Ed25519 pubkey or hashed token
  created_at   INTEGER NOT NULL
);

-- 2. Friend & Cadence-Switch Requests (~160 B/row)
-- Covers:
--   a) "eso invites you to be his friend"                  -> req_type='friend_only',      proposed_cadence='none'
--   b) "eso invites you to be his friend & share weekly"   -> req_type='friend_and_share', proposed_cadence='weekly'
--   c) Switch sharing cadence later via new request        -> req_type='cadence_change',   proposed_cadence='monthly'|'yearly'|'none'
CREATE TABLE friend_requests (
  id               TEXT PRIMARY KEY,
  from_user_id     TEXT NOT NULL REFERENCES users(id),
  to_user_id       TEXT NOT NULL REFERENCES users(id),
  req_type         TEXT NOT NULL CHECK (req_type IN ('friend_only', 'friend_and_share', 'cadence_change')),
  proposed_cadence TEXT NOT NULL CHECK (proposed_cadence IN ('none', 'weekly', 'monthly', 'yearly')),
  status           TEXT NOT NULL CHECK (status IN ('pending', 'accepted', 'declined', 'cancelled')),
  created_at       INTEGER NOT NULL,
  updated_at       INTEGER NOT NULL
);

-- 3. Active Friendships (~100 B/row; canonical user_a < user_b = 1 row per pair)
CREATE TABLE friendships (
  user_a        TEXT NOT NULL REFERENCES users(id),
  user_b        TEXT NOT NULL REFERENCES users(id),
  share_cadence TEXT NOT NULL CHECK (share_cadence IN ('none', 'weekly', 'monthly', 'yearly')),
  updated_at    INTEGER NOT NULL,
  PRIMARY KEY (user_a, user_b)
);

-- 4. Honest Aggregate Summaries ONLY (~90 B/row)
CREATE TABLE period_summaries (
  user_id         TEXT NOT NULL REFERENCES users(id),
  period_type     TEXT NOT NULL CHECK (period_type IN ('weekly', 'monthly', 'yearly')),
  period_key      TEXT NOT NULL,        -- e.g. '2026-W52', '2026-12', '2026'
  completed_count INTEGER NOT NULL,
  total_count     INTEGER NOT NULL,
  streak          INTEGER NOT NULL,
  updated_at      INTEGER NOT NULL,
  PRIMARY KEY (user_id, period_type, period_key)
);
```

### Wire Payload & Atomic Cadence Switching
- **Sync payload:** `{"p":"2026-W52","c":18,"t":22,"s":6}` ≈ **38 bytes per period** (`< 300 bytes` total for weekly + monthly + yearly JSON + metadata).
- **Atomic cadence transition:** When the receiver accepts a `cadence_change` request, the Worker runs a single SQL transaction:
  1. Verifies `status = 'pending'` and `to_user_id = current_user`.
  2. Updates `friend_requests.status = 'accepted'`.
  3. Updates `friendships.share_cadence = proposed_cadence` and `updated_at`.
- **Storage footprint per user/year:** `1 user + ~10 friendships (shared) + ~10 requests + 65 period rows (52W + 12M + 1Y)` ≈ **~8–10 KB raw** (**~25 KB/user/year** including B-tree indexes). 10,000 users = **~250 MB**.

---

## 5. Exact Scaling Ceiling Calculations (5–15 req/day/DAU)

Assuming debounced syncs (`GET /sync?since=<ts>` on app launch / every 2–3 hrs + `POST /summary` when tasks complete, debounced):
- **Lean profile (`5 req/day/DAU`):** 4 reads + 1 write (upserting 3 rows: W/M/Y)
- **Active profile (`15 req/day/DAU`):** 11 reads + 4 writes
- Assume avg **10 friends/user** (~50 indexed SQL rows read per `GET /sync`; ~12 Firestore docs read per sync).

### Cloudflare Workers + D1 (Hits 100,000 req/day cap FIRST)
- **Lean (`5 req/day`):** `100,000 / 5` = **20,000 DAU** (~40K–60K MAU)
  - D1 reads: `20,000 × 4 × 50` = **4.0M / day** (under 5M cap)
  - D1 writes: `20,000 × 1 × 3` = **60K / day** (under 100K cap)
- **Active (`15 req/day`):** `100,000 / 15` = **6,666 DAU** (~13K–20K MAU)
  - D1 reads: `6,666 × 11 × 50` = **3.67M / day** (under 5M cap)
  - D1 writes: `6,666 × 4 × 3` = **80K / day** (under 100K cap)
- **Storage (500 MB/DB):** **~20,000 users/year** per DB (up to 10 DBs = 5 GB free, or prune weekly rows > 1 yr).
- **When exceeded:** Requests return **HTTP 429** until 00:00 UTC (**`$0` charged**). Upgrading to **$5/mo Workers Paid** raises capacity to **10M req/mo (~33,000 DAU at 10 req/day)** + 25B D1 reads + 50M D1 writes.

### Firebase Spark (Hits 50,000 doc reads/day cap FIRST)
- **Lean (`5 req/day`, 4 reads × 12 docs = 48 reads/DAU):** `50,000 / 48` = **~1,040 DAU** (~2K–3K MAU)
- **Active (`15 req/day`, 11 reads × 12 docs = 132 reads/DAU):** `50,000 / 132` = **~378 DAU** (~750–1.1K MAU)
- Even with aggressive client caching + delta listeners (~15–25 doc reads/DAU/day): **~2,000–3,000 DAU**, where Spark Auth hard-caps at **3,000 DAU** anyway.

### Supabase Free
- **Unlimited API requests**, so real bottlenecks are:
  - **5 GB/mo egress** (~1 KB/sync incl. overhead): **~11,000–33,000 DAU**
  - **500 MB DB** (~25–30 KB/user/yr): **~15,000–18,000 total users**
  - **Shared Nano CPU/RAM (~500 MB RAM):** practical concurrency **~2,000–5,000 DAU**
  - **Auto-pause catch:** 0 traffic for 7 days puts the database to sleep.

---

## 6. Why Truly Zero-Server / P2P Struggles for Offline MacBooks

1. **Pure WebRTC / Direct P2P:** Requires **both Macs online simultaneously** to deliver an invite or accept a cadence switch. Fails whenever a friend's MacBook lid is closed, and still requires signaling + TURN relay servers behind symmetric NATs.
2. **iCloud Drive Shared Folders:** Forces manual Finder/iMessage link sharing, suffers `NSFileCoordinator` sync races and conflict files, and cannot support clean in-app username invites or atomic cadence switching.
3. **Nostr Public Relays:** Closest to zero-server-owned store-and-forward (encrypted NIP-17 DMs), **but** free community relays enforce arbitrary rate limits, carry no uptime SLA, and **prune older events** (a user offline for 30–90 days can silently lose invites/summaries). Users also must manage raw private keys (`nsec`) or lose their friend graph on a new Mac.
4. **GitHub Gists:** Violates GitHub ToS as an app backend, requires every end-user to have a GitHub account/OAuth token, and hits strict per-token rate limits.

---

## 7. Recommended Architecture

1. **Best True-`$0` Default — Cloudflare Workers + D1 (SQLite):**
   - Truly `$0/mo`, no credit card required, never auto-pauses, hard-stop billing safety, clean SQL transactions for `friend_only` / `friend_and_share` / `cadence_change`, comfortably handles **6,600–20,000 DAU** free, and scales smoothly to **$5/mo** only if Taskaty grows huge.
2. **Best Native macOS Alternative *(only if already paying $99/yr Apple Developer Program)* — Apple CloudKit:**
   - `$0/mo` marginal server cost, zero custom auth, scales cleanly with active users; trade-off is Apple/iCloud lock-in and weaker server-side validation for atomic cadence transitions.
3. **Avoid Supabase Free** (7-day inactivity auto-pause + steep `$25/mo` jump) and **Avoid Firebase Spark** (tight 50K doc-read cap + no hard spend kill-switch on Blaze) unless turnkey managed OAuth UI is explicitly prioritized.
