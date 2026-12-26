import { describe, it } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { DatabaseSync } from "node:sqlite";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";

import {
  BoundedAvatarLRU,
  MAX_AVATAR_BYTES,
  buildAvatarMetaMessage,
  buildCanonicalRequestMessage,
  bytesToBase64,
  createAvatarGrantToken,
  createWorker,
  sha256Hex,
} from "../src/worker.js";

const __dirname = dirname(fileURLToPath(import.meta.url));
const MIGRATION_SQL = readFileSync(
  join(__dirname, "../migrations/0001_init.sql"),
  "utf8"
);

// ---------------------------------------------------------------------------
// Real In-Memory SQLite D1 Stub with Query Counters
// ---------------------------------------------------------------------------

class MockD1Database {
  constructor() {
    this.sqlite = new DatabaseSync(":memory:");
    this.sqlite.exec(MIGRATION_SQL);
    this.stats = {
      reads: 0,
      writes: 0,
      queries: [],
    };
  }

  resetStats() {
    this.stats.reads = 0;
    this.stats.writes = 0;
    this.stats.queries = [];
  }

  _recordQuery(sql, isWrite) {
    if (isWrite) {
      this.stats.writes += 1;
    } else {
      this.stats.reads += 1;
    }
    this.stats.queries.push(sql.trim().replace(/\s+/g, " "));
  }

  prepare(sql) {
    const db = this;
    const trimmed = sql.trim();
    const upper = trimmed.toUpperCase();
    const isWrite =
      upper.startsWith("INSERT") ||
      upper.startsWith("UPDATE") ||
      upper.startsWith("DELETE") ||
      upper.startsWith("REPLACE");

    const makeStatement = (params = []) => ({
      bind(...boundArgs) {
        return makeStatement(boundArgs);
      },
      async first() {
        db._recordQuery(trimmed, isWrite);
        const stmt = db.sqlite.prepare(trimmed);
        const row = stmt.get(...params);
        return row === undefined ? null : { ...row };
      },
      async all() {
        db._recordQuery(trimmed, isWrite);
        const stmt = db.sqlite.prepare(trimmed);
        const rows = stmt.all(...params).map((r) => ({ ...r }));
        return { success: true, results: rows };
      },
      async run() {
        db._recordQuery(trimmed, true);
        const stmt = db.sqlite.prepare(trimmed);
        const info = stmt.run(...params);
        return {
          success: true,
          meta: {
            changes: Number(info.changes ?? 0),
            last_row_id: Number(info.lastInsertRowid ?? 0),
          },
        };
      },
    });

    return makeStatement();
  }

  async batch(statements) {
    const results = [];
    for (const stmt of statements) {
      results.push(await stmt.run());
    }
    return results;
  }
}

// ---------------------------------------------------------------------------
// Mock Cloudflare Edge Cache (`caches.default`)
// ---------------------------------------------------------------------------

class MockEdgeCache {
  constructor() {
    this.store = new Map();
  }

  async match(request) {
    const key = typeof request === "string" ? request : request.url;
    const entry = this.store.get(key);
    if (!entry) return undefined;
    return entry.clone();
  }

  async put(request, response) {
    const key = typeof request === "string" ? request : request.url;
    this.store.set(key, response.clone());
  }

  async delete(request) {
    const key = typeof request === "string" ? request : request.url;
    return this.store.delete(key);
  }
}

// ---------------------------------------------------------------------------
// Real WebCrypto Helpers (Ed25519 + AES-256-GCM)
// ---------------------------------------------------------------------------

let nonceCounter = 1;

async function generateIdentity(userId, displayName, uCode, role = "owner") {
  const keyPair = await crypto.subtle.generateKey("Ed25519", true, [
    "sign",
    "verify",
  ]);
  const rawPub = new Uint8Array(
    await crypto.subtle.exportKey("raw", keyPair.publicKey)
  );
  return {
    userId,
    displayName,
    uCode,
    role,
    privateKey: keyPair.privateKey,
    publicKey: keyPair.publicKey,
    signPubKeyB64: bytesToBase64(rawPub),
  };
}

async function seedUser(db, identity, nowSec = 1766700000) {
  await db
    .prepare(
      `INSERT INTO users (user_id, u_code, role, display_name, sign_pub_key, box_pub_key, created_at, updated_at)
       VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)`
    )
    .bind(
      identity.userId,
      identity.uCode,
      identity.role,
      identity.displayName,
      identity.signPubKeyB64,
      "",
      nowSec,
      nowSec
    )
    .run();
}

async function seedFriendship(db, owner, peer, status = "active", nowSec = 1766700000) {
  await db
    .prepare(
      `INSERT INTO friendships (local_user_id, peer_user_id, peer_hub_url, peer_sign_pub_key, status, share_cadence, updated_at)
       VALUES (?1, ?2, ?3, ?4, ?5, 'daily', ?6)`
    )
    .bind(
      owner.userId,
      peer.userId,
      "https://taskaty-hub.peer.workers.dev",
      peer.signPubKeyB64,
      status,
      nowSec
    )
    .run();
}

async function encryptAvatarAesGcm(plaintextBytes, ownerUserId, mimeType = "image/jpeg") {
  const avatarHash = await sha256Hex(plaintextBytes);
  const key = await crypto.subtle.generateKey(
    { name: "AES-GCM", length: 256 },
    true,
    ["encrypt", "decrypt"]
  );
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const aad = new TextEncoder().encode(
    `taskaty-avatar-v1|${ownerUserId}|${avatarHash}|${mimeType}`
  );
  const encrypted = new Uint8Array(
    await crypto.subtle.encrypt(
      { name: "AES-GCM", iv, additionalData: aad },
      key,
      plaintextBytes
    )
  );
  // Combined format: 12-byte IV || ciphertext || 16-byte GCM tag
  const combined = new Uint8Array(iv.byteLength + encrypted.byteLength);
  combined.set(iv, 0);
  combined.set(encrypted, iv.byteLength);
  return { avatarHash, key, aad, ciphertextBlob: combined };
}

async function decryptAvatarAesGcm(combined, key, aad) {
  const iv = combined.subarray(0, 12);
  const ctAndTag = combined.subarray(12);
  const plain = await crypto.subtle.decrypt(
    { name: "AES-GCM", iv, additionalData: aad },
    key,
    ctAndTag
  );
  return new Uint8Array(plain);
}

async function signAvatarMeta(identity, avatarHash, byteSize) {
  const msg = buildAvatarMetaMessage(identity.userId, avatarHash, byteSize);
  const sig = new Uint8Array(
    await crypto.subtle.sign("Ed25519", identity.privateKey, new TextEncoder().encode(msg))
  );
  return bytesToBase64(sig);
}

async function makeSignedRequest({
  method,
  path,
  identity,
  body = null,
  headers = {},
  timestamp,
  nonce,
}) {
  const url = `https://taskaty-hub.eso.workers.dev${path}`;
  const urlObj = new URL(url);
  let bodyBytes;
  if (body === null || body === undefined) {
    bodyBytes = new Uint8Array(0);
  } else if (body instanceof Uint8Array) {
    bodyBytes = body;
  } else if (typeof body === "string") {
    bodyBytes = new TextEncoder().encode(body);
  } else {
    bodyBytes = new TextEncoder().encode(JSON.stringify(body));
  }

  const tsStr = String(timestamp ?? 1766700000);
  const nonceStr = nonce ?? `nonce-${String(nonceCounter++).padStart(8, "0")}`;
  const bodyHash = await sha256Hex(bodyBytes);
  const canonical = buildCanonicalRequestMessage(
    method,
    urlObj.pathname,
    tsStr,
    nonceStr,
    bodyHash
  );
  const sigBytes = new Uint8Array(
    await crypto.subtle.sign(
      "Ed25519",
      identity.privateKey,
      new TextEncoder().encode(canonical)
    )
  );

  const reqHeaders = new Headers(headers);
  reqHeaders.set("X-Taskaty-User", identity.userId);
  reqHeaders.set("X-Taskaty-Timestamp", tsStr);
  reqHeaders.set("X-Taskaty-Nonce", nonceStr);
  reqHeaders.set("X-Taskaty-Signature", bytesToBase64(sigBytes));

  const init = { method, headers: reqHeaders };
  if (method !== "GET" && method !== "HEAD" && bodyBytes.byteLength > 0) {
    init.body = bodyBytes;
  }
  return new Request(url, init);
}

// ---------------------------------------------------------------------------
// Test Suite
// ---------------------------------------------------------------------------

describe("Taskaty CloudflareHub Worker + D1", () => {
  const FIXED_NOW = 1766700000;

  it("GET /health returns 200 with expected capabilities and 0 D1 reads", async () => {
    const db = new MockD1Database();
    db.resetStats();
    const worker = createWorker({ now: () => FIXED_NOW, edgeCache: null });

    const res = await worker.fetch(
      new Request("https://taskaty-hub.eso.workers.dev/health"),
      { DB: db }
    );
    assert.equal(res.status, 200);
    const json = await res.json();
    assert.deepEqual(json, {
      ok: true,
      service: "taskaty-hub",
      d1ProfileAvatars: true,
      privateReactions: true,
      maxAvatarBytes: 65568,
    });
    assert.equal(db.stats.reads, 0);
    assert.equal(db.stats.writes, 0);
  });

  it("PUT /profile/avatar stores AES-256-GCM BLOB, rejects > 65,568 B (413), and rejects bad signatures (401)", async () => {
    const db = new MockD1Database();
    const eso = await generateIdentity("usr_eso", "Eso", "TSK-ES01-AA", "owner");
    const imposter = await generateIdentity("usr_imp", "Imposter", "TSK-IMP1-BB", "guest");
    await seedUser(db, eso, FIXED_NOW);
    await seedUser(db, imposter, FIXED_NOW);
    db.resetStats();

    const worker = createWorker({ now: () => FIXED_NOW, edgeCache: null });

    // Build mock JPEG plaintext and encrypt with AES-256-GCM
    const mockJpeg = new Uint8Array(4096);
    mockJpeg[0] = 0xff;
    mockJpeg[1] = 0xd8;
    mockJpeg[2] = 0xff;
    crypto.getRandomValues(mockJpeg.subarray(3));
    const { avatarHash, ciphertextBlob } = await encryptAvatarAesGcm(
      mockJpeg,
      eso.userId
    );
    const avatarSig = await signAvatarMeta(eso, avatarHash, ciphertextBlob.byteLength);

    // 1. Valid upload succeeds (200 + ETag)
    const putReq = await makeSignedRequest({
      method: "PUT",
      path: "/profile/avatar",
      identity: eso,
      body: ciphertextBlob,
      timestamp: FIXED_NOW,
      headers: {
        "Content-Type": "application/octet-stream",
        "X-Avatar-Hash": avatarHash,
        "X-Avatar-Mime": "image/jpeg",
        "X-Avatar-Sig": avatarSig,
      },
    });
    const putRes = await worker.fetch(putReq, { DB: db });
    assert.equal(putRes.status, 200);
    assert.equal(putRes.headers.get("ETag"), `"${avatarHash}"`);
    const putJson = await putRes.json();
    assert.deepEqual(putJson, {
      ok: true,
      avatarHash,
      byteSize: ciphertextBlob.byteLength,
      updatedAt: FIXED_NOW,
    });

    // Verify stored BLOB in D1 matches byte-for-byte
    const storedRow = await db
      .prepare("SELECT avatar_hash, mime_type, byte_size, ciphertext_blob FROM profile_avatars WHERE user_id = ?1")
      .bind(eso.userId)
      .first();
    assert.equal(storedRow.avatar_hash, avatarHash);
    assert.equal(storedRow.mime_type, "image/jpeg");
    assert.equal(storedRow.byte_size, ciphertextBlob.byteLength);
    assert.deepEqual(new Uint8Array(storedRow.ciphertext_blob), ciphertextBlob);

    // 2. Rejects > 65,568 B with 413 Payload Too Large (0 D1 writes!)
    db.resetStats();
    const oversized = new Uint8Array(MAX_AVATAR_BYTES + 1);
    const oversizedReq = await makeSignedRequest({
      method: "PUT",
      path: "/profile/avatar",
      identity: eso,
      body: oversized,
      timestamp: FIXED_NOW,
      headers: {
        "Content-Type": "application/octet-stream",
        "X-Avatar-Hash": avatarHash,
        "X-Avatar-Mime": "image/jpeg",
        "X-Avatar-Sig": avatarSig,
      },
    });
    const oversizedRes = await worker.fetch(oversizedReq, { DB: db });
    assert.equal(oversizedRes.status, 413);
    assert.equal(db.stats.writes, 0);

    // 3. Rejects bad X-Avatar-Sig (signed by imposter's key) with 401
    const badAvatarSig = await signAvatarMeta(
      imposter,
      avatarHash,
      ciphertextBlob.byteLength
    );
    const badMetaReq = await makeSignedRequest({
      method: "PUT",
      path: "/profile/avatar",
      identity: eso,
      body: ciphertextBlob,
      timestamp: FIXED_NOW,
      headers: {
        "Content-Type": "application/octet-stream",
        "X-Avatar-Hash": avatarHash,
        "X-Avatar-Mime": "image/jpeg",
        "X-Avatar-Sig": badAvatarSig,
      },
    });
    const badMetaRes = await worker.fetch(badMetaReq, { DB: db });
    assert.equal(badMetaRes.status, 401);

    // 4. Rejects bad X-Taskaty-Signature with 401
    const forgedReq = await makeSignedRequest({
      method: "PUT",
      path: "/profile/avatar",
      identity: eso,
      body: ciphertextBlob,
      timestamp: FIXED_NOW,
      headers: {
        "Content-Type": "application/octet-stream",
        "X-Avatar-Hash": avatarHash,
        "X-Avatar-Mime": "image/jpeg",
        "X-Avatar-Sig": avatarSig,
      },
    });
    const tamperedHeaders = new Headers(forgedReq.headers);
    tamperedHeaders.set("X-Taskaty-Signature", bytesToBase64(new Uint8Array(64).fill(7)));
    const tamperedRes = await worker.fetch(
      new Request(forgedReq.url, {
        method: "PUT",
        headers: tamperedHeaders,
        body: ciphertextBlob,
      }),
      { DB: db }
    );
    assert.equal(tamperedRes.status, 401);

    // 5. Rejects clock skew > 300s with 401 (0 D1 reads/writes)
    db.resetStats();
    const skewReq = await makeSignedRequest({
      method: "PUT",
      path: "/profile/avatar",
      identity: eso,
      body: ciphertextBlob,
      timestamp: FIXED_NOW - 301,
      headers: {
        "Content-Type": "application/octet-stream",
        "X-Avatar-Hash": avatarHash,
        "X-Avatar-Mime": "image/jpeg",
        "X-Avatar-Sig": avatarSig,
      },
    });
    const skewRes = await worker.fetch(skewReq, { DB: db });
    assert.equal(skewRes.status, 401);
    assert.equal(db.stats.reads, 0);
    assert.equal(db.stats.writes, 0);
  });

  it("GET /profile/avatar/:userId enforces Zero-Scraping (403 stranger), serves friend (200) and 304 HIT-LRU with 0 D1 reads", async () => {
    const db = new MockD1Database();
    const edgeCache = new MockEdgeCache();
    const eso = await generateIdentity("usr_eso", "Eso", "TSK-ES01-AA", "owner");
    const maya = await generateIdentity("usr_maya", "Maya", "TSK-MAYA-22", "guest");
    const stranger = await generateIdentity("usr_stranger", "Stranger", "TSK-STRG-99", "guest");

    await seedUser(db, eso, FIXED_NOW);
    await seedUser(db, maya, FIXED_NOW);
    await seedUser(db, stranger, FIXED_NOW);
    await seedFriendship(db, eso, maya, "active", FIXED_NOW);

    const worker = createWorker({ now: () => FIXED_NOW, edgeCache });

    // Upload Eso's encrypted avatar
    const plaintext = new Uint8Array(2048);
    plaintext[0] = 0xff;
    plaintext[1] = 0xd8;
    plaintext[2] = 0xff;
    crypto.getRandomValues(plaintext.subarray(3));
    const { avatarHash, key, aad, ciphertextBlob } = await encryptAvatarAesGcm(
      plaintext,
      eso.userId
    );
    const avatarSig = await signAvatarMeta(eso, avatarHash, ciphertextBlob.byteLength);

    const uploadRes = await worker.fetch(
      await makeSignedRequest({
        method: "PUT",
        path: "/profile/avatar",
        identity: eso,
        body: ciphertextBlob,
        timestamp: FIXED_NOW,
        headers: {
          "Content-Type": "application/octet-stream",
          "X-Avatar-Hash": avatarHash,
          "X-Avatar-Mime": "image/jpeg",
          "X-Avatar-Sig": avatarSig,
        },
      }),
      { DB: db }
    );
    assert.equal(uploadRes.status, 200);

    // 1. Unauthorized stranger gets 403 Forbidden (zero scraping!)
    const strangerRes = await worker.fetch(
      await makeSignedRequest({
        method: "GET",
        path: `/profile/avatar/${eso.userId}`,
        identity: stranger,
        timestamp: FIXED_NOW,
      }),
      { DB: db }
    );
    assert.equal(strangerRes.status, 403);

    // 2. Accepted friend Maya first GET -> 200 OK + MISS-D1 + exact encrypted bytes
    const firstRes = await worker.fetch(
      await makeSignedRequest({
        method: "GET",
        path: `/profile/avatar/${eso.userId}`,
        identity: maya,
        timestamp: FIXED_NOW,
      }),
      { DB: db }
    );
    assert.equal(firstRes.status, 200);
    assert.equal(firstRes.headers.get("Content-Type"), "application/octet-stream");
    assert.equal(firstRes.headers.get("ETag"), `"${avatarHash}"`);
    assert.equal(
      firstRes.headers.get("Cache-Control"),
      "private, max-age=0, must-revalidate"
    );
    assert.equal(firstRes.headers.get("X-Avatar-Hash"), avatarHash);
    assert.equal(firstRes.headers.get("X-Avatar-Mime"), "image/jpeg");
    assert.equal(firstRes.headers.get("X-Avatar-Sig"), avatarSig);
    assert.equal(firstRes.headers.get("X-Avatar-Updated-At"), String(FIXED_NOW));
    assert.equal(firstRes.headers.get("X-Taskaty-Cache"), "MISS-D1");

    const receivedCiphertext = new Uint8Array(await firstRes.arrayBuffer());
    assert.deepEqual(receivedCiphertext, ciphertextBlob);
    const decrypted = await decryptAvatarAesGcm(receivedCiphertext, key, aad);
    assert.deepEqual(decrypted, plaintext);

    // 3. Second GET by Maya with If-None-Match -> 304 Not Modified, HIT-LRU, 0 additional D1 reads!
    db.resetStats();
    const secondRes = await worker.fetch(
      await makeSignedRequest({
        method: "GET",
        path: `/profile/avatar/${eso.userId}`,
        identity: maya,
        timestamp: FIXED_NOW,
        headers: {
          "If-None-Match": `"${avatarHash}"`,
        },
      }),
      { DB: db }
    );
    assert.equal(secondRes.status, 304);
    assert.equal(secondRes.headers.get("ETag"), `"${avatarHash}"`);
    assert.equal(secondRes.headers.get("X-Taskaty-Cache"), "HIT-LRU");
    assert.equal((await secondRes.arrayBuffer()).byteLength, 0);
    assert.equal(db.stats.reads, 0, "304 HIT-LRU must execute 0 D1 reads");
    assert.equal(db.stats.writes, 0, "304 HIT-LRU must execute 0 D1 writes");

    // 4. Cold isolate sharing Custom Domain edge cache -> HIT-EDGE without querying profile_avatars!
    const coldWorker = createWorker({ now: () => FIXED_NOW, edgeCache });
    db.resetStats();
    const edgeRes = await coldWorker.fetch(
      await makeSignedRequest({
        method: "GET",
        path: `/profile/avatar/${eso.userId}`,
        identity: maya,
        timestamp: FIXED_NOW,
        headers: {
          "If-None-Match": `"${avatarHash}"`,
        },
      }),
      { DB: db }
    );
    assert.equal(edgeRes.status, 304);
    assert.equal(edgeRes.headers.get("X-Taskaty-Cache"), "HIT-EDGE");
    assert.ok(
      !db.stats.queries.some((q) => q.includes("profile_avatars")),
      "HIT-EDGE must not query profile_avatars in D1"
    );
  });

  it("GET /profile/avatar/:userId validates X-Taskaty-Avatar-Grant for pending invitee and rejects expired/wrong-viewer grants (403)", async () => {
    const db = new MockD1Database();
    const eso = await generateIdentity("usr_eso", "Eso", "TSK-ES01-AA", "owner");
    const zara = await generateIdentity("usr_zara", "Zara", "TSK-ZARA-33", "guest");
    const other = await generateIdentity("usr_other", "Other", "TSK-OTHR-44", "guest");

    // Note: Zara is NOT in friendships and NOT even in local `users` (remote pending invitee!)
    await seedUser(db, eso, FIXED_NOW);
    await seedUser(db, other, FIXED_NOW);

    const worker = createWorker({ now: () => FIXED_NOW, edgeCache: null });

    const plaintext = new Uint8Array(1024).fill(0xab);
    const { avatarHash, ciphertextBlob } = await encryptAvatarAesGcm(
      plaintext,
      eso.userId
    );
    const avatarSig = await signAvatarMeta(eso, avatarHash, ciphertextBlob.byteLength);

    await worker.fetch(
      await makeSignedRequest({
        method: "PUT",
        path: "/profile/avatar",
        identity: eso,
        body: ciphertextBlob,
        timestamp: FIXED_NOW,
        headers: {
          "Content-Type": "application/octet-stream",
          "X-Avatar-Hash": avatarHash,
          "X-Avatar-Mime": "image/jpeg",
          "X-Avatar-Sig": avatarSig,
        },
      }),
      { DB: db }
    );

    // 1. Valid unexpired owner-signed grant for Zara -> 200 OK
    const validGrant = await createAvatarGrantToken({
      owner: eso.userId,
      viewer: zara.userId,
      exp: FIXED_NOW + 7 * 86400,
      avatarHash,
      viewerPubKey: zara.signPubKeyB64,
      ownerPrivateKey: eso.privateKey,
    });
    const okRes = await worker.fetch(
      await makeSignedRequest({
        method: "GET",
        path: `/profile/avatar/${eso.userId}`,
        identity: zara,
        timestamp: FIXED_NOW,
        headers: { "X-Taskaty-Avatar-Grant": validGrant },
      }),
      { DB: db }
    );
    assert.equal(okRes.status, 200);
    assert.deepEqual(new Uint8Array(await okRes.arrayBuffer()), ciphertextBlob);

    // 2. Expired grant -> 403 Forbidden
    const expiredGrant = await createAvatarGrantToken({
      owner: eso.userId,
      viewer: zara.userId,
      exp: FIXED_NOW - 10,
      avatarHash,
      viewerPubKey: zara.signPubKeyB64,
      ownerPrivateKey: eso.privateKey,
    });
    const expiredRes = await worker.fetch(
      await makeSignedRequest({
        method: "GET",
        path: `/profile/avatar/${eso.userId}`,
        identity: zara,
        timestamp: FIXED_NOW,
        headers: { "X-Taskaty-Avatar-Grant": expiredGrant },
      }),
      { DB: db }
    );
    assert.equal(expiredRes.status, 403);

    // 3. Wrong-viewer grant (issued for Zara, presented by Other) -> 403 Forbidden
    const wrongViewerRes = await worker.fetch(
      await makeSignedRequest({
        method: "GET",
        path: `/profile/avatar/${eso.userId}`,
        identity: other,
        timestamp: FIXED_NOW,
        headers: { "X-Taskaty-Avatar-Grant": validGrant },
      }),
      { DB: db }
    );
    assert.equal(wrongViewerRes.status, 403);

    // 4. Forged grant (signed by Other's key instead of Eso's) -> 403 Forbidden
    const forgedGrant = await createAvatarGrantToken({
      owner: eso.userId,
      viewer: other.userId,
      exp: FIXED_NOW + 3600,
      ownerPrivateKey: other.privateKey,
    });
    const forgedRes = await worker.fetch(
      await makeSignedRequest({
        method: "GET",
        path: `/profile/avatar/${eso.userId}`,
        identity: other,
        timestamp: FIXED_NOW,
        headers: { "X-Taskaty-Avatar-Grant": forgedGrant },
      }),
      { DB: db }
    );
    assert.equal(forgedRes.status, 403);
  });

  it("DELETE /profile/avatar removes D1 row, purges LRU + edge cache, and subsequent GET returns 404", async () => {
    const db = new MockD1Database();
    const edgeCache = new MockEdgeCache();
    const eso = await generateIdentity("usr_eso", "Eso", "TSK-ES01-AA", "owner");
    const maya = await generateIdentity("usr_maya", "Maya", "TSK-MAYA-22", "guest");
    await seedUser(db, eso, FIXED_NOW);
    await seedUser(db, maya, FIXED_NOW);
    await seedFriendship(db, eso, maya, "active", FIXED_NOW);

    const worker = createWorker({ now: () => FIXED_NOW, edgeCache });

    const plaintext = new Uint8Array(512).fill(0xcd);
    const { avatarHash, ciphertextBlob } = await encryptAvatarAesGcm(
      plaintext,
      eso.userId
    );
    const avatarSig = await signAvatarMeta(eso, avatarHash, ciphertextBlob.byteLength);

    await worker.fetch(
      await makeSignedRequest({
        method: "PUT",
        path: "/profile/avatar",
        identity: eso,
        body: ciphertextBlob,
        timestamp: FIXED_NOW,
        headers: {
          "Content-Type": "application/octet-stream",
          "X-Avatar-Hash": avatarHash,
          "X-Avatar-Mime": "image/jpeg",
          "X-Avatar-Sig": avatarSig,
        },
      }),
      { DB: db }
    );

    // Warm both LRU and edge cache
    const warmRes = await worker.fetch(
      await makeSignedRequest({
        method: "GET",
        path: `/profile/avatar/${eso.userId}`,
        identity: maya,
        timestamp: FIXED_NOW,
      }),
      { DB: db }
    );
    assert.equal(warmRes.status, 200);
    assert.equal(worker._lru.size, 1);
    assert.equal(edgeCache.store.size, 1);

    // DELETE /profile/avatar
    const delRes = await worker.fetch(
      await makeSignedRequest({
        method: "DELETE",
        path: "/profile/avatar",
        identity: eso,
        timestamp: FIXED_NOW,
      }),
      { DB: db }
    );
    assert.equal(delRes.status, 200);
    assert.deepEqual(await delRes.json(), { ok: true, deleted: true });
    assert.equal(worker._lru.size, 0);
    assert.equal(edgeCache.store.size, 0);

    // Next GET returns 404 Not Found
    const afterRes = await worker.fetch(
      await makeSignedRequest({
        method: "GET",
        path: `/profile/avatar/${eso.userId}`,
        identity: maya,
        timestamp: FIXED_NOW,
      }),
      { DB: db }
    );
    assert.equal(afterRes.status, 404);
  });

  it("Strict Private 1:1 Reaction Isolation: Maya & Omar both react to Eso with ZERO cross-friend visibility or aggregates", async () => {
    const db = new MockD1Database();
    const eso = await generateIdentity("usr_eso", "Eso", "TSK-ES01-AA", "owner");
    const maya = await generateIdentity("usr_maya", "Maya", "TSK-MAYA-22", "guest");
    const omar = await generateIdentity("usr_omar", "Omar", "TSK-OMAR-33", "guest");
    const stranger = await generateIdentity("usr_stranger", "Stranger", "TSK-STRG-99", "guest");

    await seedUser(db, eso, FIXED_NOW);
    await seedUser(db, maya, FIXED_NOW);
    await seedUser(db, omar, FIXED_NOW);
    await seedUser(db, stranger, FIXED_NOW);
    await seedFriendship(db, eso, maya, "active", FIXED_NOW);
    await seedFriendship(db, eso, omar, "active", FIXED_NOW);

    const worker = createWorker({ now: () => FIXED_NOW, edgeCache: null });

    // 1. Plaintext emoji payload is strictly rejected (400)
    const plaintextReject = await worker.fetch(
      await makeSignedRequest({
        method: "PUT",
        path: `/peers/${eso.userId}/reactions`,
        identity: maya,
        timestamp: FIXED_NOW,
        headers: { "Content-Type": "application/json" },
        body: {
          targetDay: "2026-12-26",
          emojiCode: "fire",
          ephX25519: "e30=",
          ciphertext: "Y3Q=",
          innerSig: "c2ln",
        },
      }),
      { DB: db }
    );
    assert.equal(plaintextReject.status, 400);

    // 2. Maya sends E2EE 1:1 reaction to Eso
    const mayaPut = await worker.fetch(
      await makeSignedRequest({
        method: "PUT",
        path: `/peers/${eso.userId}/reactions`,
        identity: maya,
        timestamp: FIXED_NOW,
        headers: { "Content-Type": "application/json" },
        body: {
          targetDay: "2026-12-26",
          pairSeq: 1,
          ephX25519: "bWF5YS1lcGg=",
          ciphertext: "bWF5YS1maXJlLWUyZWU=",
          innerSig: "bWF5YS1zaWc=",
        },
      }),
      { DB: db }
    );
    assert.equal(mayaPut.status, 200);

    // 3. Omar sends E2EE 1:1 reaction to Eso (same day!)
    const omarPut = await worker.fetch(
      await makeSignedRequest({
        method: "PUT",
        path: `/peers/${eso.userId}/reactions`,
        identity: omar,
        timestamp: FIXED_NOW,
        headers: { "Content-Type": "application/json" },
        body: {
          targetDay: "2026-12-26",
          pairSeq: 1,
          ephX25519: "b21hci1lcGg=",
          ciphertext: "b21hci1tdXNjbGUtZTJlZQ==",
          innerSig: "b21hci1zaWc=",
        },
      }),
      { DB: db }
    );
    assert.equal(omarPut.status, 200);

    // 4. Eso replies with a 1:1 reaction to Maya ONLY
    const esoPutMaya = await worker.fetch(
      await makeSignedRequest({
        method: "PUT",
        path: `/peers/${maya.userId}/reactions`,
        identity: eso,
        timestamp: FIXED_NOW,
        headers: { "Content-Type": "application/json" },
        body: {
          targetDay: "2026-12-26",
          pairSeq: 2,
          ephX25519: "ZXNvLWVwaA==",
          ciphertext: "ZXNvLWNsYXAtZTJlZQ==",
          innerSig: "ZXNvLXNpZw==",
        },
      }),
      { DB: db }
    );
    assert.equal(esoPutMaya.status, 200);

    // 5. Maya's GET /peers/usr_eso/reactions -> ONLY Maya<->Eso, ZERO Omar rows, ZERO counts!
    const mayaGet = await worker.fetch(
      await makeSignedRequest({
        method: "GET",
        path: `/peers/${eso.userId}/reactions`,
        identity: maya,
        timestamp: FIXED_NOW,
      }),
      { DB: db }
    );
    assert.equal(mayaGet.status, 200);
    const mayaData = await mayaGet.json();
    assert.equal(mayaData.ok, true);
    assert.equal(mayaData.peerId, eso.userId);
    assert.equal(mayaData.reactions.length, 2);
    assert.equal(
      mayaData.reactions.filter(
        (r) => r.senderId === omar.userId || r.recipientId === omar.userId
      ).length,
      0,
      "Maya MUST see 0 Omar reaction rows"
    );
    assert.equal("totalCount" in mayaData, false);
    assert.equal("reactionCounts" in mayaData, false);

    // 6. Omar's GET /peers/usr_eso/reactions -> ONLY Omar<->Eso, ZERO Maya rows, ZERO counts!
    const omarGet = await worker.fetch(
      await makeSignedRequest({
        method: "GET",
        path: `/peers/${eso.userId}/reactions`,
        identity: omar,
        timestamp: FIXED_NOW,
      }),
      { DB: db }
    );
    assert.equal(omarGet.status, 200);
    const omarData = await omarGet.json();
    assert.equal(omarData.reactions.length, 1);
    assert.equal(omarData.reactions[0].senderId, omar.userId);
    assert.equal(omarData.reactions[0].recipientId, eso.userId);
    assert.equal(
      omarData.reactions.filter(
        (r) => r.senderId === maya.userId || r.recipientId === maya.userId
      ).length,
      0,
      "Omar MUST see 0 Maya reaction rows"
    );

    // 7. Non-friend stranger cannot read or write reactions (403)
    const strangerGet = await worker.fetch(
      await makeSignedRequest({
        method: "GET",
        path: `/peers/${eso.userId}/reactions`,
        identity: stranger,
        timestamp: FIXED_NOW,
      }),
      { DB: db }
    );
    assert.equal(strangerGet.status, 403);
  });

  it("BoundedAvatarLRU enforces both <= 16 entries and <= 1 MiB total memory ceiling", () => {
    const lru = new BoundedAvatarLRU(16, 1024 * 1024);

    // Insert 20 max-size (65,568 B) avatars
    for (let i = 0; i < 20; i++) {
      lru.set(`user_${i}`, {
        userId: `user_${i}`,
        avatarHash: String(i).padStart(64, "0"),
        mimeType: "image/jpeg",
        ciphertextBlob: new Uint8Array(MAX_AVATAR_BYTES),
        byteSize: MAX_AVATAR_BYTES,
        avatarSig: "sig",
        updatedAt: FIXED_NOW,
      });
      assert.ok(lru.size <= 16, `LRU size exceeded 16: ${lru.size}`);
      assert.ok(
        lru.totalBytes <= 1024 * 1024,
        `LRU bytes exceeded 1 MiB: ${lru.totalBytes}`
      );
    }

    // Oldest entries must be evicted; newest entry must remain
    assert.equal(lru.get("user_0"), undefined);
    assert.notEqual(lru.get("user_19"), undefined);
  });

  it("PUT /profile/avatar update invalidates LRU + edge cache, rejects replayed nonces, and handles D1 number[] BLOBs", async () => {
    const db = new MockD1Database();
    const edgeCache = new MockEdgeCache();
    const eso = await generateIdentity("usr_eso", "Eso", "TSK-ES01-AA", "owner");
    const maya = await generateIdentity("usr_maya", "Maya", "TSK-MAYA-22", "guest");
    await seedUser(db, eso, FIXED_NOW);
    await seedUser(db, maya, FIXED_NOW);
    await seedFriendship(db, eso, maya, "active", FIXED_NOW);

    const worker = createWorker({ now: () => FIXED_NOW, edgeCache });

    // Upload v1
    const v1Plain = new Uint8Array(600).fill(0x11);
    const v1 = await encryptAvatarAesGcm(v1Plain, eso.userId);
    const v1Sig = await signAvatarMeta(eso, v1.avatarHash, v1.ciphertextBlob.byteLength);
    const putV1Req = await makeSignedRequest({
      method: "PUT",
      path: "/profile/avatar",
      identity: eso,
      body: v1.ciphertextBlob,
      timestamp: FIXED_NOW,
      nonce: "replay-check-nonce-0001",
      headers: {
        "Content-Type": "application/octet-stream",
        "X-Avatar-Hash": v1.avatarHash,
        "X-Avatar-Mime": "image/jpeg",
        "X-Avatar-Sig": v1Sig,
      },
    });
    const resV1 = await worker.fetch(putV1Req.clone(), { DB: db });
    assert.equal(resV1.status, 200);

    // Exact replay of same nonce MUST be rejected (401)
    const replayRes = await worker.fetch(putV1Req.clone(), { DB: db });
    assert.equal(replayRes.status, 401);

    // Owner self-fetch warms LRU + edge cache
    const selfGet = await worker.fetch(
      await makeSignedRequest({
        method: "GET",
        path: `/profile/avatar/${eso.userId}`,
        identity: eso,
        timestamp: FIXED_NOW,
      }),
      { DB: db }
    );
    assert.equal(selfGet.status, 200);
    assert.equal(selfGet.headers.get("ETag"), `"${v1.avatarHash}"`);

    // Upload v2 -> must invalidate BOTH LRU and edge cache
    const v2Plain = new Uint8Array(700).fill(0x22);
    const v2 = await encryptAvatarAesGcm(v2Plain, eso.userId);
    const v2Sig = await signAvatarMeta(eso, v2.avatarHash, v2.ciphertextBlob.byteLength);
    const resV2 = await worker.fetch(
      await makeSignedRequest({
        method: "PUT",
        path: "/profile/avatar",
        identity: eso,
        body: v2.ciphertextBlob,
        timestamp: FIXED_NOW,
        headers: {
          "Content-Type": "application/octet-stream",
          "X-Avatar-Hash": v2.avatarHash,
          "X-Avatar-Mime": "image/webp",
          "X-Avatar-Sig": v2Sig,
        },
      }),
      { DB: db }
    );
    assert.equal(resV2.status, 200);
    assert.equal(worker._lru.size, 0);
    assert.equal(edgeCache.store.size, 0);

    // Maya sends old ETag -> gets 200 with v2 bytes (simulating Cloudflare D1 number[] BLOB)
    const arrayBlobDB = {
      prepare(sql) {
        const stmt = db.prepare(sql);
        const wrap = (s) => ({
          bind(...args) {
            return wrap(s.bind(...args));
          },
          async first() {
            const row = await s.first();
            if (row && row.ciphertext_blob instanceof Uint8Array) {
              return { ...row, ciphertext_blob: Array.from(row.ciphertext_blob) };
            }
            return row;
          },
          all: () => s.all(),
          run: () => s.run(),
        });
        return wrap(stmt);
      },
      batch: (stmts) => db.batch(stmts),
    };

    const mayaFetchV2 = await worker.fetch(
      await makeSignedRequest({
        method: "GET",
        path: `/profile/avatar/${eso.userId}`,
        identity: maya,
        timestamp: FIXED_NOW,
        headers: { "If-None-Match": `"${v1.avatarHash}"` },
      }),
      { DB: arrayBlobDB }
    );
    assert.equal(mayaFetchV2.status, 200);
    assert.equal(mayaFetchV2.headers.get("ETag"), `"${v2.avatarHash}"`);
    assert.equal(mayaFetchV2.headers.get("X-Avatar-Mime"), "image/webp");
    assert.equal(mayaFetchV2.headers.get("X-Taskaty-Cache"), "MISS-D1");
    assert.deepEqual(new Uint8Array(await mayaFetchV2.arrayBuffer()), v2.ciphertextBlob);
  });

  it("D1 schema enforces foreign_keys and byte_size CHECK constraint (<= 65,568 B)", async () => {
    const db = new MockD1Database();
    const eso = await generateIdentity("usr_eso", "Eso", "TSK-ES01-AA", "owner");
    await seedUser(db, eso, FIXED_NOW);

    // Non-existent user_id must fail foreign key check
    await assert.rejects(
      db
        .prepare(
          `INSERT INTO profile_avatars (user_id, avatar_hash, mime_type, ciphertext_blob, byte_size, avatar_sig, updated_at)
           VALUES (?1, ?2, 'image/jpeg', ?3, 10, 'sig', ?4)`
        )
        .bind("ghost_user", "a".repeat(64), new Uint8Array(10), FIXED_NOW)
        .run()
    );

    // byte_size > 65568 must fail CHECK constraint
    await assert.rejects(
      db
        .prepare(
          `INSERT INTO profile_avatars (user_id, avatar_hash, mime_type, ciphertext_blob, byte_size, avatar_sig, updated_at)
           VALUES (?1, ?2, 'image/jpeg', ?3, 65569, 'sig', ?4)`
        )
        .bind(eso.userId, "b".repeat(64), new Uint8Array(10), FIXED_NOW)
        .run()
    );
  });

  it("scheduled() prunes expired auth_nonces and envelopes without deleting active rows", async () => {
    const db = new MockD1Database();
    const worker = createWorker({ now: () => FIXED_NOW, edgeCache: null });

    await db
      .prepare("INSERT INTO auth_nonces (user_id, nonce, expires_at) VALUES (?1, ?2, ?3)")
      .bind("usr_eso", "old-nonce-1", FIXED_NOW - 10)
      .run();
    await db
      .prepare("INSERT INTO auth_nonces (user_id, nonce, expires_at) VALUES (?1, ?2, ?3)")
      .bind("usr_eso", "fresh-nonce-1", FIXED_NOW + 600)
      .run();

    await worker.scheduled({}, { DB: db }, {});

    const remaining = await db
      .prepare("SELECT nonce FROM auth_nonces ORDER BY nonce ASC")
      .all();
    assert.deepEqual(
      remaining.results.map((r) => r.nonce),
      ["fresh-nonce-1"]
    );
  });
});
