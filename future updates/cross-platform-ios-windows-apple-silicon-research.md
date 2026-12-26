# Taskaty Cross-Platform Architecture Research (2026)
**Apple Silicon MacBooks (M1–M5) · Nearly Identical iOS App · Nearly Identical Windows 11 App**

- **Author:** Eso
- **Date:** December 26, 2026
- **Scope:** Live 2025/2026 platform verification grounded directly in Taskaty's real Swift codebase (`Package.swift`, `TaskatyCore`, `NotchGeometry.swift`, `DynamicIslandController.swift`, `DynamicIslandPanel.swift`, `DynamicIslandCardView.swift`, `scripts/build_app.sh`).
- **Companion Document:** [`zero-cost-sync-backup-research.md`](./zero-cost-sync-backup-research.md) (BYO-Cloudflare Vault sync architecture).

---

## Executive Summary

| Target Platform | Separate Builds Needed? | Recommended Tech Stack | Dynamic Island Strategy | Yearly / Distribution Cost |
| :--- | :--- | :--- | :--- | :--- |
| **Apple Silicon Macs (M1–M5)** | **NO** — 1 single `arm64` `.app`/`.dmg` (`minos 14.0`) | Native Swift + SwiftUI + AppKit (existing codebase) | Runtime `NotchGeometry` (`DeviceCutoutProfile`: `.noCutout`, `.wideNotch`, `.dynamicIsland`) | **$0** (ad-hoc + 1-time bypass) or **$99/yr** (Apple Developer ID Notarization — zero warnings) |
| **iOS (`Taskaty iOS`)** | 1 universal iPhone app (iOS 17+) | Shared **`TaskatyCore`** (~99% untouched!) + shared SwiftUI tokens + thin iOS shell | Native **`ActivityKit` + `WidgetKit` + `AppIntents`** (live countdown + interactive task check-offs inside the Island!) | **$0** (7-day Xcode sideload, no App Groups/Push) or **Same $99/yr** (App Store + TestFlight + macOS Notarization!) |
| **Windows 11 (`Taskaty Windows`)** | 1 `x64` (+ optional `arm64`) Windows 11 app | **Tauri v2 (Rust + WebView2)** | Frameless Win32 `WS_EX_TOPMOST \| WS_EX_TOOLWINDOW \| WS_EX_NOACTIVATE` pill + DWM rounded corners + `SHQueryUserNotificationState` fullscreen auto-hide + System Tray | **$0** via **Microsoft Store MSIX** (Microsoft eliminated dev fees & auto-signs MSIX → **zero SmartScreen warnings!**) + GitHub Releases |

> **Biggest 2026 Strategic Discovery:**
> 1. **One `$99/yr` Apple Developer Program membership** solves **both** macOS M1–M5 Gatekeeper Notarization **and** iOS App Store / TestFlight / App Groups / APNs Push-to-Start Live Activities.
> 2. **Microsoft Store completely eliminated individual developer fees** (formerly `$19`) and **automatically signs MSIX packages for `$0`**, giving Windows 11 users **zero SmartScreen warnings** without paying for commercial EV certificates or hitting Azure Trusted Signing's April 2025+ individual-developer restrictions.
> 3. **BYO-Cloudflare Vault** (`$0/mo`) unifies macOS + iOS + Windows 11 sync seamlessly—something Apple's iCloud/CloudKit cannot cleanly do on Windows.

---

## Part 1: Apple Silicon MacBooks (M1, M2, M3, M4, M5 — No Intel)

### 1.1 Do We Need Separate Builds for M1, M2, M3, M4, and M5?

**Definitive Answer: NO.**

**One single `arm64` `.app` / `.dmg` binary** runs natively at full speed on every Apple Silicon MacBook from the original 2020 M1 MacBook Air all the way through the late-2026 M5 Pro / M5 Max OLED Touch Screen Edition.

**Verified directly against Taskaty's real compiled binary (`dist/Taskaty.app/Contents/MacOS/Taskaty`):**
- **Mach-O Architecture (`lipo -info`):** `arm64` (non-fat, Apple Silicon native — zero Intel `x86_64` bloat)
- **Deployment Target (`otool -l` / `Package.swift`):** `minos 14.0` (macOS 14 Sonoma, macOS 15 Sequoia, macOS 26 Tahoe+)
- **Core Compatibility:** Apple Silicon generations (M1 → M2 → M3 → M4 → M5) share the same `arm64` ISA baseline for standard SwiftUI/AppKit/Metal apps. Hardware differences (display cutouts, ProMotion refresh rates, OLED contrast, touch input) are detected and adapted **at runtime**, never via separate builds.

---

### 1.2 Exact Hardware & OS Differences Handled at Runtime (in One Binary)

#### A. Top Cutout / Dynamic Island Geometry Across M1–M5

Taskaty's existing [`NotchGeometry.swift`](../Taskaty/Sources/Taskaty/Views/DynamicIsland/NotchGeometry.swift) already reads Apple's runtime AppKit APIs (`NSScreen.safeAreaInsets.top`, `auxiliaryTopLeftArea`, and `auxiliaryTopRightArea`) and classifies every attached display into three `DeviceCutoutProfile` cases:

| Mac Hardware Class | Models Covered | Runtime `NSScreen` Metrics | `DeviceCutoutProfile` | Current Taskaty Behavior |
| :--- | :--- | :--- | :--- | :--- |
| **No-Cutout Macs & External Monitors** | M1 MacBook Air, M1/M2 13" MacBook Pro (Touch Bar), Mac mini/Studio, all external monitors | `safeAreaInsets.top == 0`, `auxiliaryTopLeftArea == nil` | `.noCutout` | Renders a compact `72×22pt` dark floating capsule pill (`#0A0A0D`) at top-center with incomplete task counter + status dot; expands into the floating `356pt` Today card on hover/click. |
| **Wide-Notch Macs** | M1/M2/M3/M4 14" & 16" MacBook Pro, M2/M3/M4 13" & 15" MacBook Air | `safeAreaInsets.top ≈ 32–38pt` (scaling-dependent), `cutoutWidth ≈ 180–205pt` (`rawWidth >= 120`) | `.wideNotch` | Anchors `DynamicIslandPanel` above the menu bar (`statusBar + 1`, overriding `constrainFrameRect`), spans hover trigger `cutoutWidth + 28pt`, shows a `4.5–5.5pt` backlit whisper dot `3pt` below the notch when collapsed. |
| **OLED Touch + Dynamic Island Macs** | M5 Pro & M5 Max 14" & 16" MacBook Pro (OLED "PROLED XDR" Multi-Touch, announced Oct 28 / shipped Nov 6, 2026) | `safeAreaInsets.top ≈ 40pt`, compact cutout `~59×40pt` (`rawWidth < 120`) | `.dynamicIsland` | Uses `156×54pt` generous hover zone around the compact camera pill + `75×50pt` tap target (`collapsedLocalHitRect`) for instant touch or trackpad expansion. |

#### Concrete Refinements to Test & Polish in `NotchGeometry` / `DynamicIslandController` for M1–M4 Macs

Inspecting `NotchGeometry.swift`, `DynamicIslandPanel.swift`, and `DynamicIslandCardView.swift` reveals **5 specific real-world M1–M4 edge cases** worth polishing in Phase A:

1. **Tighten `.wideNotch` collapsed click-hit bleed (`NotchGeometry.swift` L103–108):**
   - Currently, `collapsedLocalHitRect` sets `w = min(frame.width, cutoutRect.width + 16)` (`8pt` horizontal overhang on each side of the physical notch).
   - On 13" M2/M3/M4 MacBook Air displays with crowded menu bars, an app menu item on the left or a menu bar utility icon on the right can sit flush against the notch edge.
   - **Fix:** Keep `hoverTriggerRect` generous (`cutoutRect.width + 28`), but clamp `collapsedLocalHitRect` for `.wideNotch` to `cutoutRect.width` (exact black notch bounds, `0pt` horizontal bleed) so clicks on adjacent menu bar items **never** get intercepted.
2. **Prevent `.noCutout` floating pill from colliding with standard 24pt menu bar (`DynamicIslandCardView.swift` L329–351):**
   - On M1 Air, M1/M2 13" Pro, and external monitors, the `72×22pt` pill uses `.padding(.top, 6)` from `screenFrame.maxY` (`y = 6..28pt`), which protrudes `4pt` below a standard `24pt` macOS menu bar onto the top edge of maximized app titlebars (and can cover wide menu bars in Xcode/Adobe apps).
   - **Fix:** Read live menu bar height via `let menuBarH = max(0, screen.frame.maxY - screen.visibleFrame.maxY)` (returns `0` when menu bar auto-hides, `~24pt` when shown). Either center a sleek `68×18pt` pill cleanly *inside* the `24pt` menu bar band (`padding(.top, 3)`) **or** tuck it neatly `4pt` below `menuBarH` when auto-hide is off—plus expose a simple toggle in Settings (`"Float inside menu bar"` vs `"Below menu bar"`).
3. **Multi-monitor screen selection when using a notched MacBook + external monitor (`NotchGeometry.swift` L321–337):**
   - Currently, `preferredScreen()` unconditionally prefers `screens.first(where: { $0.safeAreaInsets.top > 0 })` before checking `NSEvent.mouseLocation`.
   - If an M1–M4 MacBook Pro user plugs into a 27" external monitor and leaves the laptop open on the side, the Dynamic Island stays locked on the laptop display even while they work exclusively on the external display.
   - **Fix:** Add a setting (`Dynamic Island Display`: `"Built-in Cutout Display (Default)"` vs `"Active Display Under Cursor"`) so clamshell and dual-monitor workflows both feel effortless.
4. **Scaled resolutions & `"Scale to fit below built-in camera"` compatibility:**
   - When a user changes Retina scaling in System Settings (e.g., *More Space* vs *Larger Text*), `safeAreaInsets.top` shifts dynamically between `~32pt` and `~38pt`. `DynamicIslandController` already listens to `NSApplication.didChangeScreenParametersNotification` and recomputes `NotchGeometry`—verify that the whisper dot (`padding(.top, geometry.safeAreaTop + 3)`) remains crisply visible on both Light (warm ivory) and Dark (obsidian) wallpapers across all scaling presets.
5. **Respect macOS fullscreen video/presentations optionally:**
   - `DynamicIslandPanel` uses `.fullScreenAuxiliary` (great for staying accessible over fullscreen IDEs/browsers), but an optional *"Hide hover trigger during fullscreen video"* toggle prevents accidental drops when scrubbing YouTube/QuickTime top controls on M1–M4 displays.

---

#### B. Touch vs. Trackpad-Only Ergonomics (M1–M4 vs. M5 Pro Touch Screen Edition)

The late-2026 M5 Pro / M5 Max OLED MacBook Pro introduces Multi-Touch input directly on macOS. Because touch taps have **no pre-tap hover state**, inspecting Taskaty's current views highlights three hover-dependent interactions that need dual-mode polish:

| Interaction | Current Code (`Sources/Taskaty/`) | Trackpad Macs (M1–M4) | Touch Screen M5 Pro (OLED) | Recommended Dual-Mode Polish (One Binary) |
| :--- | :--- | :--- | :--- | :--- |
| **Dynamic Island Trigger** | `DynamicIslandController.swift` + `DynamicIslandCardView.swift` | `0.10s` hover dwell over cutout/pill opens card; `0.42s` exit grace collapses. | Tapping the `59×40pt` Dynamic Island pill fires `Button { onToggleExpand() }`. | Already works via tap! Add slight touch hit expansion (`14pt` half-width) on the `PerimeterProgressRing` (currently `11pt`) so tapping the ring to open **Timer Lens** is effortless by finger. |
| **Balanced Wings Social Header** | `AvatarOrbitHeaderView.swift` (`isAvatarHovered` fans wings; click calls `onOpenProfile`) | Hovering dead-center `52pt` avatar fans up to 4 `36pt` friend circles left/right + `+` connect button. | **Gap:** Finger tap skips hover and jumps straight to Profile, making Balanced Wings unreachable by touch alone! | Add **press-and-hold (0.3s)** OR **first-tap toggles Balanced Wings / second-tap opens Profile** (or a subtle optional wing-toggle affordance when touch input is detected). Trackpad hover stays 100% identical! |
| **6-Dot Task Customization (`⋮⋮`)** | `TaskRowView.swift` (`NotionGripButton` with `restingOpacity: 0.0`) | Strictly hover-only (`0.0` opacity at rest) — ultra-clean editorial look. | **Gap:** `0.0` opacity grip never appears on touch! Users must know to long-press for `.contextMenu`. | Keep `restingOpacity: 0.0` on hover-capable rows, **plus** support **single-tap row selection** (briefly revealing the 6-dot button) and **long-press context menu** (`Customize…`, `Focus 25m`, period options) for zero-friction touch access. |

---

#### C. macOS Version & Gatekeeper / Notarization Reality (2025/2026)

Apple tightened Gatekeeper significantly starting in **macOS 15 Sequoia** and maintained those strict rules in **macOS 26 Tahoe**:

- **The old Control-Click → "Open" shortcut is GONE.** Unsigned or ad-hoc signed binaries downloaded from the internet receive the `com.apple.quarantine` extended attribute and are blocked outright on double-click.
- Taskaty's current [`scripts/build_app.sh`](../Taskaty/scripts/build_app.sh) signs with **ad-hoc signing** (`codesign --force --deep --sign - "${APP_BUNDLE}"`).

| Distribution Tier | Annual Cost | User Install Experience on Another Person's M1–M5 Mac | Required Steps for Eso |
| :--- | :--- | :--- | :--- |
| **Ad-Hoc Signed (Current)** | **$0** | Blocked on first launch (*"Apple could not verify Taskaty is free of malware"*). User must either:<br>1. Open **System Settings → Privacy & Security → Open Anyway** (available for ~1 hr after attempted launch) + Touch ID/password, **OR**<br>2. Run `xattr -cr /Applications/Taskaty.app` in Terminal. | None — `scripts/build_app.sh` + `scripts/create_dmg.sh` already produce a valid ad-hoc signed `Taskaty.dmg`. |
| **Developer ID + Apple Notarization** | **$99/yr** *(shared with iOS!)* | **Zero warnings.** Drag `Taskaty.app` to Applications, double-click, launches instantly on every M1–M5 Mac running macOS 14–26+. | Enable Hardened Runtime (`codesign --options runtime --timestamp --sign "Developer ID Application: ..."`), submit `Taskaty.dmg` via `xcrun notarytool submit --wait`, and run `xcrun stapler staple Taskaty.dmg`. |

---

## Part 2: Nearly Identical iOS Version (`Taskaty iOS`)

### 2.1 Code Sharing Audit Against Real `TaskatyCore`

A direct audit of all 17 Swift source files in `Sources/TaskatyCore/` (**4,128 lines of code**) proves that Taskaty was already architected cleanly for iOS:

| Module / Files | Line Count | Dependencies | iOS 17+ Portability |
| :--- | :---: | :--- | :--- |
| **9 Models** (`TaskItem`, `TaskPeriod`, `ProgressionStep`, `FocusSession`, `PreMidnightPrompt`, `DashboardModels`, `AppSettings`, `TaskTitleHistory`, `SocialModels` incl. Private 1:1 Reaction Isolation) | **1,411 LOC** | Pure `Foundation` | **100% compiles unchanged** |
| **6 Core Services** (`DashboardMetricsCalculator` 400-day analytics, `DayProgressCalculator`, `TaskPredictionEngine`, `TaskTextSanitizer`, `AvatarStorageManager`, `PersistenceManager`) | **1,264 LOC** | `Foundation`, `ImageIO`, `UniformTypeIdentifiers`, `#if canImport(Darwin)` | **100% compiles unchanged** *(add optional App Group container URL to `PersistenceManager` for Widget/Live Activity sharing)* |
| **`TaskStore.swift`** (rollover engine, 24h/custom timers, focus pulse, social store, private 1:1 reaction isolation) | **1,414 LOC** | `Foundation`, `Observation`, `#if canImport(AppKit)` *(already guarded!)* | **99.5% compiles unchanged** *(add 6-line `#if canImport(UIKit)` observer for `willEnterForegroundNotification` & `significantTimeChangeNotification`)* |
| **`LaunchAtLoginManager.swift`** | **39 LOC** | `ServiceManagement` (`SMAppService`) | **macOS-only** *(wrap in `#if os(macOS)` — <1% of `TaskatyCore`!)* |
| **Total `TaskatyCore`** | **4,128 LOC** | — | **~99.1% (`4,089 / 4,128` LOC) shared verbatim!** |

#### Extracting Shared SwiftUI Design Tokens (`TaskatyDesignSystem`)

Currently, `TaskatyStrings.swift` (`341 LOC`, full English + Arabic RTL localization) and `TaskatyPalette.swift` (`339 LOC`, Dark Obsidian / Warm Ivory + White / Ice Blue / Antho Terracotta Clay lighting) live in `Sources/Taskaty/DesignSystem/` and import **only `SwiftUI` + `TaskatyCore` (zero `AppKit`!)**.

Moving these pure-SwiftUI design files (`TaskatyPalette`, `TaskatyStrings`, `BacklitLighting`, `CheckCircleControl`, `PerimeterProgressRing`, `DashboardIconGlyph`, `TaskatyBrandIcon`) into a shared SPM library target (`TaskatyDesignSystem`) with `.platforms([.macOS(.v14), .iOS(.v17)])` means:
- **~90%+ of business logic, data models, localization, lighting tokens, and custom SwiftUI components are shared** between macOS and iOS.
- **Only thin iOS UI wrappers** (~10% new code) are needed: `TaskatyIOSApp` entry point, mobile navigation shell, touch gestures, and the `WidgetKit` / `ActivityKit` Dynamic Island extension target.

---

### 2.2 Native iOS Dynamic Island (`ActivityKit` + `WidgetKit` + `AppIntents`)

On iPhone 14 Pro, 15, 16, and 17+ models, Taskaty maps its signature macOS Dynamic Island directly into iOS's native **`ActivityConfiguration`** (`WidgetKit` + `ActivityKit`), preserving the exact Obsidian / Ice Blue / Antho visual language:

| Dynamic Island Region | Taskaty Visual & Functional Mapping | Technical Implementation |
| :--- | :--- | :--- |
| **`compactLeading`** | Glowing circular **Day Progress Ring** (or **25m Focus Pulse Ring** when a focus session is active), tinted with the user's selected emitter (`White`, `Ice Blue #86CEFF`, or `Antho #D97757`). | Miniature `Circle().trim(from: 0, to: progress)` with subtle radial glow matching `PerimeterProgressRing`. |
| **`compactTrailing`** | **Default mode:** Crisp monospaced **`X/Y`** task completion counter (e.g., `3/5`).<br>**Focus Pulse mode:** Live ticking countdown (e.g., `24:18`). | `Text("\(state.completed)/\(state.total)")` or native **`Text(timerInterval: state.focusRange, countsDown: true)`** (rendered at 60Hz by iOS itself with **zero** app/extension wakeups!). |
| **`minimal`** *(when another Live Activity shares the Island)* | Compact glowing day/focus ring with subtle center dot. | Single circular ring glyph keeping Taskaty's signature identity unmistakable at 22pt. |
| **`expanded` (Long-Press)** | **"Tasks for Today" interactive card:**<br>• Top leading/trailing: Today header + `X/Y` + remaining day/focus countdown.<br>• Bottom region: **Top 3–4 active Today tasks with REAL interactive check-off circles** + 25m Focus Pulse **Play / Pause / Stop** buttons! | Every check-circle and focus button uses **`Button(intent: ToggleTaskIntent(taskId: ...))`** and **`Button(intent: ToggleFocusIntent())`** conforming to **`LiveActivityIntent`** (iOS 17+ `AppIntents`). Tapping a circle updates the shared App Group JSON store and re-renders the Island **without opening the app!** |
| **Bonus Free Surfaces** | **Lock Screen Banner**, **StandBy Mode** (horizontal nightstand charging), and **Apple Watch Smart Stack**. | One `ActivityConfiguration` automatically renders on all three surfaces! |

#### Minimal Shared `ActivityAttributes` Sketch (Keeping Well Under 4 KB)

```swift
public struct TaskatyIslandAttributes: ActivityAttributes {
    public struct TaskSnapshot: Codable, Hashable, Identifiable {
        public let id: UUID
        public let title: String        // Truncated to ~40 chars
        public let isCompleted: Bool
    }

    public struct ContentState: Codable, Hashable {
        public var completedCount: Int
        public var totalCount: Int
        public var dayProgress: Double
        public var topTasks: [TaskSnapshot]   // Max 4 items -> keeps payload < 800 bytes!
        public var focusTaskTitle: String?
        public var focusEndDate: Date?
        public var isFocusPaused: Bool
        public var accentRaw: String          // "white" | "iceBlue" | "antho"
    }

    public var isArabic: Bool
}
```

#### Honest 2025/2026 Apple System Limits for `ActivityKit` (Verified Live)

Apple enforces hard OS-level constraints on Live Activities that Taskaty must design *around*, not fight:

1. **8-Hour Active Dynamic Island Cap (+ 4-Hour Lock Screen Window):**
   - A Live Activity automatically ends and leaves the Dynamic Island after **8 hours** if not renewed or ended. After ending, it can linger statically on the Lock Screen for up to **4 additional hours** (12 hours max total).
   - **Implication:** Taskaty cannot keep a single Live Activity running 24/7 uninterrupted without renewal.
2. **4 KB State Payload Cap:**
   - Static attributes + dynamic `ContentState` combined must stay under **4 KB** per update/push.
   - **Implication:** Send only lightweight top-4 task snapshots (`~600–800 bytes`), never the full 400-day archive or avatars.
3. **Foreground Start vs. iOS 18+ Push-to-Start:**
   - Locally, `Activity.request(...)` can **only** start a Live Activity while Taskaty is in the **foreground**.
   - Starting in **iOS 18+**, Apple supports **APNs Push-to-Start** (`pushType: .token` + push-to-start token), letting a lightweight server wake the Dynamic Island remotely in the morning even if the user hasn't opened the app yet (requires paid Apple Developer Program APNs key).
4. **No Hover & Lock-State Security:**
   - There is no hover on iPhone: tapping the compact Island opens Taskaty; **long-pressing** expands it.
   - Interactive `AppIntents` buttons (`ToggleTaskIntent`) are automatically disabled while the phone is locked until Face ID / passcode unlocks it, and disabled when mirrored to CarPlay.
5. **Smooth Morning & Mid-Day Renewal Strategy (Zero Friction):**
   - **Tier 1 (Zero-Server Default):** Automatically start/refresh the 8-hour Live Activity whenever the user opens Taskaty in the morning or taps a Focus Pulse; pair it with an **interactive `WidgetKit` Home Screen & Lock Screen widget** (which has **zero 8-hour expiry** and supports the exact same `ToggleTaskIntent` check-offs!).
   - **Tier 2 (Optional Pro Automation):** If enrolled in the `$99/yr` Apple Developer Program + BYO-Cloudflare Worker Cron, send one daily 8:00 AM + 4:00 PM **APNs Push-to-Start** payload to keep the Dynamic Island fresh through the entire 16-hour waking day automatically!

---

### 2.3 UI & Ergonomics Parity on iPhone

Keeping the iOS app **visually and emotionally unmistakable as Taskaty** while feeling 100% native to one-handed iPhone ergonomics:

- **Left Sidebar (`Today` · `Dashboard` · `Connections` · `Profile & Settings`):**
  - Replaced with a **native edge-swipe drawer** (sliding smoothly from the leading edge, mirroring automatically in Arabic RTL!) plus a subtle top-leading menu glyph, keeping the main Today canvas completely uncluttered like macOS.
- **Balanced Wings Social Header (`AvatarOrbitHeaderView`):**
  - Dead-center frameless `52pt` user avatar at the top of Today—**zero frame at rest**.
  - **Tap or press-and-hold** fans up to 4 smaller (`36pt`) frameless friend circles symmetrically left & right alongside the outer `+` connect button (`uCode` hollow-to-color connect + Private 1:1 Reaction sheet). Tapping the center avatar while wings are fanned opens Profile.
- **6-Dot Task Customization (`TaskRowView`):**
  - On macOS, `NotionGripButton` (`⋮⋮`) appears strictly on hover (`restingOpacity: 0.0`).
  - On iOS: **Trailing swipe action** (`.swipeActions` → `Focus 25m` / `Customize` / `Delete`), **long-press `.contextMenu`**, and a subtle low-opacity (`0.22`) trailing `⋮⋮` tap target that opens the exact `TaskCustomizationPopover` presented as a clean medium detent `.sheet`.
- **Full Theme, Typography & RTL Parity:**
  - Exact Obsidian Dark / Warm Ivory Light + White / Ice Blue / Antho Terracotta Clay lighting (`TaskatyPalette`).
  - Editorial Serif headings + monospaced tabular counters.
  - Full Arabic RTL layout mirroring (`\.layoutDirection`, `.rightToLeft`) reusing `TaskatyStrings.swift`.

---

### 2.4 iOS Distribution & Cost Reality (2025/2026 Verified)

| Option | Cost | Pros | Critical Caveats |
| :--- | :--- | :--- | :--- |
| **Free Personal Team (Xcode USB Sideload)** | **$0** | Great for building & testing UI locally in iOS Simulator and on Eso's personal iPhone. | **Expires every 7 days** (must redeploy via Xcode weekly). Max 10 App IDs. **NO App Groups** (blocks interactive `LiveActivityIntent` from writing back to the main app's store!), **NO Push Notifications**, **NO TestFlight**, **NO App Store**. |
| **Apple Developer Program** | **$99 / year** | **1-year signing**, **App Groups** (required for interactive Dynamic Island check-offs!), **APNs Push-to-Start**, **TestFlight** (up to 10,000 testers / friends), **App Store** public release — **AND includes macOS Developer ID Notarization at no extra cost!** | Requires yearly renewal; App Store review (~24–48h) for public releases. |

> **Verdict for Eso:** Build and prototype `Taskaty iOS` for `$0` in Xcode Simulator first; the moment Eso wants daily personal use with interactive Dynamic Island check-offs (App Groups), friends on TestFlight, or zero-warning macOS M1–M5 `.dmg` notarization, **one single `$99/yr` Apple Developer Program membership unlocks both platforms together.**

---

## Part 3: Nearly Identical Windows 11 Version (`Taskaty Windows`)

### 3.1 2026 Tech Stack Comparison Matrix

Evaluated specifically for Taskaty's requirements: ultra-lean background utility footprint, bespoke smoked-glass / Antho / Obsidian / Ice Blue backlit lighting, native Win32 Dynamic Island overlay, and crisp Arabic RTL typography.

| Tech Stack | Installer / Bundle Size | Idle RAM (Win 11) | Custom Lighting & Antho Visual Fidelity | Win32 Dynamic Island & Tray Control | Arabic RTL Support | Dev Effort for Parity | Cost |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **1. Tauri v2 (Rust + WebView2)** ⭐ *Recommended* | **~10–15 MB** *(reuses OS-built-in WebView2)* | **~50–100 MB** *(keep 1 shared WebView bundle / lazy routes to avoid multi-window RAM doubling)* | **10/10 — Pixel-identical.** CSS gradients, `backdrop-filter`, SVG `PerimeterProgressRing`, Editorial Serif web fonts, and spring physics recreate Taskaty 1:1. | **10/10 — Direct Rust Win32 API** (`windows` / `windows-sys` crates) for `WS_EX_NOACTIVATE`, DWM corners, `SHQueryUserNotificationState`, and native `@tauri-apps/api/tray`. | **10/10 — Native browser `dir="rtl"`**, HarfBuzz Arabic shaping, logical CSS (`margin-inline-start`). | **Lowest** (fastest path to exact macOS visual twin). | **$0** |
| **2. WinUI 3 / Windows App SDK (C# / .NET 9–10 NativeAOT)** | **~20–55 MB** *(trimmed NativeAOT)* | **~50–90 MB** | **8/10** — Strong Fluent/Mica & Win2D shaders, but bespoke smoked-glass blooms and custom perimeter rings take more XAML/Composition boilerplate. | **9/10** — Direct Win32 P/Invoke (`SetWindowLong`, `DwmSetWindowAttribute`), though transparent layered WinUI 3 overlays require extra Win32 host plumbing (`WindowEx` / DirectComposition). | **9/10** — `FlowDirection.RightToLeft` supported across controls. | **Medium–High** (full UI + logic rewrite in C#/XAML). | **$0** |
| **3. Swift on Windows (`swift-winrt` / `swift-winui`)** | **~35–70+ MB** *(Swift runtime DLLs + WinAppSDK)* | **~60–110 MB** | **6/10** — **NO SwiftUI on Windows!** UI must still be written against WinUI 3 via generated WinRT bindings. | **7/10** — Possible via Win32 C interop, but tooling is CMake-heavy. | **8/10** — Inherits WinUI 3 RTL. | **Very High** *(see honest 2026 reality check below).* | **$0** |
| **4. Flutter Desktop (Windows)** | **~15–30 MB** | **~40–75 MB** | **9/10** — Custom Skia/Impeller shaders nail Antho lighting and animations cleanly. | **6/10** — Multi-window transparent non-activating top overlays require fragile C++ runner / `desktop_multi_window` hacks. | **9/10** — `Directionality(textDirection: .rtl)`. | **Medium–High** (full rewrite in Dart + custom C++ Win32 runner). | **$0** |
| **5. Electron** | **~60–90 MB compressed** *(120–200+ MB unpacked)* | **~150–400+ MB** | **10/10** — Same CSS/SVG fidelity as Tauri v2. | **8/10** — Native addons (`node-ffi` / C++ N-API) needed for low-level Win32 hooks; heavier runtime. | **10/10** — Native Chromium RTL. | **Low** — Same UI code as Tauri, but **3–4× RAM & 8–10× bundle size**. | **$0** |

#### Honest 2026 Reality Check on Swift on Windows (`swift-winrt`)
- **What IS true in 2026:** Swift on Windows has matured significantly under the official **Swift.org Windows Workgroup** (Swift 6.x toolchain installable via `winget`, VS Code LLDB DAP debugging), and pure-Foundation Swift logic like `TaskatyCore` *can* compile on Windows.
- **What is NOT true:** **Apple's SwiftUI does NOT exist on Windows.** Projects like `swift-winrt` and `swift-winui` (pioneered by The Browser Company and community projects like `Swift WinUI Gallery`) project **WinUI 3**, not SwiftUI. Production builds heavily migrate from SwiftPM to **CMake** to work around `lld-link` debug/symbol-export ceilings, and developers still hit Windows DLL path ordering and static-linking papercuts.
- **Conclusion:** Porting Taskaty's ~1,500 lines of deterministic domain logic (tasks, midnight/24h rollover, 400-day metrics, Private 1:1 Reactions) into **Rust** inside **Tauri v2** is dramatically cleaner, faster to ship, produces a ~12 MB binary, and unlocks pixel-identical visual parity with Taskaty macOS.

---

### 3.2 Building a True Windows 11 "Dynamic Island"

Unlike macOS laptops, Windows 11 laptops and monitors do not have a standardized physical screen notch API—which actually gives Taskaty **full creative freedom** to float a crisp, unobtrusive pill anchored dead-center at the top of the primary monitor, proven in production by 2025/2026 open-source Windows Dynamic Island projects such as **`warpirate/pillar-dynamic-island-for-windows`** (built on **Tauri v2 + Rust + React**!), **`vezironi/windows-dynamic-island`** (.NET/WPF), **`White-Wolf-dv/Had-Island`** (`WS_EX_NOACTIVATE` liquid-glass overlay), and **`WinOrbit` / `BrimDeck`**.

#### Exact Win32 + DWM Architecture (Rust Backend in Tauri v2)

1. **Frameless, Non-Activating Top-Center Pill (`CreateWindowExW` / `SetWindowLongPtrW`):**
   - Apply extended window styles:
     - **`WS_EX_TOPMOST`** — floats cleanly above all normal windows.
     - **`WS_EX_TOOLWINDOW`** — hides the Dynamic Island from the Windows Taskbar and `Alt+Tab` switcher.
     - **`WS_EX_NOACTIVATE`** + intercept `WM_MOUSEACTIVATE` returning **`MA_NOACTIVATE`** — hovering, checking off a task, or pausing a 25m Focus Pulse **never steals keyboard focus** from Word, VS Code, browsers, or games!
     - *(Mirroring macOS `DynamicIslandPanel.allowsKeyboardInput`:)* Temporarily remove `WS_EX_NOACTIVATE` **only** when the user clicks `+ Quick Add` to type a new task, then restore focus to the previous foreground `HWND` (`GetForegroundWindow` → `SetForegroundWindow`) immediately on submit or dismiss.
2. **DWM Rounded Corners & Transparent Shadow Gutter (`dwmapi.dll`):**
   - Use transparent frameless WebView2 (`transparent: true`, `decorations: false`, `shadow: false`) paired with **`DwmSetWindowAttribute`** (`DWMWA_WINDOW_CORNER_PREFERENCE = DWMWCP_ROUND`) and CSS/SVG drop shadows inside transparent gutters—replicating macOS's unclipped `PerimeterProgressRing` bloom cleanly.
3. **Low-Overhead DPI-Aware Pointer Proximity Tracking (`user32.dll` + `shcore.dll`):**
   - Declare **Per-Monitor DPI Awareness v2** (`DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2`) in the app manifest so 100%, 125%, 150%, 175%, 200%, and 250% scaling and mixed-DPI multi-monitor setups compute exact physical-to-logical pixels cleanly.
   - A tiny Rust background task queries **`GetCursorPos`** + **`MonitorFromPoint`** + **`GetMonitorInfoW`** at low overhead (~20 Hz idle, ramping to 60 Hz only when the cursor enters the top 100px band of the active/primary monitor) — **zero global DLL injection, zero antivirus false positives**.
   - On dwell (`100ms`), expand the transparent host window to `356 × dynamicHeight` logical px and trigger the CSS spring animation into the **"Tasks for Today" card + 25m Focus Pulse + Perimeter Progress Ring**.
4. **Automatic Fullscreen Video & Game Suppression (`shell32.dll`):**
   - Poll **`SHQueryUserNotificationState`** before showing or hovering the island.
   - Automatically suppress/hide the Dynamic Island when Windows reports:
     - `QUNS_RUNNING_D3D_FULL_SCREEN` (DirectX/Vulkan fullscreen games)
     - `QUNS_PRESENTATION_MODE` (PowerPoint / Keynote / screen sharing)
     - `QUNS_BUSY` (fullscreen YouTube / Netflix / media players)
5. **Zero Interference with Windows 11 Snap Layouts & Window Titlebars:**
   - Windows 11 Snap Layouts trigger on hovering the **top-right Maximize button**, and browser tabs occupy the **top-left**.
   - Anchoring the collapsed Taskaty pill dead-center (`~96 × 24` logical px, tucked `4px` from the top edge) leaves both the top-left tab strip and top-right window caption buttons completely untouched.
   - While collapsed, set `WS_EX_TRANSPARENT` outside the tight pill bounds (or shrink the `HWND` strictly to the `96 × 24` pill rect, exactly like macOS `collapsedFrame`) so mouse clicks everywhere else pass straight through to underlying apps!
6. **Persistent Windows System Tray (`Shell_NotifyIconW` / `@tauri-apps/api/tray`):**
   - Intercept the main window's `CloseRequested` event (`api.prevent_close(); window.hide();`) so clicking **X** minimizes Taskaty to the System Tray—keeping the Dynamic Island, 25m Focus Pulse, and midnight/24h rollover timers alive in the background, mirroring macOS `AppDelegate.applicationShouldTerminateAfterLastWindowClosed -> false`!
   - Right-click tray menu mirrors macOS `MenuBarController.swift`: `Completed X/Y`, `Open Taskaty`, `New Task`, `Show/Hide Dynamic Island`, `Launch at Startup` (Windows Registry `HKCU\...\Run` or MSIX `StartupTask`), and `Quit Taskaty`.
7. **Memory Discipline Tip for Tauri v2:**
   - Because each separate Tauri `WebviewWindow` spins up its own WebView2 renderer context (`~50–100 MB`), **destroy or suspend the Main Window WebView when hidden to tray** (or keep only the tiny Dynamic Island WebView resident in background, re-opening the Main Window on demand) to hold background RAM around **~45–70 MB**!

---

### 3.3 Zero-Cost Windows Distribution & SmartScreen Reality (2025/2026 Verified)

| Distribution Channel | Cost | Windows SmartScreen Behavior | Pros & Caveats (2026 Reality) |
| :--- | :--- | :--- | :--- |
| **Microsoft Store (MSIX Package)** ⭐ *Best Free Path* | **$0** *(Microsoft eliminated both the $19 individual & $99 company dev fees globally!)* | **ZERO SmartScreen Warnings!** Microsoft automatically re-signs uploaded MSIX packages with Microsoft's trusted root certificate. | Verify identity once with government ID + selfie at `storedeveloper.microsoft.com`. Supports **automatic background updates** AND clean **`winget install <StoreID>`** (`msstore` source) with zero certificate maintenance! |
| **GitHub Releases (`.msi` / `.exe`) + `winget-pkgs`** | **$0** | **Triggers blue SmartScreen screen** (*"Windows protected your PC / Unknown publisher"*) on every new unsigned release because Mark-of-the-Web + fresh SHA-256 hash = zero reputation. | Easy for technical users and mirrors Taskaty's macOS GitHub Releases workflow, **but** unsigned installers can fail `winget-pkgs` automated `Validation-Shell-Execute` tests if SmartScreen pops during silent test install. |
| **Azure Trusted Signing (now *Artifact Signing*)** | **$9.99/mo** Basic *(5,000 sigs/mo)* or **$99.99/mo** Premium | Eliminates "Unknown Publisher" blocks on direct GitHub `.exe`/`.msi` downloads *(new hashes may still build brief telemetry reputation)*. | **Major April 2025+ Restriction:** Microsoft restricted new Public Trust onboarding heavily—most new accounts require a verifiable **organization with 3+ years history in the US or Canada**; Individual Developer onboarding is frequently unavailable/greyed out for new accounts outside narrow criteria. |
| **Traditional Commercial Code Signing (OV / EV Cert)** | **~$200–$500/yr** *(requires FIPS HSM / USB token)* | Eliminates SmartScreen blocks (fastest with EV). | Expensive and clunky for CI/CD compared to Microsoft Store's free MSIX signing. |

> **Verdict for Eso:** Publish `Taskaty Windows` as an **MSIX on the Microsoft Store for `$0`** (automatic Microsoft signing, zero SmartScreen warnings, auto-updates, `winget` ready), and optionally mirror an unsigned `.msi`/portable `.zip` on GitHub Releases with a clear README note for users who prefer direct downloads.

---

## Part 4: Unified Cross-Platform Sync & Actionable Roadmap

### 4.1 Why BYO-Cloudflare Vault Beats iCloud for macOS + iOS + Windows

Apple's iCloud / CloudKit works nicely between macOS and iOS, **but locks Windows out** (CloudKit Web Services requires awkward browser OAuth tokens, lacks native background sync on Windows, and ties Taskaty to a paid `$99/yr` Apple Developer entitlement just to sync a single task).

By contrast, the **BYO-Cloudflare Vault** architecture (detailed in [`zero-cost-sync-backup-research.md`](./zero-cost-sync-backup-research.md) and [`social-plan.md`](./social-plan.md)) uses standard **HTTPS + JSON** over Eso's own free-tier **Cloudflare Workers + D1** *(strictly avoiding Cloudflare R2, which still requires a credit card in 2026, and Workers KV, which caps free writes at 1,000/day)*:

```text
┌───────────────────────────┐   ┌───────────────────────────┐   ┌───────────────────────────┐
│   Taskaty macOS (M1–M5)   │   │       Taskaty iOS         │   │    Taskaty Windows 11     │
│   Swift · URLSession      │   │   Swift · URLSession      │   │  Tauri v2 · Rust reqwest  │
│   TaskatyCore (JSON)      │   │   TaskatyCore (AppGroup)  │   │   Rust Sync Engine (JSON) │
└─────────────┬─────────────┘   └─────────────┬─────────────┘   └─────────────┬─────────────┘
              │                               │                               │
              └───────────────────────┬───────┴───────────────────────┬───────┘
                                      ▼  HTTPS + Client-Side E2EE     ▼
                       ┌─────────────────────────────────────────────┐
                       │  BYO-Cloudflare Vault ($0 / No Credit Card) │
                       │  • Cloudflare Worker (REST Sync + uCode)    │
                       │  • Encrypted Hot State & <=1MB Avatar BLOB  │
                       │    Chunks (Cloudflare D1 — 5 GB free)       │
                       │  • Private 1:1 Reaction Relay (D1)          │
                       └─────────────────────────────────────────────┘
```

**Why this unlocks true 3-platform harmony at `$0/mo`:**
1. **Identical Canonical JSON Schema:** `TaskItem`, `ProgressionStep`, `AppSettings`, `DashboardModels` 400-day completion records, and `SocialModels` (including strict **Private 1:1 Reaction Isolation** where reactions are scoped strictly to `(senderId, recipientId)` pairs) serialize as clean, platform-neutral JSON—already defined in `Sources/TaskatyCore/Models/`.
2. **Offline-First & Instant:** Every platform writes atomically to local disk first (zero lag on check-off or Dynamic Island tap), then pushes/pulls delta snapshots over HTTPS when online.
3. **Zero Vendor Lock-In:** A Windows 11 user can connect with an iPhone or MacBook friend via `uCode` and send Private 1:1 Reactions seamlessly across OS boundaries—impossible with iCloud-only sync.

---

### 4.2 Phased Cross-Platform Execution Roadmap

#### Phase A: Apple Silicon M1–M5 Single-Binary Polish *(1–2 days · `$0`)*
- Keep the single `arm64` (`minos 14.0`) build pipeline (`scripts/build_app.sh` + `scripts/create_dmg.sh`).
- Apply the 5 runtime polish items identified in Part 1:
  1. Tighten `.wideNotch` `collapsedLocalHitRect` horizontal bleed to `0pt` so 13" M2–M4 Air menu bars never lose adjacent clicks.
  2. Make `.noCutout` floating pill adapt cleanly to live menu bar height (`screen.frame.maxY - screen.visibleFrame.maxY`).
  3. Add multi-monitor Display preference (`Built-in Cutout` vs `Follow Cursor`).
  4. Add touch-friendly fallbacks for M5 Pro OLED (`AvatarOrbitHeaderView` press-and-hold/tap-toggle Balanced Wings; `TaskRowView` tap-select/contextMenu for 6-dot customization; `14pt` perimeter ring touch band).
  5. *(Optional whenever ready)* Enroll in `$99/yr` Apple Developer Program and add `notarytool` + `stapler` to `scripts/create_dmg.sh` for zero-warning installs on all M1–M5 Macs.

#### Phase B: Nearly Identical `Taskaty iOS` *(2–3 weeks · `$0` to prototype, `$99/yr` for App Groups / TestFlight / App Store)*
1. **Week 1 — Shared SPM Refactor:**
   - Update `Package.swift` platforms to `[.macOS(.v14), .iOS(.v17)]`.
   - Wrap `LaunchAtLoginManager.swift` (`39 LOC`) in `#if os(macOS)` and add the 6-line `#if canImport(UIKit)` foreground/time-change observer in `TaskStore.swift`.
   - Extract `TaskatyPalette`, `TaskatyStrings`, `BacklitLighting`, `CheckCircleControl`, and `PerimeterProgressRing` into shared `TaskatyDesignSystem`.
   - Add App Group container support to `PersistenceManager.swift`.
2. **Week 2 — iOS App Shell & Parity Views:**
   - Build iOS edge-swipe sidebar drawer, Today list with swipe/long-press customization, Balanced Wings touch-fan header, 400-day Dashboard, Connections (`uCode`), and full Obsidian / Ice Blue / Antho + Arabic RTL themes.
3. **Week 3 — Native iOS Dynamic Island (`ActivityKit` + `WidgetKit`):**
   - Implement `TaskatyIslandAttributes`, `ToggleTaskIntent` / `ToggleFocusIntent` (`LiveActivityIntent`), interactive expanded task check-offs, `Text(timerInterval:countsDown:)` focus countdown, and interactive Home/Lock Screen widget fallback (bypassing the 8-hour Live Activity cap).

#### Phase C: Nearly Identical `Taskaty Windows` *(3–5 weeks · `$0` via Microsoft Store MSIX)*
1. **Week 1 — Rust Core & Sync Schema:**
   - Scaffold Tauri v2 workspace (`src-tauri` in Rust + lightweight Vite/React/TypeScript frontend).
   - Port `TaskatyCore` deterministic logic (tasks, midnight/24h/custom-hour rollover, progressions, 400-day metrics, predictions, Private 1:1 Reactions) + BYO-Cloudflare Vault HTTPS sync client into Rust.
2. **Week 2–3 — Pixel-Identical Taskaty UI:**
   - Recreate Obsidian Dark / Warm Ivory Light + White / Ice Blue / Antho Terracotta Clay CSS tokens, smoked-glass backlit lighting, Editorial Serif headings, Balanced Wings avatar header, 6-dot customization popover, and full `dir="rtl"` Arabic mirror.
3. **Week 4 — Native Windows 11 Dynamic Island & System Tray:**
   - Implement the frameless `WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE` pill, `DWMWA_WINDOW_CORNER_PREFERENCE`, Per-Monitor DPI v2 cursor tracking, `SHQueryUserNotificationState` fullscreen/game suppression, and persistent System Tray (`@tauri-apps/api/tray`).
4. **Week 5 — Packaging & Free Zero-SmartScreen Release:**
   - Package as **MSIX**, register a free Individual Microsoft Store Developer account (`$0`), and publish to Microsoft Store (auto-signed by Microsoft → zero SmartScreen warnings + `winget` support) alongside GitHub Releases.

---

### 4.3 Concise Decision Choices for Eso

Before starting implementation, four simple decisions lock in the exact execution path:

1. **Apple Developer Program (`$99/yr`) — Now or Later?**
   - **Option A (Recommended when ready to ship iOS or share macOS broadly):** Enroll once (`$99/yr`) to unlock **both** zero-warning macOS M1–M5 Notarization **and** iOS App Groups (interactive Dynamic Island check-offs) + TestFlight + App Store.
   - **Option B (`$0` right now):** Complete Phase A (M1–M5 runtime polish) + build `Taskaty iOS` in Xcode Simulator + ship `Taskaty Windows` via free Microsoft Store MSIX first, delaying the `$99/yr` spend until iOS hits physical-device daily testing.
2. **Which Platform Ships First After Phase A?**
   - **Option A (`Taskaty iOS` first):** Fastest win (~99% of `TaskatyCore` already written in Swift; native Dynamic Island on iPhone).
   - **Option B (`Taskaty Windows` first):** Best if Eso or close friends use Windows 11 daily right now and want `$0` zero-warning Microsoft Store distribution immediately.
3. **iOS Morning Dynamic Island Renewal Style:**
   - **Option A (Zero-Push Simplicity):** Auto-start Live Activity on morning app open + always-on interactive Lock/Home Screen `WidgetKit` fallback.
   - **Option B (Always-Fresh 16h Island):** Add a 30-line Cloudflare Worker scheduled Cron firing APNs Push-to-Start at 8:00 AM and 4:00 PM *(requires `$99/yr` Apple Developer Program)*.
4. **Windows 11 Distribution Target:**
   - **Option A (Recommended):** **Microsoft Store MSIX (`$0`, zero SmartScreen warnings)** + optional GitHub Releases mirror.
   - **Option B:** GitHub Releases `.msi`/`.exe` only (`$0`, with documented SmartScreen *"More info → Run anyway"* guidance).

---

## Verified 2025/2026 References

### Apple Silicon, macOS Cutouts & Gatekeeper
- Apple Newsroom — *Redesigned MacBook Pro with OLED Multi-Touch Display, Dynamic Island, and M5 Pro / M5 Max* (Oct 2026): https://www.apple.com/newsroom/
- Apple Developer Documentation — `NSScreen.auxiliaryTopLeftArea` & `NSScreen.safeAreaInsets`: https://developer.apple.com/documentation/appkit/nsscreen/auxiliarytopleftarea
- Apple Support — *Safely open apps on your Mac* (Gatekeeper tightening in macOS Sequoia 15 & Tahoe 26+): https://support.apple.com/en-us/102445
- Apple Developer Documentation — *Notarizing macOS software before distribution*: https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution

### iOS Dynamic Island (`ActivityKit`, `WidgetKit`, `AppIntents`) & Developer Program
- Apple Developer Documentation — *Displaying live data with Live Activities* (8-hour active Dynamic Island cap, +4-hour Lock Screen window, 4 KB payload limit): https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities
- Apple Developer Documentation — *Starting and updating Live Activities with ActivityKit push notifications* (iOS 18+ Push-to-Start): https://developer.apple.com/documentation/activitykit/starting-and-updating-live-activities-with-activitykit-push-notifications
- Apple Developer Documentation — `LiveActivityIntent` & interactive `Button(intent:)` (iOS 17+ `AppIntents`): https://developer.apple.com/documentation/appintents/liveactivityintent
- Apple Developer Program — *Choosing a Membership* (`$99/yr` unified macOS + iOS vs free Personal Team limits): https://developer.apple.com/support/compare-memberships/

### Windows 11 Stacks, Win32 Dynamic Island & Free Zero-SmartScreen Distribution
- Tauri v2 Documentation — *System Tray, Transparent Windows & WebView2*: https://v2.tauri.app/learn/system-tray/
- Microsoft Learn — *Win32 `SHQueryUserNotificationState` (fullscreen/game/presentation suppression)*: https://learn.microsoft.com/en-us/windows/win32/api/shellapi/nf-shellapi-shqueryusernotificationstate
- Microsoft Learn — *DWM `DWMWA_WINDOW_CORNER_PREFERENCE` (Windows 11 rounded corners)*: https://learn.microsoft.com/en-us/windows/apps/desktop/modernize/apply-rounded-corners
- Microsoft Learn — *Extended Window Styles (`WS_EX_TOPMOST`, `WS_EX_TOOLWINDOW`, `WS_EX_NOACTIVATE`)*: https://learn.microsoft.com/en-us/windows/win32/winmsg/extended-window-styles
- Microsoft Windows Developer Blog — *Free Individual & Company Microsoft Store Developer Registration & Automatic MSIX Signing*: https://blogs.windows.com/windowsdeveloper/
- Microsoft Learn — *Azure Artifact Signing (formerly Trusted Signing) Pricing & Public Trust Onboarding Restrictions (April 2025+)*: https://learn.microsoft.com/en-us/azure/artifact-signing/overview
- Microsoft `winget-pkgs` — *Windows Package Manager Community Manifest Submission Guidelines*: https://github.com/microsoft/winget-pkgs
- Swift.org — *Swift on Windows & Windows Workgroup*: https://www.swift.org/documentation/articles/getting-started-with-swift-on-windows.html
- Reference Open-Source Windows Dynamic Island Implementations:
  - `warpirate/pillar-dynamic-island-for-windows` (Tauri v2 + Rust): https://github.com/warpirate/pillar-dynamic-island-for-windows
  - `vezironi/windows-dynamic-island` (.NET/WPF + `SHQueryUserNotificationState`): https://github.com/vezironi/windows-dynamic-island
  - `White-Wolf-dv/Had-Island` (`WS_EX_NOACTIVATE` overlay): https://github.com/White-Wolf-dv/Had-Island

### Zero-Cost Cross-Platform Sync (`BYO-Cloudflare Vault`)
- Cloudflare Docs — *Workers & D1 Free Tier Limits (5 GB storage, 5M reads/day, 100k writes/day, no credit card)*: https://developers.cloudflare.com/d1/platform/limits/
