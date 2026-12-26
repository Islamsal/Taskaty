# Taskaty — Zero-Cost Full Reinstall & New-Mac Sync/Backup/Restore Research Report

> **Status:** Live 2026 Architecture & Feasibility Research — Ready for Decision  
> **Author:** Eso  
> **Target App:** Taskaty (macOS 14+ native Swift / SwiftUI, English & Arabic localized, currently distributed as an ad-hoc signed, non-sandboxed `.app` bundle with zero `$99/yr` Apple Developer fee)  
> **Goal:** Guarantee **100% zero-loss data recovery** — across same-Mac reinstalls, full OS wipes, and brand-new Macs (plus future iOS/Windows clients) — at **$0 forever for Eso** and **$0 forever for every user**, with **zero-knowledge E2EE** and **effortless 1–3 click UX**.

---

## Executive Summary

Taskaty already isolates all local app state cleanly inside `~/Library/Application Support/Taskaty/` (never scattering data across `UserDefaults` or the `.app` bundle). However, local storage alone **cannot survive AppCleaner purges, OS wipes, stolen hardware, or moving to a new Mac**, and Taskaty's current **ad-hoc code signature (`codesign --sign -`)** introduces a subtle macOS Keychain `cdhash` breakage on every reinstalled update.

After auditing Taskaty's exact persistence layer and verifying **2025/2026 free-tier limits, credit-card gates, and OAuth security audit rules** across all five candidate architectures, two clear `$0 / $0` winners emerge — and they share a **single unified zero-knowledge encrypted vault engine (`TaskatyVault v1`)**:

1. **#1 Recommended Architecture — Hybrid "Unified Encrypted Vault" (Option 1 + Option 2 + Option 5):**
   - **Default for Every Mac User (Zero New Accounts, Zero `$99/yr` Fee):** **Option 1 — User-Selected iCloud Drive Folder** (`NSOpenPanel` + `NSFileCoordinator` + per-device encrypted delta files). Uses the user's free `5 GB` iCloud Drive (or any local Dropbox/OneDrive/Syncthing folder) with **zero CloudKit entitlements** and **zero OAuth verification**.
   - **Automatic Upgrade for Social & Cross-Platform Users (macOS + Future iOS/Windows):** **Option 2 — BYO-Cloudflare Encrypted Vault** running on the **exact same free Workers + D1 hub** already architected in `social-plan.md` (`5 GB` total / `500 MB` per DB, `5M` reads/day, `100k` writes/day, **no credit card required**). Lossless avatars (1–25 MB) are stored as encrypted `≤ 1 MB` D1 `BLOB` chunks — **explicitly avoiding Cloudflare R2**, which **still requires a credit card on file in 2026**.
   - **Always-Included Offline Escape Hatch:** **Option 5 — `.taskatyvault` Encrypted File** (1-click export / drag-and-drop restore using the exact same binary format).
2. **Why Key Alternatives Were Ranked Lower or Disqualified:**
   - **Google Drive (`drive.appdata` / `drive.file`):** Verified **Non-Sensitive** in 2026 Google docs — **exempt from paid annual CASA Tier 2 / Assurance Level 1 security audits** (`$540–$4,500+/yr` avoided) — making it a viable **Phase 2+ connector** for non-Apple users, though it still requires Brand Verification (`esodevelops.com` domain + Privacy Policy) to pass the 100-user Testing cap and carries future Google policy-reclassification risk.
   - **Microsoft OneDrive (`Files.ReadWrite.AppFolder`):** Free `5 GB` user quota, but multi-tenant apps show an **"Unverified Publisher"** warning unless Eso registers an organizational Entra ID tenant + **Microsoft AI Cloud Partner Program (MAICPP/MPN)** corporate identity (unavailable on personal Microsoft accounts).
   - **GitHub Private Repo (OAuth Device Flow):** `$0`, but classic OAuth `repo` scope demands over-privileged access to *all* private repos, Device Flow caps active tokens at 10 per user, binary avatars bloat Git history, and non-technical users do not have GitHub accounts.
   - **Apple CloudKit / iCloud App Containers:** Disqualified by the `$0` constraint — requires a **`$99/yr` Apple Developer Program** membership for Apple-signed provisioning profiles and `com.apple.developer.icloud-services` entitlements.

---

## 1. What ALREADY Survives a Simple Reinstall on the Same Mac vs. What Doesn't

Taskaty's build script (`Taskaty/Scripts/build_app.sh`) produces a **non-sandboxed**, **ad-hoc signed** bundle (`codesign --force --deep --sign - Taskaty.app`), and `PersistenceManager` + `AvatarStorageManager` store all user data inside `~/Library/Application Support/Taskaty/` (with zero `UserDefaults` / `@AppStorage` usage in `Sources/`).

### 1.1 Exact macOS Survival Matrix

| Asset / State | Exact On-Disk Location | Drag `Taskaty.app` → Trash & Redownload (Same Mac) | AppCleaner / CleanMyMac Uninstall | macOS Erase / Factory Reset | Brand-New Mac (No Migration Assistant) |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **`state.json`** (tasks, 400-day dashboard, predictions, friends list, `uCode`, all 15 settings) | `~/Library/Application Support/Taskaty/state.json` (`0700`/`0600`) | **Survives 100%** (macOS never touches `Application Support` when trashing `.app`) | **WIPED** | **WIPED** | **MISSING** |
| **Lossless Original Avatar** (byte-for-byte original raster image, ≤ 25 MB) | `~/Library/Application Support/Taskaty/Avatars/profile_avatar_<uuid>.<ext>` (`0600`) | **Survives 100%** | **WIPED** | **WIPED** | **MISSING** |
| **Corrupt State Forensic Backups** (up to 5) | `~/Library/Application Support/Taskaty/state.corrupt.*.json` | **Survives** | **WIPED** | **WIPED** | **MISSING** |
| **Custom Finder App Icon** (`Icon\r` resource fork written by `AppIconManager`) | Attached to `/Applications/Taskaty.app` bundle itself | **Lost on delete, auto-restored on first launch** because `settings.appIcon` survives in `state.json` | **Lost** | **Lost** | **Lost** |
| **Launch at Login Registration** (`SMAppService.mainApp`) | macOS Background Task Management DB (`BTM`) | **May unbind** if bundle path/signature changes; Taskaty should re-sync `SMAppService.mainApp` from `settings.launchAtLogin` on launch | **Removed** | **Removed** | **Not set** |
| **Future Social E2EE Keys** (Ed25519 + X25519 private keys from `social-plan.md`) | macOS `login.keychain-db` (`kSecClassGenericPassword`) | **EXISTS BUT BREAKS SILENTLY ON AD-HOC BUILDS!** *(See Critical Trap below)* | **Usually survives** (unless manually purged), **still hits ad-hoc ACL trap** | **WIPED** (unless iCloud Keychain enabled — which requires paid Apple Dev signing!) | **MISSING** |

### 1.2 Critical macOS Ad-Hoc Signing + Keychain Trap (`cdhash` Invalidation)

> [!WARNING]
> Because `Scripts/build_app.sh` currently signs `Taskaty.app` **ad-hoc (`codesign --sign -`)**, **every rebuilt or updated version of Taskaty has a brand-new cryptographic `cdhash`**.

1. **Legacy `login.keychain` ACL Lockout:** macOS binds legacy Keychain item ACLs to the creating binary's exact code-signing identity (`cdhash` for ad-hoc binaries). When a user drags `Taskaty v1.0` to Trash and installs `Taskaty v1.1` (ad-hoc signed), macOS treats `v1.1` as a **stranger app** and either pops repeated *"Taskaty wants to use your confidential information stored in login keychain"* password prompts or fails silent background reads.
2. **Data Protection Keychain Unavailable Without Paid Signing:** Apple's modern `kSecUseDataProtectionKeychain: true` (and `kSecAttrSynchronizable: true` iCloud Keychain sync) requires a valid Apple-signed provisioning profile with `keychain-access-groups` entitlements — unavailable on ad-hoc builds.
3. **TCC Folder Permission Reset:** Similarly, macOS Sequoia/Tahoe TCC grants (e.g., folder access) tied to an ad-hoc binary's `cdhash` can reset when the binary is replaced.
4. **Architectural Remedy:**
   - **Never rely on macOS Keychain as the sole unbacked copy of E2EE keys.** Always store the Ed25519 + X25519 identity bundle inside the user's **Zero-Knowledge Encrypted Vault** (Section 4) so even if Keychain ACLs break or the Mac is wiped, restoring from the Vault recovers the exact keys in 1 step.
   - For local/same-Mac seamless Keychain persistence across builds without paying `$99/yr`, Eso can optionally sign local personal builds with a persistent self-signed code-signing certificate — while keeping public ad-hoc builds resilient via Vault recovery (or, if Eso ever obtains a `$99/yr` Developer ID later, Keychain ACLs become permanently stable across all releases).

---

## 2. Complete Taskaty Sync Manifest (Exact Data & Size Budget)

Inspected directly from `Taskaty/Sources/TaskatyCore/Services/PersistenceManager.swift`, `AvatarStorageManager.swift`, `DashboardMetricsCalculator.swift`, `TaskPredictionEngine.swift`, and `Models/*.swift`.

### 2.1 Exact Persisted Data Inventory

| Category | Exact Swift Struct / Property | Exact Persisted Fields & Retention Caps | Typical User Size (JSON) | Power User Ceiling (400 Days) |
| :--- | :--- | :--- | :--- | :--- |
| **Root Metadata** | `PersistedState` (`state.json`) | `schemaVersion` (`1`), `lastSavedAt` (`Date`, Unix epoch seconds) | `< 0.1 KB` | `< 0.1 KB` |
| **Active Tasks & Progressions** | `tasks: [TaskItem]` | `id` (`UUID`), `title`, `isCompleted`, `completedAt`, `createdAt`, `period` (`.thisDay` / `.twentyFourHours` / `.customHours`), `isProgression`, `steps: [ProgressionStep]` (`id`, `title`, `isCompleted`), `sortOrder`, `archivedAt` | `2–6 KB` (~10–20 tasks) | `15–25 KB` (~50 multi-step tasks) |
| **7-Day Task Archive** | `archivedTasks: [TaskItem]` | Same `TaskItem` schema; auto-pruned after **`7` days** (`PersistenceManager.historyRetentionDays = 7`) | `5–20 KB` | `30–50 KB` |
| **400-Day Dashboard History & Streaks** | `dailyRecords: [String: DailyCompletionRecord]` | Keyed by `"yyyy-MM-dd"`, retained up to **`400` days** (`DashboardMetricsCalculator.maxHistoryRetentionDays = 400`): `dateKey`, `completedCount`, `totalCount`, `thisDayCompleted`, `twentyFourHourRescues`, `progressionsFinished`, `progressionStepsChecked` | `20–45 KB` (~100–200 days) | **`~90 KB`** (full 400 days) |
| **400-Day Recurring Habit Matrix** | `recurringRecords: [String: RecurringTitleRecord]` | Keyed by normalized title, retained up to **`400` days**: `normalizedKey`, `title`, `plannedDateKeys: [String]`, `completedDateKeys: [String]` | `10–35 KB` | **`~120 KB`** (~100–150 recurring habits) |
| **Title Prediction History** | `titleHistory: [TaskTitleHistoryEntry]` | Capped at **`500` entries** (`TaskPredictionEngine.defaultMaxEntries = 500`): `normalizedKey`, `title`, `useCount`, `firstUsedAt`, `lastUsedAt` | `15–40 KB` | **`~95 KB`** (full 500 entries) |
| **Friends List & Social Circle** | `socialState: SocialCircleState` | `connectionMode` (`disconnected` / `cloudflare` / `friendHub` / `privateKey`), `connectedHubHost`, `friends: [SocialFriend]` (capped at **`12` friends**: `id`, `uCode`, `displayName`, `completedToday`, `totalToday`, `reportCadence`, `includeTaskTitles`, `lastSnapshotSentAt`, `lastNudgeSent`, `lastNudgeSentAt`, `myReactionToFriend`, `friendReactionToMe`) | `1–3 KB` | **`~5 KB`** (12 friends max) |
| **All 15 App Preferences** | `settings: AppSettings` | `themeMode` (`dark`/`light`), `accentLight` (`white` [White/Dark Light] / `iceBlue` / `antho`), `sidebarPosition` (`left`/`right`), `language` (`en`/`ar`), `userICode` (`TSK-XXXX-XX`, canonical `uCode`), `islandPopupIntervalHours` (`0...24`), `islandHoverEnabled`, `preMidnightAlertEnabled`, `preMidnightThresholdHours` (`0.5...12`), `launchAtLogin`, `userDisplayName`, `profileAvatar: ProfileAvatarConfig` (`filename`, `cropOffsetX`, `cropOffsetY`, `cropScale`, `pixelWidth`, `pixelHeight`, `fileSizeBytes`), `appIcon: AppIconConfig` (`concept` [5 geometries] + `theme` [6 surface themes]), `editorialSerifEnabled`, `dismissedRolloverDayKey` | **`~1.2 KB`** | **`~1.5 KB`** |
| **Social E2EE Identity Bundle** *(from `social-plan.md`)* | `VaultIdentityPayload` *(inside encrypted vault)* | `ed25519_priv` (32 B), `x25519_priv` (32 B), `user_id` (26-char base32), `uCode`, `hub_url`, pinned peer `(ed25519_pub, x25519_pub)` for ≤12 friends, `blocked_users`, `lastReportedLocalDate` | **`~2 KB`** | **`~4 KB`** |
| **Total Structured State** | `state.json` + Identity | **Uncompressed JSON** | **`~55–150 KB`** | **`~360 KB`** |
| **Total Structured State (Compressed)** | `LZFSE` / `zlib` before `AES-GCM` | Apple native `Compression` framework (zero dependencies) | **`~12–30 KB`** | **`~45–70 KB`** |
| **Lossless Profile Avatar Blob** | `Avatars/profile_avatar_<uuid>.<ext>` | Raw original raster bytes (HEIC/JPEG/PNG/WebP/TIFF), zero re-encoding, capped at **`25 MB`** (`AvatarStorageManager.maxFileSizeBytes = 25 * 1024 * 1024`, max `16,384 px` side, max `100 MP`) | **`1–6 MB`** (typical photo) | **`25 MB`** (hard ceiling) |

### 2.2 Critical Architectural Rule: Split "Hot State" from "Cold Avatar Blob"

Never bundle the `1–25 MB` lossless avatar inside the same encrypted file as `state.json`:
- **Hot State Blob (`state_<device_id>.tvault`):** Compressed JSON + Identity = **`15–70 KB`**. Syncs on every debounced edit (`~2–5s` debounce) in `< 100 ms` using near-zero bandwidth and quota.
- **Cold Avatar Blob (`avatar_<sha256_hex>.tblob`):** Encrypted raw original image = **`1–25 MB`**, content-addressed by its plaintext SHA-256 (`avatarSha256` recorded in the vault manifest). Uploaded/written **only once** when the user picks a new photo — never re-uploaded when the user simply tweaks `cropOffsetX`/`cropOffsetY`/`cropScale` or checks off tasks!

---

## 3. Deep 2026 Comparison of `$0 / $0` Sync & Backup Architectures

All limits, payment-method gates, and OAuth verification rules below were verified live against 2025/2026 official documentation.

---

### Option 1: User-Selected iCloud Drive Folder (`NSOpenPanel` + Security-Scoped Bookmark)

#### How It Works Without `$99/yr` Apple Developer Account
- **Apple CloudKit (`com.apple.developer.icloud-services`) and custom iCloud app containers (`com.apple.developer.ubiquity-container-identifiers`) strictly require a paid `$99/yr` Apple Developer account** and Apple-signed provisioning profiles.
- **HOWEVER, standard user-selected folder access via `NSOpenPanel` works 100% with ZERO entitlements and ZERO `$99/yr` fee!**
- When the user clicks **"Choose Sync Folder"** inside Taskaty, `NSOpenPanel` opens directly to iCloud Drive (`~/Library/Mobile Documents/com~apple~CloudDocs/`). The user selects (or clicks "New Folder" to create) **`iCloud Drive/Taskaty Vault/`** — or any other synced folder they already use (Dropbox, OneDrive Desktop, Google Drive Desktop, Syncthing).
- macOS's built-in `fileproviderd` / `bird` daemon automatically syncs that folder across **every Mac signed into the user's Apple Account** — and makes it visible inside the **iOS Files app** (`UIDocumentPickerViewController`) and **iCloud for Windows**!

#### Verified 2026 Costs & Quotas
- **Eso's Cost:** **`$0` forever** (zero servers, zero Apple Developer fee, zero OAuth app maintenance).
- **User's Cost:** **`$0` forever** (every Apple Account includes **`5 GB` free** iCloud storage; Taskaty's entire vault + max `25 MB` avatar uses **`< 0.5%`** of the free quota).

#### Required macOS Engineering Details (Preventing Every iCloud Pitfall)
1. **macOS Sequoia/Tahoe TCC Handling:** Because Taskaty is currently non-sandboxed, directly scanning `~/Library/Mobile Documents/` via `FileManager` without user selection triggers TCC denials (`Operation not permitted`). Routing folder selection through `NSOpenPanel` registers explicit user intent cleanly. Persist both the resolved path and a Security-Scoped Bookmark (`url.bookmarkData(options: .withSecurityScope)` when sandboxed; standard bookmark when non-sandboxed) so the code seamlessly supports both current non-sandboxed builds and any future sandboxed build.
2. **Handling Evicted `.icloud` Placeholders (Optimize Mac Storage):**
   - Set `panel.canDownloadUbiquitousContents = true` on `NSOpenPanel`.
   - Before reading any file inside the vault folder, check `URLResourceValues.ubiquitousItemDownloadingStatusKey`. If it is `.notDownloaded` (or appears as a `.<name>.icloud` stub), call **`FileManager.default.startDownloadingUbiquitousItem(at: fileURL)`** and observe completion via `NSMetadataQuery` (or short polling backoff) before decrypting.
3. **Mandatory `NSFileCoordinator` Wrapping:**
   - Wrap every read and write in `NSFileCoordinator().coordinate(readingItemAt:)` / `coordinate(writingItemAt:)` so Taskaty never reads a half-synced file or races with `fileproviderd`.
4. **Eliminating iCloud Conflict Files by Design (Per-Device Sharding!):**
   - Classic iCloud Drive bugs include `NSFileVersion.unresolvedConflictVersionsOfItem(at:)` returning identical `modificationDate` timestamps on simultaneous multi-Mac edits, or Finder generating `"vault (MacBook's conflicted copy).tvault"`.
   - **Clean Solution:** Instead of two Macs overwriting a single `state.tvault` file, **each Mac writes ONLY its own device file**: `state_<device_uuid>.tvault` (and immutable content-addressed `avatar_<sha256>.tblob`)!
   - On sync/restore, Taskaty reads **all** `state_*.tvault` files in the folder and runs its deterministic CRDT-like merge (Section 4.3). Result: **zero file-level sync conflicts are structurally possible**, even if two Macs are edited offline for a week! (Taskaty still checks `NSFileVersion.unresolvedConflictVersionsOfItem` defensively and cleans up stale versions.)

#### Pros & Cons
- ✅ **True `$0 / $0`**, zero credit cards, zero third-party accounts, zero OAuth screens, zero central infrastructure to maintain.
- ✅ **Fastest UX for Mac users** (1 folder picker + save Recovery Key).
- ✅ **Provider-agnostic bonus:** Works identically if a user chooses Dropbox, Syncthing, or a local NAS folder instead of iCloud Drive!
- ✅ **Future iOS & Windows compatible** via iOS Files app (`UIDocumentPickerViewController`) and iCloud for Windows (or Dropbox).
- ⚠️ Requires user to have iCloud Drive (or another desktop sync client) turned on.
- ⚠️ On ad-hoc signed macOS builds, replacing `Taskaty.app` with a new binary changes its `cdhash`; if macOS TCC revokes silent folder access after a binary replacement, Taskaty detects `EPERM` and prompts a 1-click **"Re-confirm Sync Folder"** picker.

---

### Option 2: BYO-Cloudflare Encrypted Vault (Workers + D1 Free Tier — Extends `social-plan.md`)

#### Verified 2026 Cloudflare Free-Tier Limits & R2 Credit-Card Reality
Live verification of Cloudflare's 2025/2026 Free plan rules reveals two decisive facts:

| Cloudflare Service | 2026 Free Tier Limits | Credit Card Required? | Verdict for Taskaty Vault |
| :--- | :--- | :--- | :--- |
| **Workers Free** | `100,000` req/day, `10 ms` CPU/req, `128 MB` isolate RAM, `100 MB` max HTTP body. Never auto-pauses; hard-stops at daily quota (`00:00 UTC`). | **NO** | **USE** (already in `social-plan.md`) |
| **D1 Free (SQLite)** | **`5 GB`** total account storage across up to **`10` databases**; **`500 MB` max per individual database** on Free plan; **`2,000,000 bytes (2 MB)` max single row/BLOB**; **`5,000,000` rows read/day**; **`100,000` rows written/day**. Never auto-pauses. | **NO** | **USE** — holds both compressed state AND chunked lossless avatars! |
| **Cloudflare R2 Free** | `10 GB`/mo storage, `1M` Class A / `10M` Class B ops/mo. | **YES — Credit card / payment method STILL mandatory in 2026!** (Usage-based overage billing + anti-abuse KYC.) | **STRICTLY AVOID** (breaks zero-CC constraint) |

#### How to Store Lossless Avatars (1–25 MB) Inside D1 Without R2
Because D1 Free allows **`500 MB` per database** and **`2 MB` max per BLOB row** (with `128 MB` Worker isolate RAM):
- **State Snapshots Table (`vault_devices`):**
  ```sql
  CREATE TABLE IF NOT EXISTS vault_devices (
    device_id      TEXT PRIMARY KEY,
    epoch          INTEGER NOT NULL,
    updated_at     INTEGER NOT NULL,
    nonce          BLOB NOT NULL,       -- 12 bytes
    ciphertext     BLOB NOT NULL,       -- ~15–70 KB LZFSE-compressed AES-256-GCM
    avatar_sha256  TEXT
  );
  ```
  Each sync writes **1 row** (`~35 KB`). Even 50 syncs/day = `0.05%` of D1's `100,000` writes/day limit.
- **Chunked Lossless Avatar Table (`vault_avatar_chunks`):**
  ```sql
  CREATE TABLE IF NOT EXISTS vault_avatar_chunks (
    avatar_sha256  TEXT NOT NULL,
    chunk_index    INTEGER NOT NULL,
    total_chunks   INTEGER NOT NULL,
    raw_ext        TEXT NOT NULL,       -- encrypted or safe ext metadata
    nonce          BLOB NOT NULL,       -- 12 bytes per chunk
    ciphertext     BLOB NOT NULL,       -- <= 1,000,000 bytes (1 MB) + 16-byte GCM tag
    created_at     INTEGER NOT NULL,
    PRIMARY KEY (avatar_sha256, chunk_index)
  );
  ```
  - Client splits the original lossless avatar file into **`1,000,000 byte (1 MB)` chunks** — safely **half** of D1's `2 MB` row ceiling and tiny relative to Workers' `128 MB` RAM limit.
  - A worst-case **`25 MB`** lossless PNG/HEIC avatar = **`26` rows** (`~25.001 MB`, just **5%** of one `500 MB` free D1 database!).
  - Each chunk is uploaded sequentially (`PUT /vault/avatar/:sha256/:index`, `< 1 ms` Worker CPU time) only when `HEAD /vault/avatar/:sha256` returns `404`. Old unreferenced `avatar_sha256` chunks are purged automatically once the new snapshot commits.
- **Zero-Touch Provisioning Reuse:** Uses the exact 6-step pure-Swift Cloudflare Self-Managed OAuth PKCE (or API Token Template fallback) already designed in `social-plan.md` Section 2! If the user already set up Social, Vault Sync activates in **1 toggle with zero extra setup**.
- **Sponsored Guest Note:** Sponsored Guests without a Cloudflare account have a `5 MB` default quota on their friend's hub (`social-plan.md` §3.1). Guests can safely back up their encrypted `~35 KB` hot state on the friend's hub (opaque ciphertext), while keeping `1–25 MB` lossless avatars on Option 1 (iCloud Drive) or Option 5 (`.taskatyvault`) until they graduate to their own free Cloudflare hub.

#### Pros & Cons
- ✅ **True `$0 / $0`**, **zero credit card required**, never auto-pauses, hard-stop billing safety.
- ✅ **100% Cross-Platform Native:** Pure HTTPS REST works identically on **macOS, future iOS, Windows, Linux, and Web** with zero OS folder dependencies and zero TCC/ad-hoc `cdhash` issues!
- ✅ **Unified with Social:** One personal Cloudflare Worker + D1 handles both Friends/Social AND Encrypted Full-App Backup.
- ✅ **Instant Fresh-Mac Restore:** Works even on a brand-new Mac that isn't signed into iCloud Drive!
- ⚠️ Users who don't want Social must create a free Cloudflare account (`~60s` OAuth flow) — slightly higher friction than Option 1's 1-click iCloud Drive folder for pure Mac-only users.

---

### Option 3: Google Drive (`drive.appdata` / `drive.file`) & Microsoft OneDrive (`Files.ReadWrite.AppFolder`)

#### 3A. Google Drive API — Verified 2026 OAuth & CASA Security Audit Rules
Live verification against `developers.google.com/workspace/drive/api/guides/api-specific-auth` and Google's 2025/2026 OAuth verification policy:

- **Scope Classification (Crucial 2026 Fact):**
  - **`https://www.googleapis.com/auth/drive.appdata`** (hidden App Data folder) → **Non-Sensitive scope**!
  - **`https://www.googleapis.com/auth/drive.file`** (only files created or explicitly opened by Taskaty) → **Non-Sensitive scope**!
  - Broad scopes (`auth/drive`, `auth/drive.readonly`) → **Restricted scopes** (mandatory annual CASA audit).
- **CASA Tier 2 / Assurance Level 1 Audit Cost Impact:**
  - Google and the App Defense Alliance renamed legacy CASA "Tier 2" → **Assurance Level 1 (AL1)** (annual lab verification costing `~$540–$4,500+/yr`).
  - **Because `drive.appdata` and `drive.file` are Non-Sensitive, an app requesting ONLY those scopes does NOT trigger a paid CASA security assessment!**
- **Remaining Real-World Friction & Risks for Eso:**
  1. **100-User Testing Cap & Brand Verification:** In "Testing" mode, OAuth is capped at 100 lifetime users. To publish "In Production" cleanly with Taskaty's name/logo (and no "unverified app" friction), Eso must complete **Brand Verification** (free, automated/2–3 day check), which requires a live public **Homepage URL**, live **Privacy Policy URL**, and **Google Search Console domain verification** (`esodevelops.com`).
  2. **OAuth Policy Drift Risk:** If Google ever tightens `drive.appdata` into a Sensitive or Restricted tier in a future policy revision, Taskaty's Google Drive connector could face a sudden 100-user cap or paid CASA demand.
  3. **User Quota:** Free **`15 GB`** Google Drive per user; `$0 / $0` for Eso and user.

#### 3B. Microsoft OneDrive (`Files.ReadWrite.AppFolder`) — Verified 2026 Entra ID Reality
- **API Cleanliness:** Microsoft Graph `GET/PUT https://graph.microsoft.com/v1.0/me/drive/special/approot` isolates files cleanly in `Apps/Taskaty/` inside the user's free **`5 GB`** OneDrive. Works on personal Microsoft accounts and M365 accounts.
- **Deal-Breaker Friction for Solo Indie `$0` Distribution:**
  1. **Unverified Publisher Warning Wall:** Any multi-tenant Entra ID app displays a scary **"Unverified"** badge on the consent screen unless verified via the **Microsoft AI Cloud Partner Program (MAICPP / MPN)**.
  2. **Personal Accounts Blocked from Verification:** Microsoft **prohibits publisher verification on personal Microsoft accounts** — requiring an organizational Microsoft Entra ID tenant, a verified custom domain matching a legal business profile, and MAICPP verification (often blocked entirely on work/school M365 accounts with *"Needs admin approval"*).

#### Verdict on Option 3
- **Google Drive (`drive.appdata`):** Legitimate `$0 / $0` **Phase 2+ optional connector** (especially attractive for future Windows/Android users who don't use iCloud or Cloudflare), once Eso publishes `esodevelops.com` + Privacy Policy for Brand Verification.
- **OneDrive:** **Deprioritized / Not Recommended** due to Microsoft's MPN Publisher Verification overhead and enterprise consent blocks.

---

### Option 4: Personal GitHub Private Repo via OAuth Device Flow

- **Cost:** `$0` forever for Eso & user (unlimited private repositories on GitHub Free; `5,000` REST API req/hr per user).
- **Verified 2026 Technical & UX Drawbacks:**
  1. **Over-Privileged `repo` Scope:** Classic GitHub OAuth Apps using Device Flow require the **`repo`** scope to access private repositories — granting Taskaty **full read/write access to EVERY private repository the user owns** (violating least-privilege). Restricting to a single repo requires a **GitHub App** installation flow, adding multi-step browser friction.
  2. **Hard Token Caps:** GitHub Device Flow enforces a hard cap of **10 active tokens per user/app** (11th token silently revokes the oldest device) and **10 token creations/hour**.
  3. **Binary Bloat:** Encrypted snapshots and `25 MB` lossless avatars do not delta-compress in Git packfiles, causing unbounded repo growth unless rewriting history via orphan force-pushes.
  4. **Consumer UX Barrier:** Most everyday Taskaty users do **not** have a GitHub account.
- **Verdict:** **Not Recommended** for mainstream Taskaty users.

---

### Option 5: Zero-Account Encrypted Recovery Vault File (`.taskatyvault`)

- **How It Works:** Single self-contained, zero-knowledge encrypted file (`Taskaty-Backup-2026-12-26.taskatyvault`) packaging the compressed `state.json`, social E2EE identity bundle, and lossless original avatar bytes.
- **Cost:** **`$0` forever**, zero accounts, zero network calls, zero third-party dependencies.
- **Role in Taskaty:** Cannot serve as the *sole* strategy against unexpected Mac theft/failure (relies on user remembering to export), **but** is a **must-have built-in fallback** alongside automated sync — costs almost zero extra code because it uses the exact same `TaskatyVault v1` binary encryption format!

---

## 4. Zero-Knowledge Encryption & Recovery UX Architecture

To keep the codebase clean, auditable, and backend-agnostic, Taskaty should implement **one unified `TaskatyVault v1` cryptographic format** shared across **iCloud Drive Folder (Option 1)**, **BYO-Cloudflare D1 Vault (Option 2)**, and **Offline `.taskatyvault` Files (Option 5)**.

```mermaid
flowchart TD
    MVK["256-bit Master Vault Key (MVK)\nCSPRNG -> Encoded as Recovery Key\n(TSK-RK-XXXX-XXXX-...)"]
    MVK -->|"HKDF-SHA256\ninfo: taskaty-vault-state-v1"| KState["K_state (256-bit)\nAES-256-GCM over LZFSE(PersistedState)"]
    MVK -->|"HKDF-SHA256\ninfo: taskaty-vault-identity-v1"| KId["K_identity (256-bit)\nAES-256-GCM over Ed25519 + X25519 + Pinned Peers"]
    MVK -->|"HKDF-SHA256\nsalt: avatar_sha256\ninfo: taskaty-vault-avatar-v1"| KAv["K_avatar (256-bit)\nAES-256-GCM per 1 MB Lossless Avatar Chunk"]
    MVK -->|"HKDF-SHA256\ninfo: taskaty-vault-auth-v1"| KAuth["K_vault_auth (Ed25519)\nAuthenticates Vault API on Fresh Mac"]

    KState --> Transport["Pluggable $0/$0 Transport\n• Option 1: iCloud Drive Folder (per-device files)\n• Option 2: BYO-Cloudflare D1 (chunked BLOBs)\n• Option 5: Offline .taskatyvault File"]
    KId --> Transport
    KAv --> Transport
```

### 4.1 Cryptographic Design (100% Native Apple `CryptoKit` + `Compression`, Zero C Dependencies)

1. **Master Vault Key (`MVK`):**
   - Generated locally via `SymmetricKey(size: .bits256)` (`SecRandomCopyBytes`, 256 bits of cryptographic entropy — completely immune to offline brute-force attacks even if a cloud provider is compromised).
   - **Human-Friendly Recovery Key Encoding:** Encode the 32-byte `MVK` + a 2-byte `CRC-16` integrity checksum (`34` bytes = `272` bits) using unambiguous **Crockford Base32** (`0123456789ABCDEFGHJKMNPQRSTVWXYZ`, skipping `I/L/O/U`) into **55 characters** formatted cleanly as:
     ```text
     TSK-RK-A7K9-M2QX-4P8W-9N3V-R6TY-2H5C-8J4D-F3B7-E9G1-K5M2-Q8W4-X7Z
     ```
     *(Alternative UX option: **24-word BIP-39 English/Arabic mnemonic**, which gives identical 256-bit entropy with instant checksum validation on typo!)*
   - **Optional Passphrase Wrapping (Convenience Layer):** Users who want a memorable password *in addition* to the Recovery Key can wrap `MVK` using **PBKDF2-HMAC-SHA256 (`≥ 600,000` iterations + 256-bit random salt)** via native `CommonCrypto` (`CCKeyDerivationPBKDF`) — or **Argon2id** (`m = 64 MiB, t = 3, p = 1`) if adding a lightweight Swift package — storing `{salt, kdf_params, wrapped_mvk}` in the vault header. The random Recovery Key always remains the unbreakable master recovery path.
   - **Effortless Key Storage on macOS:** During setup, Taskaty offers:
     1. **Copy Recovery Key** (auto-clears clipboard after 60 seconds).
     2. **Save Printable Recovery Card (PDF + QR Code)** — scannable on reinstall or future iOS app.
     3. **Save to Apple Passwords / Password Manager** — via standard save/copy prompt so iCloud Passwords automatically syncs the Recovery Key to the user's new Mac at `$0` cost!
     4. Local runtime cache stored in macOS Keychain (with graceful prompt-to-re-enter Recovery Key if an ad-hoc `cdhash` rebuild breaks Keychain ACLs).

2. **Strict Domain-Separated Subkeys (`HKDF-SHA256`) & Authenticated Encryption (`AES-256-GCM`):**
   - Never encrypt directly with `MVK`. Derive independent 256-bit subkeys via `HKDF<SHA256>` using a random 256-bit `vault_salt` stored in the unencrypted vault header:
     - **`K_state`** (`info = "taskaty-vault-state-v1"`): Compresses `PersistedState` + tombstones with Apple's native **`LZFSE`** (`NSData.compressed(using: .lzfse)`), then encrypts with **`AES.GCM`** (fresh random 96-bit nonce on every write). **AAD** cryptographically binds `format_version || vault_id || device_id || epoch || updated_at_unix` — preventing replay, truncation, or cross-vault swap attacks.
     - **`K_identity`** (`info = "taskaty-vault-identity-v1"`): Encrypts the sensitive social key material (`ed25519_priv`, `x25519_priv`, `user_id`, `uCode`, `hub_url`, pinned friend public keys, `blocked_users`) with its own `AES.GCM` nonce and AAD (`format_version || vault_id || "identity" || identity_epoch`).
     - **`K_avatar`** (`salt = avatar_sha256`, `info = "taskaty-vault-avatar-v1"`): Encrypts each `≤ 1 MB` lossless avatar chunk with `AES.GCM`, binding **`avatar_sha256 || UInt32BE(chunk_index) || UInt32BE(total_chunks) || UInt64BE(total_bytes)`** in AAD. Neither Cloudflare nor Apple can reorder, drop, or substitute avatar chunks, and neither sees the image contents.
     - **Memory Hygiene:** Zeroize `MVK`, `K_identity`, and raw Ed25519/X25519 private key buffers immediately after cryptographic operations using `Data.resetBytes` / `memset_s`.

### 4.2 Restoring Friends & E2EE Keys Without Breaking Any Friendship

This solves one of the hardest UX failures in E2EE apps (like Signal/WhatsApp losing keys on reinstall):
1. Because `K_identity` wraps the user's exact **`ed25519_priv` (32 B)**, **`x25519_priv` (32 B)**, **`uCode` (`TSK-XXXX-XX`)**, **`hub_url`**, and **all pinned friend `(ed25519_pub, x25519_pub)` keys**, restoring on a wiped or brand-new Mac imports the **exact byte-for-byte cryptographic identity**.
2. **Zero Broken Friendships:** `user_id = base32(SHA256(ed25519_pub))[0..26]` is identical; Cloudflare Worker `OWNER_PUBKEY` accepts signed requests immediately without re-deploying; **zero friends receive a *"Key Changed — Re-verify Safety Number"* alert**; and any unread E2EE snapshots/nudges/reactions sitting in the hub's `envelopes` table decrypt immediately!
3. **Graceful Re-Sync of Host Hub URL:** If the user restores via Option 2 (Cloudflare Vault) on a new Mac, signing in with Cloudflare OAuth once discovers `taskaty-hub.<subA>.workers.dev` automatically — OR pasting the Recovery Key + `uCode` resolves `hub_url` via the `$0` directory (`GET /v1/lookup/:uCode`), authenticating vault download with `K_vault_auth`.

### 4.3 Deterministic Conflict Resolution (Zero Data Loss Across Two Macs)

Every device writes its own `VaultDeviceSnapshot` (`device_id`, monotonic `epoch`, `updated_at`, `state`, `deletedTaskIDs: [UUID: Date]`, `deletedFriendIDs: [UUID: Date]`, `settingsUpdatedAt: [String: Date]`). When merging two snapshots (e.g., MacBook Pro + Mac Studio, or fresh restore + local draft):

| Data Domain | Merge Strategy | Guarantee |
| :--- | :--- | :--- |
| **`dailyRecords` (400-day dashboard)** | **Per-`dateKey` Union + Max-Progress Merge** (union all 400 days; if both devices recorded the same `dateKey`, take higher `totalCount`/`completedCount` or newer `updatedAt`) | **Zero streak or historical day loss** across devices. |
| **`recurringRecords` (400-day habits)** | **Set-Union** of `plannedDateKeys` and `completedDateKeys` per `normalizedKey` | Strictly monotonic — no completed habit day is ever erased. |
| **`titleHistory` (500 predictions)** | **Union by `normalizedKey`**: `useCount = max(a, b)`, `firstUsedAt = min(a, b)`, `lastUsedAt = max(a, b)`, newest casing wins; prune to top 500 | Preserves all learned autocomplete predictions. |
| **`tasks` & `archivedTasks`** | **Per-`UUID` LWW + 30-Day Deletion Tombstones** (`deletedTaskIDs`). For progression tasks modified on both Macs, merge `steps` by `ProgressionStep.id` (OR-merge `isCompleted` if timestamp ties) | Checking off a task on Mac A never deletes a new task added on Mac B. |
| **`settings` & `profileAvatar`** | **Field-Group LWW** by timestamp (`theme/accent/serif`, `language`, `appIcon`, `island`, `profileAvatar`). `avatar_sha256` references the immutable lossless blob | Changing theme on Mac A won't revert a new avatar chosen on Mac B. |
| **`socialState` & `identity`** | Union `friends` by `user_id` with 30-day deletion tombstones; `blocked_users` is **union-wins** (never silently unblocks a peer); highest `identity_epoch` wins for `uCode` rotation | Preserves all friendships, strict 1:1 reactions, and security pins. |

### 4.4 Exact 3-Step End-User Experience (EN + AR Ready)

#### First-Time Setup (< 30 Seconds, 3 Clicks)
1. **Choose Vault Destination:** Settings → **Backup & Sync** → Click **"Turn On Encrypted Sync"**.
   - **Default (1 Click):** *"iCloud Drive Folder"* (opens `NSOpenPanel` pre-pointed at iCloud Drive → user confirms `Taskaty Vault`).
   - **Alternative / Social Users (1 Toggle):** *"My Personal Cloudflare Vault"* (instant if Social is already connected, or 1-click free Cloudflare OAuth).
2. **Save Your Recovery Key:** Taskaty displays the Recovery Key + QR code with two clean buttons: **"Copy Key (Save in Apple Passwords)"** and **"Save Recovery Card PDF"**. User confirms *"I saved my key"*.
3. **Always-On Zero-Touch Sync:** Pill turns subtle monochrome/accent: **"Encrypted & Synced · 38 KB + 3.2 MB lossless avatar"**. Every task edit, streak, theme change, or avatar update syncs silently in the background.

#### Fresh-Mac / Full-Wipe Reinstall Restore (< 45 Seconds, 3 Steps)
1. **Launch Fresh Taskaty:** On the minimal Welcome card (or Settings → Backup & Sync), click **"Restore My Taskaty"**.
2. **Locate Your Vault:** Click **"Select iCloud Drive Folder"** (choose `Taskaty Vault`), **"Sign in to My Cloudflare Vault"**, or **drag-and-drop a `.taskatyvault` file**.
3. **Enter Recovery Key:** Paste Recovery Key (auto-filled from Apple Passwords) or drop/scan the Recovery Card PDF → Taskaty decrypts and restores **100% of tasks, 400-day streaks, predictions, lossless original avatar + circular crop, theme, accent light, Editorial Serif, EN/AR language, custom Dock/Finder app icon, Dynamic Island cadence, friends, `uCode`, and E2EE keys** in `< 2 seconds`!

---

## 5. Decision Matrix & Top Recommendation

### 5.1 Master 2026 Comparison Matrix

| Option | Eso Cost | User Cost | Credit Card Required? | Apple `$99/yr` Needed? | Audit / Verification Burden | End-User Friction (1 = Best) | Zero-Knowledge E2EE? | Future iOS & Windows Support | Overall Rank |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Hybrid: Option 1 (iCloud Folder) + Option 2 (Cloudflare D1) + Option 5 (`.taskatyvault`)** | **`$0`** | **`$0`** | **No** | **No** | **None** | **1 / 5** *(1 click on Mac; auto on Social)* | **Yes (`TaskatyVault v1`)** | **Full (macOS + iOS + Windows + Linux)** | **#1 BEST OVERALL** |
| **Option 1: User-Selected iCloud Drive Folder** (`NSOpenPanel` + per-device files) | **`$0`** | **`$0`** *(5 GB free)* | **No** | **No** | **None** | **1 / 5** *(Zero new accounts!)* | **Yes** | **Good** *(macOS native, iOS Files, iCloud for Windows / Dropbox)* | **#2A (Best Single Mac-First Pick)** |
| **Option 2: BYO-Cloudflare Encrypted Vault** (Workers + D1 chunked BLOBs, **no R2**) | **`$0`** | **`$0`** *(500 MB/DB, 5 GB acct)* | **No** *(strictly skip R2!)* | **No** | **Optional** *(CF OAuth domain TXT already in `social-plan.md`)* | **2 / 5** *(1 toggle if Social on; 60s CF signup otherwise)* | **Yes** | **Excellent** *(Native HTTPS everywhere: macOS, iOS, Windows, Web)* | **#2B (Best Single Cross-Platform Pick)** |
| **Option 5: Offline `.taskatyvault` File** | **`$0`** | **`$0`** | **No** | **No** | **None** | **3 / 5** *(Manual export; doesn't auto-save before sudden loss)* | **Yes** | **Universal** *(Any USB/AirDrop/Cloud)* | **Built-in Fallback** |
| **Option 3A: Google Drive (`drive.appdata` / `drive.file`)** | **`$0`** | **`$0`** *(15 GB free)* | **No** | **No** | **Low–Med** *(CASA-exempt in 2026! Needs Brand Verification + Privacy Policy + policy-drift watch)* | **2 / 5** *(Sign in with Google)* | **Yes** | **Excellent** *(macOS, iOS, Windows, Android)* | **#3 (Optional Phase 2+ Connector)** |
| **Option 3B: Microsoft OneDrive (`AppFolder`)** | **`$0`** | **`$0`** *(5 GB free)* | **No** | **No** | **High** *(MPN/MAICPP corporate verification required to remove "Unverified" warning)* | **3 / 5** *(Scary warning / M365 admin blocks)* | **Yes** | **Good** | **Not Recommended** |
| **Option 4: GitHub Private Repo (Device Flow)** | **`$0`** | **`$0`** | **No** | **No** | **None** | **5 / 5** *(Dev-only; `repo` scope over-privileged; 10-token cap; binary bloat)* | **Yes** | **Good** | **Not Recommended** |
| **Apple CloudKit / Native iCloud Container** | **`$99/yr`** | **`$0`** | **Yes (Apple Dev)** | **YES** | **Apple Review / Provisioning** | **1 / 5** | **Partial** *(requires manual client E2EE)* | **Apple-Only** *(No Windows)* | **Disqualified (`$99/yr`)** |

---

### 5.2 Ranked Recommendations & Implementation Path

1. **🥇 Rank #1 — Hybrid "Unified Encrypted Vault" (Recommended Strategy):**
   - **Phase 1A (Ship First — ~3–4 Days):** Build the core **`TaskatyVaultEngine`** (`CryptoKit` AES-256-GCM + `HKDF-SHA256` + `LZFSE` + Recovery Key/QR + deterministic merge + content-addressed lossless avatar blobs) with **Option 1 (User-Selected iCloud Drive / Sync Folder)** AND **Option 5 (`.taskatyvault` Manual Export/Import)**.
     - *Immediate win:* Every Mac user gets **zero-account, zero-cost, full-reinstall & new-Mac protection on Day 1** with zero `$99/yr` Apple fee and zero backend maintenance.
   - **Phase 1B (Ship Alongside `social-plan.md`):** Plug **Option 2 (BYO-Cloudflare D1 Vault)** into the exact same `TaskatyVaultEngine` (`vault_devices` + `vault_avatar_chunks` `≤ 1 MB` BLOBs, zero R2 / zero credit card).
     - *Long-term win:* Automatically protects Social users' E2EE keys + full data and guarantees **100% cross-platform sync** when iOS and Windows versions launch!
2. **🥈 Rank #2 — Single-Backend Pick (If Building Strictly One Transport Only):**
   - Pick **Option 1 (iCloud Drive Folder)** if you want **zero-friction macOS onboarding today** without asking non-social users to sign up for Cloudflare.
   - Pick **Option 2 (BYO-Cloudflare D1 Vault)** if you want **one unified backend** for both Social and Sync across macOS + future iOS/Windows.
3. **🥉 Rank #3 — Optional Future Phase 2+ Connector:**
   - Add **Option 3A — Google Drive (`drive.appdata`, Non-Sensitive, CASA-exempt)** only if Windows/non-Apple users later request "Sign in with Google" backup without Cloudflare, after publishing `esodevelops.com` + Privacy Policy for Google Brand Verification.

---

### One-Sentence Next Step for Eso

Reply with one choice to kick off the implementation spec:
- **"Go Hybrid (Option 1 + Option 5 now, Option 2 with Social)"** ← *Recommended #1*
- **"Go Option 1 only (iCloud Drive Folder + `.taskatyvault`)"**
- **"Go Option 2 only (BYO-Cloudflare D1 Vault + `.taskatyvault`)"**

---

## 6. Verified 2025/2026 References

- **Cloudflare D1 Limits & Free Plan (No Credit Card, 5 GB Total / 500 MB per DB, 2 MB Max Row/BLOB, 5M Reads / 100k Writes/day):** Cloudflare Developers Docs — *D1 Limits & Pricing* (`developers.cloudflare.com/d1/platform/limits/` & `pricing/`).
- **Cloudflare Workers Limits (128 MB Isolate RAM, 100 MB Free Body Size, 100k req/day):** Cloudflare Developers Docs — *Workers Platform Limits* (`developers.cloudflare.com/workers/platform/limits/`).
- **Cloudflare R2 Billing / Payment Method Requirement:** Cloudflare Developers Docs & Community — *R2 Pricing & Activation* (`developers.cloudflare.com/r2/pricing/` — confirms payment method required to activate R2 subscription even on free tier).
- **Google Drive API Scope Classification (`drive.appdata` & `drive.file` = Non-Sensitive, CASA-Exempt):** Google Workspace Developers — *Choose Google Drive API Scopes* (`developers.google.com/workspace/drive/api/guides/api-specific-auth`) & *OAuth API Verification FAQs / Brand Verification* (`support.google.com/cloud/answer/13463073`).
- **App Defense Alliance CASA Framework (Tier 2 → Assurance Level 1):** App Defense Alliance — *CASA Overview* (`appdefensealliance.dev/casa`).
- **Microsoft Graph OneDrive App Folder & Entra ID Publisher Verification:** Microsoft Learn — *Access OneDrive App Folder (`Files.ReadWrite.AppFolder`)* & *Publisher Verification / MAICPP Requirements* (`learn.microsoft.com/en-us/entra/identity-platform/publisher-verification-overview`).
- **Apple macOS `NSOpenPanel`, `NSFileCoordinator`, `NSFileVersion`, `startDownloadingUbiquitousItem`, & Code Signing / Keychain ACLs:** Apple Developer Documentation (`developer.apple.com`) & Taskaty Source (`PersistenceManager.swift`, `AvatarStorageManager.swift`, `AppSettings.swift`, `DashboardModels.swift`, `SocialModels.swift`, `TaskItem.swift`, `TaskTitleHistory.swift`, `AppIconManager.swift`, `LaunchAtLoginManager.swift`, `Scripts/build_app.sh`, `future updates/social-plan.md`).
