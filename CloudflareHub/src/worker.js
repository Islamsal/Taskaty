/**
 * Taskaty Personal Cloudflare Hub Worker (Zero Dependencies, 100% Free Tier)
 *
 * Implements:
 * - GET    /health                     (0 D1 reads)
 * - PUT    /profile/avatar             (Ed25519 auth + X-Avatar-Sig + <= 65,568 B BLOB upsert + cache invalidation)
 * - GET    /profile/avatar/:userId     (Zero-Scraping gate: self | active friend | signed X-Taskaty-Avatar-Grant,
 *                                       bounded 16-entry / <= 1 MB isolate LRU + caches.default + 304 ETag fast-path)
 * - DELETE /profile/avatar             (Ed25519 owner auth + D1 delete + cache purge)
 * - PUT    /peers/:peerId/reactions    (Strict Private 1:1 E2EE bilateral reaction upsert, zero fan-out)
 * - GET    /peers/:peerId/reactions    (Strict Private 1:1 bilateral query, zero cross-friend leak, zero aggregates)
 */

export const MAX_AVATAR_BYTES = 65568; // 64 KiB plaintext + 28 B AES-256-GCM nonce/tag + slack
export const MAX_REACTION_BODY_BYTES = 32768; // 32 KiB max JSON envelope body
export const MAX_CLOCK_SKEW_SECONDS = 300;
export const LRU_MAX_ENTRIES = 16;
export const LRU_MAX_TOTAL_BYTES = 1024 * 1024; // 1 MiB hard ceiling
export const ALLOWED_AVATAR_MIMES = new Set([
  "image/jpeg",
  "image/png",
  "image/webp",
  "image/heic",
]);

const SHA256_HEX_RE = /^[0-9a-f]{64}$/;
const SAFE_ID_RE = /^[A-Za-z0-9._:-]{1,128}$/;
const SAFE_NONCE_RE = /^[A-Za-z0-9._-]{8,128}$/;
const TARGET_DAY_RE = /^\d{4}-\d{2}-\d{2}$/;
const ED25519_SPKI_PREFIX = new Uint8Array([
  0x30, 0x2a, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x03, 0x21, 0x00,
]);

const TEXT_ENCODER = new TextEncoder();
const TEXT_DECODER = new TextDecoder();

// ---------------------------------------------------------------------------
// Bounded In-Isolate LRU Cache (<= 16 entries AND <= 1 MiB total ciphertext)
// ---------------------------------------------------------------------------

export class BoundedAvatarLRU {
  constructor(maxEntries = LRU_MAX_ENTRIES, maxTotalBytes = LRU_MAX_TOTAL_BYTES) {
    this.maxEntries = maxEntries;
    this.maxTotalBytes = maxTotalBytes;
    this.map = new Map();
    this.totalBytes = 0;
  }

  get size() {
    return this.map.size;
  }

  get(userId) {
    const entry = this.map.get(userId);
    if (!entry) return undefined;
    // Promote to most-recently-used
    this.map.delete(userId);
    this.map.set(userId, entry);
    return entry;
  }

  set(userId, entry) {
    if (!entry || !entry.ciphertextBlob) return false;
    const byteSize = entry.ciphertextBlob.byteLength;
    if (byteSize <= 0 || byteSize > this.maxTotalBytes) {
      return false;
    }

    if (this.map.has(userId)) {
      const prev = this.map.get(userId);
      this.totalBytes -= prev.ciphertextBlob.byteLength;
      this.map.delete(userId);
    }

    while (
      this.map.size >= this.maxEntries ||
      this.totalBytes + byteSize > this.maxTotalBytes
    ) {
      const oldestKey = this.map.keys().next().value;
      if (oldestKey === undefined) break;
      const oldest = this.map.get(oldestKey);
      this.map.delete(oldestKey);
      this.totalBytes -= oldest.ciphertextBlob.byteLength;
    }

    this.map.set(userId, entry);
    this.totalBytes += byteSize;
    return true;
  }

  delete(userId) {
    const prev = this.map.get(userId);
    if (!prev) return false;
    this.totalBytes -= prev.ciphertextBlob.byteLength;
    return this.map.delete(userId);
  }

  clear() {
    this.map.clear();
    this.totalBytes = 0;
  }
}

// ---------------------------------------------------------------------------
// Bounded TTL Map (for short-lived pubkey / friendship / replay caches)
// ---------------------------------------------------------------------------

class BoundedTTLMap {
  constructor(maxEntries = 256) {
    this.maxEntries = maxEntries;
    this.map = new Map();
  }

  get(key, nowSec) {
    const item = this.map.get(key);
    if (!item) return undefined;
    if (item.expiresAt <= nowSec) {
      this.map.delete(key);
      return undefined;
    }
    return item.value;
  }

  set(key, value, expiresAt) {
    if (this.map.has(key)) {
      this.map.delete(key);
    } else if (this.map.size >= this.maxEntries) {
      const oldestKey = this.map.keys().next().value;
      if (oldestKey !== undefined) this.map.delete(oldestKey);
    }
    this.map.set(key, { value, expiresAt });
  }

  delete(key) {
    this.map.delete(key);
  }

  clear() {
    this.map.clear();
  }
}

// ---------------------------------------------------------------------------
// Crypto & Encoding Utilities (Zero External Dependencies)
// ---------------------------------------------------------------------------

export function bytesToHex(bytes) {
  let out = "";
  for (let i = 0; i < bytes.length; i++) {
    out += bytes[i].toString(16).padStart(2, "0");
  }
  return out;
}

export async function sha256Hex(data) {
  const bytes = data instanceof Uint8Array ? data : new Uint8Array(data);
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return bytesToHex(new Uint8Array(digest));
}

export function base64ToBytes(input) {
  if (typeof input !== "string" || input.length === 0) return null;
  // Support both standard Base64 and Base64URL
  const normalized = input.trim().replace(/-/g, "+").replace(/_/g, "/");
  if (!/^[A-Za-z0-9+/]*={0,2}$/.test(normalized)) return null;
  const padLen = (4 - (normalized.length % 4)) % 4;
  const padded = normalized + "=".repeat(padLen);
  try {
    const binary = atob(padded);
    const bytes = new Uint8Array(binary.length);
    for (let i = 0; i < binary.length; i++) {
      bytes[i] = binary.charCodeAt(i);
    }
    return bytes;
  } catch {
    return null;
  }
}

export function bytesToBase64(bytes) {
  const arr = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes);
  let binary = "";
  for (let i = 0; i < arr.length; i++) {
    binary += String.fromCharCode(arr[i]);
  }
  return btoa(binary);
}

export function bytesToBase64Url(bytes) {
  return bytesToBase64(bytes)
    .replace(/\+/g, "-")
    .replace(/\//g, "_")
    .replace(/=+$/g, "");
}

export function toUint8Array(blob) {
  if (blob instanceof Uint8Array) return blob;
  if (blob instanceof ArrayBuffer) return new Uint8Array(blob);
  if (ArrayBuffer.isView(blob)) {
    return new Uint8Array(blob.buffer, blob.byteOffset, blob.byteLength);
  }
  if (Array.isArray(blob)) {
    return new Uint8Array(blob);
  }
  return null;
}

export function constantTimeEqualStrings(a, b) {
  if (typeof a !== "string" || typeof b !== "string") return false;
  const aBytes = TEXT_ENCODER.encode(a);
  const bBytes = TEXT_ENCODER.encode(b);
  const len = Math.max(aBytes.length, bBytes.length);
  let diff = aBytes.length ^ bBytes.length;
  for (let i = 0; i < len; i++) {
    diff |= (aBytes[i] ?? 0) ^ (bBytes[i] ?? 0);
  }
  return diff === 0;
}

function extractRawEd25519PubKey(bytes) {
  if (!bytes) return null;
  if (bytes.byteLength === 32) return bytes;
  if (bytes.byteLength === 44) {
    let matchesPrefix = true;
    for (let i = 0; i < ED25519_SPKI_PREFIX.length; i++) {
      if (bytes[i] !== ED25519_SPKI_PREFIX[i]) {
        matchesPrefix = false;
        break;
      }
    }
    if (matchesPrefix) {
      return bytes.subarray(12);
    }
  }
  return null;
}

async function importEd25519PublicKey(pubKeyBase64) {
  const decoded = base64ToBytes(pubKeyBase64);
  const raw = extractRawEd25519PubKey(decoded);
  if (!raw) return null;
  try {
    return await crypto.subtle.importKey("raw", raw, "Ed25519", false, ["verify"]);
  } catch {
    return null;
  }
}

async function verifyEd25519Signature(cryptoKey, signatureBase64, message) {
  if (!cryptoKey) return false;
  const sigBytes = base64ToBytes(signatureBase64);
  if (!sigBytes || sigBytes.byteLength !== 64) return false;
  const msgBytes = typeof message === "string" ? TEXT_ENCODER.encode(message) : message;
  try {
    return await crypto.subtle.verify("Ed25519", cryptoKey, sigBytes, msgBytes);
  } catch {
    return false;
  }
}

// ---------------------------------------------------------------------------
// Canonical Signing Messages & Avatar Grant Helpers
// ---------------------------------------------------------------------------

export function buildCanonicalRequestMessage(method, path, timestamp, nonce, bodySha256) {
  return `${method.toUpperCase()}\n${path}\n${timestamp}\n${nonce}\n${bodySha256}`;
}

export function buildAvatarMetaMessage(userId, avatarHash, byteSize) {
  return `taskaty-avatar-meta-v1\n${userId}\n${avatarHash}\n${byteSize}`;
}

export function buildAvatarGrantMessage(payloadBase64Url) {
  return `taskaty-avatar-grant-v1\n${payloadBase64Url}`;
}

/**
 * Helper to mint a signed `X-Taskaty-Avatar-Grant` token for a pending invitee.
 * Format: `<base64url(payloadJson)>.<base64url(ed25519Sig)>`
 */
export async function createAvatarGrantToken({
  owner,
  viewer,
  exp,
  avatarHash,
  viewerPubKey,
  ownerPrivateKey,
}) {
  const payload = { v: 1, owner, viewer, exp };
  if (avatarHash) payload.avatarHash = avatarHash;
  if (viewerPubKey) payload.viewerPubKey = viewerPubKey;
  const payloadB64Url = bytesToBase64Url(TEXT_ENCODER.encode(JSON.stringify(payload)));
  const msgBytes = TEXT_ENCODER.encode(buildAvatarGrantMessage(payloadB64Url));
  const sigBuf = await crypto.subtle.sign("Ed25519", ownerPrivateKey, msgBytes);
  const sigB64Url = bytesToBase64Url(new Uint8Array(sigBuf));
  return `${payloadB64Url}.${sigB64Url}`;
}

export function parseAvatarGrantHeader(token) {
  if (typeof token !== "string" || token.length === 0 || token.length > 4096) {
    return null;
  }
  const parts = token.trim().split(".");
  if (parts.length !== 2 || !parts[0] || !parts[1]) return null;
  const [payloadB64Url, sigB64Url] = parts;
  const payloadBytes = base64ToBytes(payloadB64Url);
  if (!payloadBytes || payloadBytes.byteLength > 2048) return null;
  let payload;
  try {
    payload = JSON.parse(TEXT_DECODER.decode(payloadBytes));
  } catch {
    return null;
  }
  if (
    !payload ||
    typeof payload !== "object" ||
    payload.v !== 1 ||
    typeof payload.owner !== "string" ||
    typeof payload.viewer !== "string" ||
    typeof payload.exp !== "number" ||
    !Number.isFinite(payload.exp)
  ) {
    return null;
  }
  if (payload.avatarHash !== undefined && !SHA256_HEX_RE.test(payload.avatarHash)) {
    return null;
  }
  if (payload.viewerPubKey !== undefined && typeof payload.viewerPubKey !== "string") {
    return null;
  }
  return { payload, payloadB64Url, sigB64Url };
}

// ---------------------------------------------------------------------------
// ETag & HTTP Response Helpers
// ---------------------------------------------------------------------------

export function normalizeETag(etag) {
  if (typeof etag !== "string") return "";
  let s = etag.trim();
  if (s.startsWith("W/")) s = s.slice(2).trim();
  if (s.startsWith('"') && s.endsWith('"') && s.length >= 2) {
    s = s.slice(1, -1);
  }
  return s;
}

export function ifNoneMatchMatches(ifNoneMatchHeader, avatarHash) {
  if (typeof ifNoneMatchHeader !== "string" || !ifNoneMatchHeader.trim()) {
    return false;
  }
  const tags = ifNoneMatchHeader.split(",");
  for (const rawTag of tags) {
    const trimmed = rawTag.trim();
    if (trimmed === "*") return true;
    const candidate = normalizeETag(trimmed);
    if (candidate && constantTimeEqualStrings(candidate, avatarHash)) {
      return true;
    }
  }
  return false;
}

function jsonResponse(body, status = 200, extraHeaders = {}) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      "Cache-Control": "no-store",
      "X-Content-Type-Options": "nosniff",
      ...extraHeaders,
    },
  });
}

function buildAvatarResponse(entry, cacheStatus, isNotModified) {
  const headers = {
    ETag: `"${entry.avatarHash}"`,
    "Cache-Control": "private, max-age=0, must-revalidate",
    "X-Avatar-Hash": entry.avatarHash,
    "X-Avatar-Mime": entry.mimeType,
    "X-Avatar-Sig": entry.avatarSig,
    "X-Avatar-Updated-At": String(entry.updatedAt),
    "X-Taskaty-Cache": cacheStatus,
    "X-Content-Type-Options": "nosniff",
  };
  if (isNotModified) {
    return new Response(null, { status: 304, headers });
  }
  headers["Content-Type"] = "application/octet-stream";
  headers["Content-Length"] = String(entry.byteSize);
  return new Response(entry.ciphertextBlob, { status: 200, headers });
}

// ---------------------------------------------------------------------------
// Cloudflare Edge Cache (`caches.default`) Safe Helpers
// ---------------------------------------------------------------------------

function edgeAvatarCacheKey(userId) {
  return new Request(
    `https://avatar-cache.taskaty.internal/v1/avatars/${encodeURIComponent(userId)}`,
    { method: "GET" }
  );
}

function getEdgeCache(overrideCache) {
  if (overrideCache !== undefined) return overrideCache;
  if (typeof caches !== "undefined" && caches && caches.default) {
    return caches.default;
  }
  return null;
}

async function edgeCacheMatch(edgeCache, userId) {
  if (!edgeCache) return null;
  try {
    const resp = await edgeCache.match(edgeAvatarCacheKey(userId));
    if (!resp) return null;
    const avatarHash = resp.headers.get("X-Avatar-Hash") || "";
    const mimeType = resp.headers.get("X-Avatar-Mime") || "image/jpeg";
    const avatarSig = resp.headers.get("X-Avatar-Sig") || "";
    const updatedAt = Number(resp.headers.get("X-Avatar-Updated-At") || "0");
    if (!SHA256_HEX_RE.test(avatarHash) || !ALLOWED_AVATAR_MIMES.has(mimeType)) {
      return null;
    }
    const buf = await resp.arrayBuffer();
    const ciphertextBlob = new Uint8Array(buf);
    if (ciphertextBlob.byteLength <= 0 || ciphertextBlob.byteLength > MAX_AVATAR_BYTES) {
      return null;
    }
    return {
      userId,
      avatarHash,
      mimeType,
      ciphertextBlob,
      byteSize: ciphertextBlob.byteLength,
      avatarSig,
      updatedAt,
    };
  } catch {
    // Gracefully ignore *.workers.dev no-op / runtime cache errors
    return null;
  }
}

async function edgeCachePut(edgeCache, entry, ctx) {
  if (!edgeCache) return;
  try {
    const cacheable = new Response(entry.ciphertextBlob, {
      status: 200,
      headers: {
        "Content-Type": "application/octet-stream",
        "Cache-Control": "public, max-age=86400",
        ETag: `"${entry.avatarHash}"`,
        "X-Avatar-Hash": entry.avatarHash,
        "X-Avatar-Mime": entry.mimeType,
        "X-Avatar-Sig": entry.avatarSig,
        "X-Avatar-Updated-At": String(entry.updatedAt),
      },
    });
    const op = edgeCache.put(edgeAvatarCacheKey(entry.userId), cacheable);
    if (ctx && typeof ctx.waitUntil === "function") {
      ctx.waitUntil(Promise.resolve(op).catch(() => {}));
    } else {
      await op;
    }
  } catch {
    // Gracefully ignore *.workers.dev no-op
  }
}

async function edgeCacheDelete(edgeCache, userId, ctx) {
  if (!edgeCache) return;
  try {
    const op = edgeCache.delete(edgeAvatarCacheKey(userId));
    if (ctx && typeof ctx.waitUntil === "function") {
      ctx.waitUntil(Promise.resolve(op).catch(() => {}));
    } else {
      await op;
    }
  } catch {
    // Gracefully ignore *.workers.dev no-op
  }
}

// ---------------------------------------------------------------------------
// Worker Factory (Cleanly Testable in Node.js + Deployable to Cloudflare)
// ---------------------------------------------------------------------------

export function createWorker(options = {}) {
  const nowFn = options.now ?? (() => Math.floor(Date.now() / 1000));
  const authCacheTTL = options.authCacheTTL ?? 60;
  const avatarLRU = new BoundedAvatarLRU(
    options.lruMaxEntries ?? LRU_MAX_ENTRIES,
    options.lruMaxTotalBytes ?? LRU_MAX_TOTAL_BYTES
  );
  const userKeyCache = new BoundedTTLMap(256);
  const friendshipCache = new BoundedTTLMap(512);
  const seenNonces = new BoundedTTLMap(4096);

  async function resolveUserFromDB(db, userId, nowSec) {
    const cached = userKeyCache.get(`user:${userId}`, nowSec);
    if (cached !== undefined) return cached;

    const row = await db
      .prepare("SELECT user_id, role, sign_pub_key FROM users WHERE user_id = ?1")
      .bind(userId)
      .first();

    if (!row || !row.sign_pub_key) {
      return null;
    }

    const cryptoKey = await importEd25519PublicKey(row.sign_pub_key);
    if (!cryptoKey) return null;

    const entry = {
      userId: row.user_id,
      role: row.role || "owner",
      signPubKey: row.sign_pub_key,
      cryptoKey,
      isLocalUser: true,
    };
    userKeyCache.set(`user:${userId}`, entry, nowSec + authCacheTTL);
    return entry;
  }

  async function resolveRemoteFriendKey(db, peerUserId, localUserId, nowSec) {
    const cacheKey = `peer:${localUserId || "*"}:${peerUserId}`;
    const cached = userKeyCache.get(cacheKey, nowSec);
    if (cached !== undefined) return cached;

    let row;
    if (localUserId) {
      row = await db
        .prepare(
          "SELECT peer_user_id, peer_sign_pub_key FROM friendships WHERE local_user_id = ?1 AND peer_user_id = ?2 AND status = 'active' LIMIT 1"
        )
        .bind(localUserId, peerUserId)
        .first();
    } else {
      row = await db
        .prepare(
          "SELECT peer_user_id, peer_sign_pub_key FROM friendships WHERE peer_user_id = ?1 AND status = 'active' LIMIT 1"
        )
        .bind(peerUserId)
        .first();
    }

    if (!row || !row.peer_sign_pub_key) return null;
    const cryptoKey = await importEd25519PublicKey(row.peer_sign_pub_key);
    if (!cryptoKey) return null;

    const entry = {
      userId: row.peer_user_id,
      role: "peer",
      signPubKey: row.peer_sign_pub_key,
      cryptoKey,
      isLocalUser: false,
    };
    userKeyCache.set(cacheKey, entry, nowSec + authCacheTTL);
    return entry;
  }

  async function verifyAvatarGrant(db, grantHeader, targetUserId, callerUserId, nowSec) {
    const parsed = parseAvatarGrantHeader(grantHeader);
    if (!parsed) {
      return { valid: false, reason: "malformed_grant" };
    }
    const { payload, payloadB64Url, sigB64Url } = parsed;

    // Must match target owner and caller viewer, and must be strictly unexpired
    if (
      !constantTimeEqualStrings(payload.owner, targetUserId) ||
      !constantTimeEqualStrings(payload.viewer, callerUserId)
    ) {
      return { valid: false, reason: "grant_subject_mismatch" };
    }
    if (payload.exp <= nowSec) {
      return { valid: false, reason: "grant_expired" };
    }

    // Verify owner's Ed25519 signature over the grant
    const owner = await resolveUserFromDB(db, targetUserId, nowSec);
    if (!owner) {
      return { valid: false, reason: "grant_owner_unknown" };
    }

    const msg = buildAvatarGrantMessage(payloadB64Url);
    const sigOk = await verifyEd25519Signature(owner.cryptoKey, sigB64Url, msg);
    if (!sigOk) {
      return { valid: false, reason: "grant_invalid_signature" };
    }

    return {
      valid: true,
      payload,
    };
  }

  async function isActiveFriendship(db, userA, userB, nowSec) {
    const cacheKey = `${userA}::${userB}`;
    const cached = friendshipCache.get(cacheKey, nowSec);
    if (cached === true) return true;

    const row = await db
      .prepare(
        `SELECT 1 AS ok FROM friendships
         WHERE status = 'active'
           AND ((local_user_id = ?1 AND peer_user_id = ?2)
             OR (local_user_id = ?2 AND peer_user_id = ?1))
         LIMIT 1`
      )
      .bind(userA, userB)
      .first();

    if (row) {
      friendshipCache.set(cacheKey, true, nowSec + authCacheTTL);
      friendshipCache.set(`${userB}::${userA}`, true, nowSec + authCacheTTL);
      return true;
    }
    return false;
  }

  async function allocateSyncSeq(db) {
    await db
      .prepare("INSERT OR IGNORE INTO hub_sequences (name, next_val) VALUES ('sync_seq', 1)")
      .run();
    const row = await db
      .prepare(
        "UPDATE hub_sequences SET next_val = next_val + 1 WHERE name = 'sync_seq' RETURNING next_val - 1 AS seq"
      )
      .first();
    if (row && typeof row.seq === "number") return row.seq;
    const fallback = await db
      .prepare("SELECT next_val FROM hub_sequences WHERE name = 'sync_seq'")
      .first();
    return fallback ? Number(fallback.next_val) : 1;
  }

  /**
   * Authenticates an Ed25519-signed Taskaty request.
   * Rejects missing/malformed headers and clock skew > 300s purely in memory (0 D1 reads).
   */
  async function authenticateRequest(request, env, bodyBytes, opts = {}) {
    const nowSec = nowFn();
    const userId = request.headers.get("X-Taskaty-User")?.trim() || "";
    const timestampStr = request.headers.get("X-Taskaty-Timestamp")?.trim() || "";
    const nonce = request.headers.get("X-Taskaty-Nonce")?.trim() || "";
    const signature = request.headers.get("X-Taskaty-Signature")?.trim() || "";

    if (!userId || !timestampStr || !nonce || !signature) {
      return {
        ok: false,
        response: jsonResponse({ ok: false, error: "missing_auth_headers" }, 401),
      };
    }

    if (!SAFE_ID_RE.test(userId) || !SAFE_NONCE_RE.test(nonce) || !/^\d+$/.test(timestampStr)) {
      return {
        ok: false,
        response: jsonResponse({ ok: false, error: "malformed_auth_headers" }, 401),
      };
    }

    const timestamp = Number(timestampStr);
    if (!Number.isSafeInteger(timestamp) || Math.abs(nowSec - timestamp) > MAX_CLOCK_SKEW_SECONDS) {
      return {
        ok: false,
        response: jsonResponse(
          { ok: false, error: "clock_skew", serverTs: nowSec },
          401
        ),
      };
    }

    // In-isolate replay guard (0 D1 reads)
    const nonceKey = `${userId}:${nonce}`;
    if (seenNonces.get(nonceKey, nowSec) !== undefined) {
      return {
        ok: false,
        response: jsonResponse({ ok: false, error: "replay_nonce" }, 401),
      };
    }

    // Resolve caller's Ed25519 public key
    let principal = await resolveUserFromDB(env.DB, userId, nowSec);
    let verifiedGrant = null;

    if (!principal && opts.allowRemotePeer) {
      principal = await resolveRemoteFriendKey(env.DB, userId, opts.targetUserId, nowSec);
    }

    // Remote pending invitee not in users/friendships may present an owner-signed
    // X-Taskaty-Avatar-Grant containing viewerPubKey.
    if (!principal && opts.allowGrantPubKey && opts.targetUserId) {
      const grantHeader = request.headers.get("X-Taskaty-Avatar-Grant");
      if (grantHeader) {
        const grantCheck = await verifyAvatarGrant(
          env.DB,
          grantHeader,
          opts.targetUserId,
          userId,
          nowSec
        );
        if (grantCheck.valid && grantCheck.payload.viewerPubKey) {
          const viewerKey = await importEd25519PublicKey(grantCheck.payload.viewerPubKey);
          if (viewerKey) {
            principal = {
              userId,
              role: "invitee",
              signPubKey: grantCheck.payload.viewerPubKey,
              cryptoKey: viewerKey,
              isLocalUser: false,
            };
            verifiedGrant = grantCheck;
          }
        } else if (!grantCheck.valid) {
          return {
            ok: false,
            response: jsonResponse({ ok: false, error: "forbidden_avatar_access" }, 403),
          };
        }
      }
    }

    if (!principal) {
      return {
        ok: false,
        response: jsonResponse({ ok: false, error: "unknown_user" }, 401),
      };
    }

    // Verify canonical Ed25519 request signature
    const url = new URL(request.url);
    const bodyHash = await sha256Hex(bodyBytes);
    const canonical = buildCanonicalRequestMessage(
      request.method,
      url.pathname,
      timestampStr,
      nonce,
      bodyHash
    );
    const sigValid = await verifyEd25519Signature(principal.cryptoKey, signature, canonical);
    if (!sigValid) {
      return {
        ok: false,
        response: jsonResponse({ ok: false, error: "invalid_signature" }, 401),
      };
    }

    // Record replay nonce post-verification (only persist to D1 on mutating requests so
    // cached GET /profile/avatar stays strictly 0 D1 reads/writes).
    const nonceExpiresAt = nowSec + MAX_CLOCK_SKEW_SECONDS * 2;
    seenNonces.set(nonceKey, true, nonceExpiresAt);

    if (opts.persistNonce) {
      try {
        const existing = await env.DB
          .prepare("SELECT 1 AS hit FROM auth_nonces WHERE user_id = ?1 AND nonce = ?2")
          .bind(userId, nonce)
          .first();
        if (existing) {
          return {
            ok: false,
            response: jsonResponse({ ok: false, error: "replay_nonce" }, 401),
          };
        }
        await env.DB
          .prepare("INSERT INTO auth_nonces (user_id, nonce, expires_at) VALUES (?1, ?2, ?3)")
          .bind(userId, nonce, nonceExpiresAt)
          .run();
      } catch {
        return {
          ok: false,
          response: jsonResponse({ ok: false, error: "replay_nonce" }, 401),
        };
      }
    }

    return {
      ok: true,
      principal,
      nowSec,
      verifiedGrant,
    };
  }

  // -------------------------------------------------------------------------
  // Endpoint Handlers
  // -------------------------------------------------------------------------

  async function handleHealth() {
    return jsonResponse({
      ok: true,
      service: "taskaty-hub",
      d1ProfileAvatars: true,
      privateReactions: true,
      maxAvatarBytes: MAX_AVATAR_BYTES,
    });
  }

  async function handlePutProfileAvatar(request, env, ctx) {
    // Pre-D1 Content-Length guard
    const contentLengthHeader = request.headers.get("Content-Length");
    if (contentLengthHeader !== null) {
      const declaredLen = Number(contentLengthHeader);
      if (Number.isFinite(declaredLen) && declaredLen > MAX_AVATAR_BYTES) {
        return jsonResponse(
          { ok: false, error: "avatar_too_large", maxAvatarBytes: MAX_AVATAR_BYTES },
          413
        );
      }
    }

    const bodyBuf = await request.arrayBuffer();
    const bodyBytes = new Uint8Array(bodyBuf);

    if (bodyBytes.byteLength > MAX_AVATAR_BYTES) {
      return jsonResponse(
        { ok: false, error: "avatar_too_large", maxAvatarBytes: MAX_AVATAR_BYTES },
        413
      );
    }

    if (bodyBytes.byteLength === 0) {
      return jsonResponse({ ok: false, error: "empty_avatar_body" }, 400);
    }

    const auth = await authenticateRequest(request, env, bodyBytes, {
      persistNonce: true,
    });
    if (!auth.ok) return auth.response;

    if (!auth.principal.isLocalUser) {
      return jsonResponse({ ok: false, error: "forbidden_owner_only" }, 403);
    }

    const userId = auth.principal.userId;
    const avatarHash = request.headers.get("X-Avatar-Hash")?.trim() || "";
    const avatarMime = request.headers.get("X-Avatar-Mime")?.trim() || "";
    const avatarSig = request.headers.get("X-Avatar-Sig")?.trim() || "";

    if (!SHA256_HEX_RE.test(avatarHash)) {
      return jsonResponse({ ok: false, error: "invalid_avatar_hash" }, 400);
    }
    if (!ALLOWED_AVATAR_MIMES.has(avatarMime)) {
      return jsonResponse({ ok: false, error: "invalid_avatar_mime" }, 400);
    }
    if (!avatarSig) {
      return jsonResponse({ ok: false, error: "missing_avatar_signature" }, 401);
    }

    // Verify Ed25519 X-Avatar-Sig over "taskaty-avatar-meta-v1\n<userId>\n<avatarHash>\n<byteSize>"
    const metaMsg = buildAvatarMetaMessage(userId, avatarHash, bodyBytes.byteLength);
    const metaSigValid = await verifyEd25519Signature(
      auth.principal.cryptoKey,
      avatarSig,
      metaMsg
    );
    if (!metaSigValid) {
      return jsonResponse({ ok: false, error: "invalid_avatar_signature" }, 401);
    }

    // Enforce guest byte quota if caller is a sponsored guest
    if (auth.principal.role === "guest") {
      const slot = await env.DB
        .prepare(
          "SELECT status, quota_bytes, used_bytes FROM guest_slots WHERE guest_user_id = ?1"
        )
        .bind(userId)
        .first();
      if (slot && slot.status !== "active") {
        return jsonResponse({ ok: false, error: "guest_slot_inactive" }, 403);
      }
      if (slot) {
        const prev = await env.DB
          .prepare("SELECT byte_size FROM profile_avatars WHERE user_id = ?1")
          .bind(userId)
          .first();
        const prevBytes = prev ? Number(prev.byte_size) : 0;
        const nextUsed = Math.max(0, Number(slot.used_bytes) - prevBytes) + bodyBytes.byteLength;
        if (nextUsed > Number(slot.quota_bytes)) {
          return jsonResponse({ ok: false, error: "guest_quota_exceeded" }, 507);
        }
        await env.DB
          .prepare("UPDATE guest_slots SET used_bytes = ?1, updated_at = ?2 WHERE guest_user_id = ?3")
          .bind(nextUsed, auth.nowSec, userId)
          .run();
      }
    }

    const updatedAt = auth.nowSec;
    const serverSeq = await allocateSyncSeq(env.DB);

    await env.DB
      .prepare(
        `INSERT INTO profile_avatars
           (user_id, avatar_hash, mime_type, ciphertext_blob, byte_size, avatar_sig, server_seq, updated_at)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)
         ON CONFLICT(user_id) DO UPDATE SET
           avatar_hash = excluded.avatar_hash,
           mime_type = excluded.mime_type,
           ciphertext_blob = excluded.ciphertext_blob,
           byte_size = excluded.byte_size,
           avatar_sig = excluded.avatar_sig,
           server_seq = excluded.server_seq,
           updated_at = excluded.updated_at`
      )
      .bind(
        userId,
        avatarHash,
        avatarMime,
        bodyBytes,
        bodyBytes.byteLength,
        avatarSig,
        serverSeq,
        updatedAt
      )
      .run();

    // Invalidate BOTH bounded isolate LRU AND Cloudflare caches.default
    avatarLRU.delete(userId);
    const edgeCache = getEdgeCache(options.edgeCache);
    await edgeCacheDelete(edgeCache, userId, ctx);

    return jsonResponse(
      {
        ok: true,
        avatarHash,
        byteSize: bodyBytes.byteLength,
        updatedAt,
      },
      200,
      { ETag: `"${avatarHash}"` }
    );
  }

  async function handleGetProfileAvatar(request, env, ctx, targetUserId) {
    if (!SAFE_ID_RE.test(targetUserId)) {
      return jsonResponse({ ok: false, error: "invalid_user_id" }, 400);
    }

    const emptyBody = new Uint8Array(0);
    const auth = await authenticateRequest(request, env, emptyBody, {
      allowRemotePeer: true,
      allowGrantPubKey: true,
      targetUserId,
      persistNonce: false,
    });
    if (!auth.ok) return auth.response;

    const callerUserId = auth.principal.userId;
    const nowSec = auth.nowSec;

    // Zero-Scraping Auth Gate:
    // Caller MUST be (a) :userId itself, OR (b) active friend in friendships,
    // OR (c) presenter of a valid unexpired Ed25519-signed X-Taskaty-Avatar-Grant
    // issued by :userId for caller. Otherwise strictly 403 Forbidden!
    let authorized = false;
    let verifiedGrant = auth.verifiedGrant || null;

    if (constantTimeEqualStrings(callerUserId, targetUserId)) {
      authorized = true;
    } else if (await isActiveFriendship(env.DB, targetUserId, callerUserId, nowSec)) {
      authorized = true;
    } else {
      if (verifiedGrant && verifiedGrant.valid) {
        authorized = true;
      } else {
        const grantHeader = request.headers.get("X-Taskaty-Avatar-Grant");
        if (grantHeader) {
          const check = await verifyAvatarGrant(
            env.DB,
            grantHeader,
            targetUserId,
            callerUserId,
            nowSec
          );
          if (check.valid) {
            authorized = true;
            verifiedGrant = check;
          }
        }
      }
    }

    if (!authorized) {
      return jsonResponse({ ok: false, error: "forbidden_avatar_access" }, 403);
    }

    const ifNoneMatch = request.headers.get("If-None-Match") || "";
    const grantPinnedHash = verifiedGrant?.payload?.avatarHash || null;

    // 1. Zero-Read Fast-Path: Bounded 16-entry (<= 1 MB) in-isolate LRU
    const lruEntry = avatarLRU.get(targetUserId);
    if (lruEntry) {
      if (grantPinnedHash && !constantTimeEqualStrings(grantPinnedHash, lruEntry.avatarHash)) {
        return jsonResponse({ ok: false, error: "forbidden_avatar_access" }, 403);
      }
      const isNotModified = ifNoneMatchMatches(ifNoneMatch, lruEntry.avatarHash);
      return buildAvatarResponse(lruEntry, "HIT-LRU", isNotModified);
    }

    // 2. Zero-Read Fast-Path: Cloudflare Edge Cache (caches.default on Custom Domain)
    const edgeCache = getEdgeCache(options.edgeCache);
    const edgeEntry = await edgeCacheMatch(edgeCache, targetUserId);
    if (edgeEntry) {
      avatarLRU.set(targetUserId, edgeEntry);
      if (grantPinnedHash && !constantTimeEqualStrings(grantPinnedHash, edgeEntry.avatarHash)) {
        return jsonResponse({ ok: false, error: "forbidden_avatar_access" }, 403);
      }
      const isNotModified = ifNoneMatchMatches(ifNoneMatch, edgeEntry.avatarHash);
      return buildAvatarResponse(edgeEntry, "HIT-EDGE", isNotModified);
    }

    // 3. Cache Miss: Query D1 profile_avatars
    const row = await env.DB
      .prepare(
        `SELECT user_id, avatar_hash, mime_type, ciphertext_blob, byte_size, avatar_sig, updated_at
         FROM profile_avatars
         WHERE user_id = ?1`
      )
      .bind(targetUserId)
      .first();

    if (!row) {
      return jsonResponse({ ok: false, error: "avatar_not_found" }, 404);
    }

    const blobBytes = toUint8Array(row.ciphertext_blob);
    if (!blobBytes || blobBytes.byteLength === 0 || blobBytes.byteLength > MAX_AVATAR_BYTES) {
      return jsonResponse({ ok: false, error: "corrupt_avatar_record" }, 500);
    }

    const entry = {
      userId: row.user_id,
      avatarHash: row.avatar_hash,
      mimeType: row.mime_type || "image/jpeg",
      ciphertextBlob: blobBytes,
      byteSize: Number(row.byte_size) || blobBytes.byteLength,
      avatarSig: row.avatar_sig,
      updatedAt: Number(row.updated_at),
    };

    if (grantPinnedHash && !constantTimeEqualStrings(grantPinnedHash, entry.avatarHash)) {
      return jsonResponse({ ok: false, error: "forbidden_avatar_access" }, 403);
    }

    // Populate bounded in-isolate LRU + caches.default
    avatarLRU.set(targetUserId, entry);
    await edgeCachePut(edgeCache, entry, ctx);

    const isNotModified = ifNoneMatchMatches(ifNoneMatch, entry.avatarHash);
    return buildAvatarResponse(entry, "MISS-D1", isNotModified);
  }

  async function handleDeleteProfileAvatar(request, env, ctx) {
    const bodyBytes = new Uint8Array(await request.arrayBuffer());
    const auth = await authenticateRequest(request, env, bodyBytes, {
      persistNonce: true,
    });
    if (!auth.ok) return auth.response;

    if (!auth.principal.isLocalUser) {
      return jsonResponse({ ok: false, error: "forbidden_owner_only" }, 403);
    }

    const userId = auth.principal.userId;

    // Refund guest quota bytes if applicable
    if (auth.principal.role === "guest") {
      const prev = await env.DB
        .prepare("SELECT byte_size FROM profile_avatars WHERE user_id = ?1")
        .bind(userId)
        .first();
      if (prev) {
        await env.DB
          .prepare(
            `UPDATE guest_slots
             SET used_bytes = MAX(0, used_bytes - ?1), updated_at = ?2
             WHERE guest_user_id = ?3`
          )
          .bind(Number(prev.byte_size), auth.nowSec, userId)
          .run();
      }
    }

    await env.DB
      .prepare("DELETE FROM profile_avatars WHERE user_id = ?1")
      .bind(userId)
      .run();

    // Purge BOTH isolate LRU and caches.default
    avatarLRU.delete(userId);
    const edgeCache = getEdgeCache(options.edgeCache);
    await edgeCacheDelete(edgeCache, userId, ctx);

    return jsonResponse({ ok: true, deleted: true }, 200);
  }

  async function handlePutPeerReaction(request, env, peerId, urlTargetDay = null) {
    if (!SAFE_ID_RE.test(peerId)) {
      return jsonResponse({ ok: false, error: "invalid_peer_id" }, 400);
    }

    const contentLengthHeader = request.headers.get("Content-Length");
    if (contentLengthHeader !== null && Number(contentLengthHeader) > MAX_REACTION_BODY_BYTES) {
      return jsonResponse({ ok: false, error: "payload_too_large" }, 413);
    }

    const bodyBytes = new Uint8Array(await request.arrayBuffer());
    if (bodyBytes.byteLength === 0 || bodyBytes.byteLength > MAX_REACTION_BODY_BYTES) {
      return jsonResponse(
        { ok: false, error: bodyBytes.byteLength === 0 ? "empty_body" : "payload_too_large" },
        bodyBytes.byteLength === 0 ? 400 : 413
      );
    }

    const auth = await authenticateRequest(request, env, bodyBytes, {
      allowRemotePeer: true,
      targetUserId: peerId,
      persistNonce: true,
    });
    if (!auth.ok) return auth.response;

    const callerUserId = auth.principal.userId;
    if (constantTimeEqualStrings(callerUserId, peerId)) {
      return jsonResponse({ ok: false, error: "cannot_react_to_self" }, 400);
    }

    // Strict active friendship gate
    const friends = await isActiveFriendship(env.DB, callerUserId, peerId, auth.nowSec);
    if (!friends) {
      return jsonResponse({ ok: false, error: "forbidden_not_friends" }, 403);
    }

    let payload;
    try {
      payload = JSON.parse(TEXT_DECODER.decode(bodyBytes));
    } catch {
      return jsonResponse({ ok: false, error: "invalid_json" }, 400);
    }

    if (!payload || typeof payload !== "object") {
      return jsonResponse({ ok: false, error: "invalid_json" }, 400);
    }

    // Reject plaintext emoji fields — reactions MUST be pairwise E2EE ciphertext only
    if ("emoji" in payload || "emojiCode" in payload || "emoji_code" in payload) {
      return jsonResponse({ ok: false, error: "plaintext_reaction_forbidden" }, 400);
    }

    const targetDay = String(urlTargetDay || payload.targetDay || payload.target_day || "").trim();
    const targetRefRaw = payload.targetRef ?? payload.target_ref ?? null;
    const targetRef = targetRefRaw === null ? null : String(targetRefRaw);
    const pairSeq = Number(payload.pairSeq ?? payload.pair_seq ?? 1);
    const ephX25519 = String(payload.ephX25519 || payload.eph_x25519 || "").trim();
    const ciphertext = String(payload.ciphertext || "").trim();
    const innerSig = String(payload.innerSig || payload.inner_sig || "").trim();

    if (!TARGET_DAY_RE.test(targetDay)) {
      return jsonResponse({ ok: false, error: "invalid_target_day" }, 400);
    }
    if (targetRef !== null && targetRef.length > 128) {
      return jsonResponse({ ok: false, error: "invalid_target_ref" }, 400);
    }
    if (!Number.isInteger(pairSeq) || pairSeq < 0) {
      return jsonResponse({ ok: false, error: "invalid_pair_seq" }, 400);
    }
    if (!ephX25519 || !ciphertext || !innerSig || ciphertext.length > MAX_REACTION_BODY_BYTES) {
      return jsonResponse({ ok: false, error: "missing_e2ee_fields" }, 400);
    }

    const serverSeq = await allocateSyncSeq(env.DB);
    const updatedAt = auth.nowSec;

    // Upsert strictly into the 1:1 bilateral PK (sender_id, recipient_id, target_day).
    // ZERO fan-out to any third friend, ZERO aggregate counters.
    await env.DB
      .prepare(
        `INSERT INTO private_reactions
           (sender_id, recipient_id, target_day, target_ref, pair_seq, eph_x25519, ciphertext, inner_sig, server_seq, updated_at)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10)
         ON CONFLICT(sender_id, recipient_id, target_day) DO UPDATE SET
           target_ref = excluded.target_ref,
           pair_seq = excluded.pair_seq,
           eph_x25519 = excluded.eph_x25519,
           ciphertext = excluded.ciphertext,
           inner_sig = excluded.inner_sig,
           server_seq = excluded.server_seq,
           updated_at = excluded.updated_at`
      )
      .bind(
        callerUserId,
        peerId,
        targetDay,
        targetRef,
        pairSeq,
        ephX25519,
        ciphertext,
        innerSig,
        serverSeq,
        updatedAt
      )
      .run();

    return jsonResponse({
      ok: true,
      senderId: callerUserId,
      recipientId: peerId,
      targetDay,
      pairSeq,
      serverSeq,
      updatedAt,
    });
  }

  async function handleGetPeerReactions(request, env, peerId) {
    if (!SAFE_ID_RE.test(peerId)) {
      return jsonResponse({ ok: false, error: "invalid_peer_id" }, 400);
    }

    const auth = await authenticateRequest(request, env, new Uint8Array(0), {
      allowRemotePeer: true,
      targetUserId: peerId,
      persistNonce: false,
    });
    if (!auth.ok) return auth.response;

    const callerUserId = auth.principal.userId;
    if (constantTimeEqualStrings(callerUserId, peerId)) {
      return jsonResponse({ ok: false, error: "invalid_peer_id" }, 400);
    }

    const friends = await isActiveFriendship(env.DB, callerUserId, peerId, auth.nowSec);
    if (!friends) {
      return jsonResponse({ ok: false, error: "forbidden_not_friends" }, 403);
    }

    const url = new URL(request.url);
    const targetDayFilter = url.searchParams.get("target_day");
    if (targetDayFilter !== null && !TARGET_DAY_RE.test(targetDayFilter)) {
      return jsonResponse({ ok: false, error: "invalid_target_day" }, 400);
    }

    // Strict Private 1:1 Reaction Isolation Query:
    // NEVER exposes Friend B's reaction to Friend A and NEVER computes aggregate counts.
    let result;
    if (targetDayFilter !== null) {
      result = await env.DB
        .prepare(
          `SELECT sender_id, recipient_id, target_day, target_ref,
                  pair_seq, eph_x25519, ciphertext, inner_sig, server_seq, updated_at
           FROM private_reactions
           WHERE ((sender_id = ?1 AND recipient_id = ?2)
               OR (sender_id = ?2 AND recipient_id = ?1))
             AND target_day = ?3
           ORDER BY server_seq ASC`
        )
        .bind(callerUserId, peerId, targetDayFilter)
        .all();
    } else {
      result = await env.DB
        .prepare(
          `SELECT sender_id, recipient_id, target_day, target_ref,
                  pair_seq, eph_x25519, ciphertext, inner_sig, server_seq, updated_at
           FROM private_reactions
           WHERE (sender_id = ?1 AND recipient_id = ?2)
              OR (sender_id = ?2 AND recipient_id = ?1)
           ORDER BY server_seq ASC`
        )
        .bind(callerUserId, peerId)
        .all();
    }

    const rows = Array.isArray(result?.results) ? result.results : [];
    const reactions = rows.map((r) => ({
      senderId: r.sender_id,
      recipientId: r.recipient_id,
      targetDay: r.target_day,
      targetRef: r.target_ref ?? null,
      pairSeq: Number(r.pair_seq),
      ephX25519: r.eph_x25519,
      ciphertext: r.ciphertext,
      innerSig: r.inner_sig,
      serverSeq: Number(r.server_seq),
      updatedAt: Number(r.updated_at),
    }));

    return jsonResponse(
      {
        ok: true,
        peerId,
        reactions,
      },
      200,
      { "Cache-Control": "private, no-store" }
    );
  }

  // -------------------------------------------------------------------------
  // Main Router & Scheduled TTL Pruning
  // -------------------------------------------------------------------------

  return {
    _lru: avatarLRU,

    async fetch(request, env, ctx) {
      const url = new URL(request.url);
      const method = request.method.toUpperCase();
      const pathname = url.pathname;

      if (method === "GET" && pathname === "/health") {
        return handleHealth();
      }

      if (pathname === "/profile/avatar") {
        if (method === "PUT") {
          return handlePutProfileAvatar(request, env, ctx);
        }
        if (method === "DELETE") {
          return handleDeleteProfileAvatar(request, env, ctx);
        }
        return jsonResponse({ ok: false, error: "method_not_allowed" }, 405);
      }

      const avatarGetMatch = /^\/profile\/avatar\/([^/]+)$/.exec(pathname);
      if (avatarGetMatch) {
        if (method === "GET") {
          let targetUserId;
          try {
            targetUserId = decodeURIComponent(avatarGetMatch[1]);
          } catch {
            return jsonResponse({ ok: false, error: "invalid_user_id" }, 400);
          }
          return handleGetProfileAvatar(request, env, ctx, targetUserId);
        }
        return jsonResponse({ ok: false, error: "method_not_allowed" }, 405);
      }

      const reactionsMatch = /^\/peers\/([^/]+)\/reactions(?:\/([^/]+))?$/.exec(pathname);
      if (reactionsMatch) {
        let peerId;
        let urlTargetDay = null;
        try {
          peerId = decodeURIComponent(reactionsMatch[1]);
          if (reactionsMatch[2]) {
            urlTargetDay = decodeURIComponent(reactionsMatch[2]);
          }
        } catch {
          return jsonResponse({ ok: false, error: "invalid_peer_id" }, 400);
        }
        if (method === "PUT") {
          return handlePutPeerReaction(request, env, peerId, urlTargetDay);
        }
        if (method === "GET" && !urlTargetDay) {
          return handleGetPeerReactions(request, env, peerId);
        }
        return jsonResponse({ ok: false, error: "method_not_allowed" }, 405);
      }

      return jsonResponse({ ok: false, error: "not_found" }, 404);
    },

    async scheduled(_event, env, _ctx) {
      const nowSec = nowFn();
      await env.DB.batch([
        env.DB.prepare("DELETE FROM auth_nonces WHERE expires_at < ?1").bind(nowSec),
        env.DB.prepare("DELETE FROM envelopes WHERE expires_at < ?1").bind(nowSec),
        env.DB
          .prepare(
            "UPDATE guest_slots SET migration_cert = NULL WHERE status = 'migrated' AND grace_expires_at IS NOT NULL AND grace_expires_at < ?1"
          )
          .bind(nowSec),
      ]);
    },
  };
}

const defaultWorker = createWorker();
export default defaultWorker;
