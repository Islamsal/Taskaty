-- Taskaty Personal Cloudflare Hub — D1 SQLite Initial Schema (Migration 0001)
-- 100% Free Tier (500 MB/DB, 5M rows read/day, 100K writes/day, zero credit card).
-- Matches social-plan.md (§4.5, §4.6, §6.1) with strict 1:1 reaction isolation
-- and zero-scraping E2EE profile_avatars BLOB storage (<= 65,568 B).

PRAGMA foreign_keys = ON;

-- 0. Hub Metadata & Monotonic Sync Sequence Allocator
CREATE TABLE IF NOT EXISTS schema_meta (
  key   TEXT PRIMARY KEY,                  -- 'schema_version', 'owner_uid', 'worker_version'
  value TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS hub_sequences (
  name     TEXT PRIMARY KEY,               -- 'sync_seq'
  next_val INTEGER NOT NULL CHECK (next_val >= 1)
);

INSERT OR IGNORE INTO schema_meta (key, value) VALUES ('schema_version', '1');
INSERT OR IGNORE INTO schema_meta (key, value) VALUES ('worker_version', '1.0.0');
INSERT OR IGNORE INTO hub_sequences (name, next_val) VALUES ('sync_seq', 1);

-- 1. Local Hub Users (Owner + Approved Sponsored Guests)
CREATE TABLE IF NOT EXISTS users (
  user_id       TEXT PRIMARY KEY,          -- 26-char base32(SHA256(sign_pub_key)) = 130 bits
  u_code        TEXT UNIQUE NOT NULL,      -- Rotatable TSK-XXXX-XX
  role          TEXT NOT NULL DEFAULT 'owner' CHECK (role IN ('owner', 'guest')),
  display_name  TEXT NOT NULL,             -- Sanitized <= 64 UTF-8 chars, no control/BiDi chars
  sign_pub_key  TEXT NOT NULL,             -- Base64 32-byte Ed25519 signing public key
  box_pub_key   TEXT NOT NULL DEFAULT '',  -- Base64 32-byte X25519 encryption public key
  max_friends   INTEGER NOT NULL DEFAULT 25 CHECK (max_friends >= 0),
  created_at    INTEGER NOT NULL,
  updated_at    INTEGER NOT NULL
);

-- 2. Sponsored Guest Slots, Enforced Byte Quotas & 30-Day Migration Grace
CREATE TABLE IF NOT EXISTS guest_slots (
  guest_user_id      TEXT PRIMARY KEY REFERENCES users(user_id) ON DELETE CASCADE,
  approved_by        TEXT NOT NULL REFERENCES users(user_id),
  status             TEXT NOT NULL CHECK (status IN ('pending', 'active', 'migrated', 'revoked')),
  quota_bytes        INTEGER NOT NULL DEFAULT 5242880 CHECK (quota_bytes > 0), -- 5 MB cap (507 on exceed)
  used_bytes         INTEGER NOT NULL DEFAULT 0 CHECK (used_bytes >= 0),
  daily_req_limit    INTEGER NOT NULL DEFAULT 500 CHECK (daily_req_limit > 0),
  migration_cert     TEXT,                 -- Plaintext self-signed JSON cert during 30d grace
  migration_seq      INTEGER NOT NULL DEFAULT 0,
  grace_expires_at   INTEGER,              -- Unix timestamp (30 days post-graduation)
  created_at         INTEGER NOT NULL,
  updated_at         INTEGER NOT NULL
);

-- 3. Friend, Cadence-Switch & Guest-Hosting Requests (with 0-RTT E2EE invite preview)
CREATE TABLE IF NOT EXISTS friend_requests (
  id                  TEXT PRIMARY KEY,
  from_user_id        TEXT NOT NULL,
  to_user_id          TEXT NOT NULL,
  from_hub_url        TEXT NOT NULL,       -- Validated HTTPS SSRF-safe URL
  from_sign_pub_key   TEXT NOT NULL,       -- Base64 32-byte Ed25519 pubkey
  from_box_pub_key    TEXT NOT NULL,       -- Base64 32-byte X25519 pubkey
  key_binding_sig     TEXT NOT NULL,       -- Ed25519("taskaty-keybind-v1" || ed25519 || x25519)
  req_type            TEXT NOT NULL CHECK (req_type IN ('friend_only', 'friend_and_share', 'cadence_change', 'guest_host_request')),
  proposed_cadence    TEXT NOT NULL CHECK (proposed_cadence IN ('none', 'daily', 'weekly', 'monthly', 'yearly')),
  invite_preview_e2ee TEXT,                -- Optional Base64 E2EE JSON (<= 48 KB: displayName + avatarKey + optional inline <= 24 KB)
  status              TEXT NOT NULL CHECK (status IN ('pending', 'accepted', 'declined', 'cancelled')),
  server_seq          INTEGER NOT NULL DEFAULT 0,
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
  peer_hub_url        TEXT NOT NULL DEFAULT '',
  peer_sign_pub_key   TEXT NOT NULL,       -- Base64 32-byte Ed25519 pubkey
  peer_box_pub_key    TEXT NOT NULL DEFAULT '', -- Base64 32-byte X25519 pubkey
  status              TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'paused', 'blocked')),
  last_migration_seq  INTEGER NOT NULL DEFAULT 0,
  share_cadence       TEXT NOT NULL DEFAULT 'none' CHECK (share_cadence IN ('none', 'daily', 'weekly', 'monthly', 'yearly')),
  share_detail_level  TEXT NOT NULL DEFAULT 'counts_only' CHECK (share_detail_level IN ('counts_only', 'titles_opt_in')),
  include_task_titles INTEGER NOT NULL DEFAULT 0 CHECK (include_task_titles IN (0, 1)),
  server_seq          INTEGER NOT NULL DEFAULT 0,
  updated_at          INTEGER NOT NULL,
  PRIMARY KEY (local_user_id, peer_user_id)
);
CREATE INDEX IF NOT EXISTS idx_friendships_peer ON friendships(peer_user_id, status);
CREATE INDEX IF NOT EXISTS idx_friendships_local_status ON friendships(local_user_id, status);
CREATE INDEX IF NOT EXISTS idx_friendships_local_seq ON friendships(local_user_id, server_seq);

-- 5. Unified E2EE Envelopes (Snapshots, Daily/Weekly/Monthly/Yearly Reports, Nudges, 1:1 Reactions, Avatar Key Updates)
CREATE TABLE IF NOT EXISTS envelopes (
  id           TEXT PRIMARY KEY,
  sender_id    TEXT NOT NULL,
  recipient_id TEXT NOT NULL,
  kind         TEXT NOT NULL CHECK (kind IN (
    'snapshot',
    'daily_report',
    'weekly_report',
    'monthly_report',
    'yearly_report',
    'nudge',
    'reaction_1to1',
    'avatar_key_update'
  )),
  dedup_key    TEXT NOT NULL,              -- Bound inside binary AAD (e.g. avatar:<avatar_hash>)
  pair_seq     INTEGER NOT NULL,           -- Per-pair monotonic seq (detects silent drops)
  eph_x25519   TEXT NOT NULL,              -- Base64 ephemeral X25519 pubkey
  ciphertext   TEXT NOT NULL,              -- Base64 AES-256-GCM box (<= 32 KB)
  inner_sig    TEXT NOT NULL,              -- Verify-then-Decrypt Ed25519 signature
  payload_size INTEGER NOT NULL CHECK (payload_size > 0),
  server_seq   INTEGER NOT NULL DEFAULT 0,
  created_at   INTEGER NOT NULL,
  expires_at   INTEGER NOT NULL,
  UNIQUE (sender_id, recipient_id, dedup_key)
);
CREATE INDEX IF NOT EXISTS idx_env_recipient_seq ON envelopes(recipient_id, server_seq);
CREATE INDEX IF NOT EXISTS idx_env_expires ON envelopes(expires_at);

-- 6. Strict Private 1:1 E2EE Reactions (1 Upserted Pairwise Row per Sender + Recipient + Day)
-- Stores ONLY pairwise E2EE ciphertext — never plaintext emoji codes, never exposed to any
-- third friend, and never aggregated into counts.
CREATE TABLE IF NOT EXISTS private_reactions (
  sender_id    TEXT NOT NULL,
  recipient_id TEXT NOT NULL,
  target_day   TEXT NOT NULL,              -- Local YYYY-MM-DD
  target_ref   TEXT,                       -- Optional envelope_id reference inside the 1:1 pair
  pair_seq     INTEGER NOT NULL DEFAULT 1, -- Bound inside binary AAD
  eph_x25519   TEXT NOT NULL,              -- Base64 ephemeral X25519 pubkey
  ciphertext   TEXT NOT NULL,              -- Base64 AES-256-GCM box for {"emojiCode": ...}
  inner_sig    TEXT NOT NULL,              -- Verify-then-Decrypt Ed25519 signature
  server_seq   INTEGER NOT NULL DEFAULT 0,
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

-- Written ONLY AFTER Ed25519 signature verification succeeds (never on unauthenticated traffic)
CREATE TABLE IF NOT EXISTS auth_nonces (
  user_id    TEXT NOT NULL,
  nonce      TEXT NOT NULL,
  expires_at INTEGER NOT NULL,
  PRIMARY KEY (user_id, nonce)
);
CREATE INDEX IF NOT EXISTS idx_nonces_expires ON auth_nonces(expires_at);

CREATE TABLE IF NOT EXISTS rate_limits (
  bucket_key   TEXT PRIMARY KEY,           -- e.g. nudge:<sender>:<recipient>, guest_day:<uid>:<ymd>
  hit_count    INTEGER NOT NULL,
  window_start INTEGER NOT NULL,
  locked_until INTEGER NOT NULL DEFAULT 0
);

-- 8. Encrypted Peer Profile Avatars (1 upserted row per hub user; max <= 65,568 B ciphertext BLOB)
-- AES-256-GCM ciphertext of 256x256 metadata-stripped JPEG thumbnail (<= 64 KB plaintext + 28B GCM overhead).
CREATE TABLE IF NOT EXISTS profile_avatars (
  user_id         TEXT PRIMARY KEY REFERENCES users(user_id) ON DELETE CASCADE,
  avatar_hash     TEXT NOT NULL CHECK (length(avatar_hash) = 64),
  mime_type       TEXT NOT NULL DEFAULT 'image/jpeg'
                  CHECK (mime_type IN ('image/jpeg', 'image/png', 'image/webp', 'image/heic')),
  ciphertext_blob BLOB NOT NULL,
  byte_size       INTEGER NOT NULL CHECK (byte_size > 0 AND byte_size <= 65568),
  avatar_sig      TEXT NOT NULL,
  server_seq      INTEGER NOT NULL DEFAULT 0,
  updated_at      INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_profile_avatars_seq ON profile_avatars(user_id, server_seq);
