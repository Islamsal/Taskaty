# Taskaty Personal Cloudflare Hub (Workers + D1)

Zero-cost, zero-credit-card personal social hub for **Taskaty**, built strictly on the **Cloudflare Workers + D1 Free Tier** (zero R2, zero KV, zero paid add-ons, zero npm dependencies).

## 3-Step Zero-Card Deployment Guide

> Prerequisites: a free Cloudflare account (no credit card required) and `npx wrangler`.

### Step 1 — Sign in to Cloudflare
```bash
cd CloudflareHub
npx wrangler login
```

### Step 2 — Create your free D1 database & apply the schema
```bash
npx wrangler d1 create taskaty-hub
```
Copy the printed `database_id` into `wrangler.toml` (replacing `REPLACE_WITH_YOUR_D1_DATABASE_ID`), then run the initial migration:
```bash
npx wrangler d1 migrations apply taskaty-hub --remote
```

### Step 3 — Deploy your personal hub
```bash
npx wrangler deploy
```
Verify it is live (0 D1 reads):
```bash
curl https://taskaty-hub.<your-subdomain>.workers.dev/health
```

---

## Architecture & Security Summary

- **100% Free Tier (`$0` Hard Cap):** Uses a single D1 database (`500 MB` max DB, `5M` rows read/day, `100K` writes/day) and a single pure Web Standards ES Module Worker (`100K` req/day, `10 ms` CPU).
- **Passwordless Ed25519 Request Auth:** Every authenticated endpoint requires `X-Taskaty-User`, `X-Taskaty-Timestamp`, `X-Taskaty-Nonce`, and `X-Taskaty-Signature` over `METHOD\nPATH\nTIMESTAMP\nNONCE\nBODY_SHA256`. Clock skew `> 300s` and oversized payloads are rejected in memory with **0 D1 reads/writes**.
- **Encrypted Peer Avatars (`profile_avatars` BLOB):**
  - `PUT /profile/avatar` stores a `<= 65,568 B` AES-256-GCM ciphertext BLOB (`256x256` metadata-stripped JPEG) after verifying Ed25519 `X-Avatar-Sig` over `taskaty-avatar-meta-v1\n<userId>\n<avatarHash>\n<byteSize>`, then invalidates both the bounded `16`-entry (`<= 1 MiB`) in-isolate LRU and `caches.default`.
  - `GET /profile/avatar/:userId` enforces a strict **Zero-Scraping Auth Gate** — callers must be `:userId` itself, an active friend (`friendships.status = 'active'`), or present a valid unexpired Ed25519-signed `X-Taskaty-Avatar-Grant` issued by `:userId` for the caller; everyone else receives `403 Forbidden`.
  - Supports `If-None-Match` (`304 Not Modified`) directly from the bounded isolate LRU (`X-Taskaty-Cache: HIT-LRU`, **0 D1 reads**) or Custom Domain `caches.default` (`X-Taskaty-Cache: HIT-EDGE`), falling back to D1 (`X-Taskaty-Cache: MISS-D1`).
  - `DELETE /profile/avatar` deletes the owner's avatar BLOB and purges both cache layers.
- **Strict Private 1:1 Reaction Isolation:**
  - `PUT /peers/:peerId/reactions` and `GET /peers/:peerId/reactions` store only pairwise E2EE ciphertext on the bilateral primary key `(sender_id, recipient_id, target_day)` and query strictly with `WHERE (sender_id = ?1 AND recipient_id = ?2) OR (sender_id = ?2 AND recipient_id = ?1)`.
  - Friend B's reaction is never visible to Friend A, plaintext emoji payloads are rejected, and aggregate counts are never exposed.

## Local Verification

```bash
# Validate D1 SQLite schema with foreign keys enabled
sqlite3 :memory: < migrations/0001_init.sql

# Run full Node.js WebCrypto test suite (zero npm installs)
node --test tests/worker.test.mjs
```
