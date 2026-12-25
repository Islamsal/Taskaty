# Taskaty

A minimalist, pure-Swift check-circle task manager for macOS with Dynamic Island check-ins, multi-step progressions, and a calm perimeter day-progress ring.

- **Author:** Eso ([esodevelops.com](https://esodevelops.com))
- **Repository:** [github.com/Islamsal/Taskaty](https://github.com/Islamsal/Taskaty)
- **License:** [Apache License 2.0](LICENSE) with mandatory attribution via [`NOTICE`](NOTICE)

---

## Features

- **Calm Daily Focus (`Today`)** — Centered first-launch canvas with time-of-day greeting, whisper-thin day-horizon line, inline quick-add composer (`⌘N`), and smooth transitions into the task list.
- **Dynamic Island Panel** — Native floating check-in surface that tucks cleanly beneath the MacBook notch / camera area and wraps active tasks in a continuous perimeter day-progress ring with a restrained outward-only hover glow (excluding the head circle). Click the ring to open the **Single-Slot Cycle Lens** for calm countdown inspection across `Today`, `24h`, and custom-hour timers.
- **Flexible Task Periods** — Set tasks to **This Day** (resets at local `12:00 AM`), **24 Hours** (rolls cleanly across midnight), or **Custom Hours** (`1–168h`), with pre-midnight handling for unfinished daily tasks.
- **Multi-Step Progressions** — Break larger outcomes into ordered check-circle milestones with live completion fraction tracking.
- **Local Predictive Input** — Learns privately on-device from tasks you create across days (never guesses on cold start) and displays pixel-aligned ghost-text completions accepted with `Tab` or `→` in both the main window and Dynamic Island quick-add.
- **Honest Analytics Dashboard** — Native SwiftUI `Dashboard` view (with a bespoke **Cadence Grid** menu icon) featuring an animated **Completion Ratio** circle graph (`This Week` / `This Month` / `This Year`), pure tabular records (`Total Completed`, `Progressions`, `24h Rescues`), auto-detected recurring task consistency, and a 52-week monochrome GitHub-style consistency heatmap — zero manual tags, zero guesswork, zero green.
- **Appearance & Lighting** — **Dark** (Obsidian) and **Light** (Warm Ivory) themes with **Pure White** or **Ice Blue** accent illumination, plus collapsible sidebar positioning (right or left).
- **Custom App Icon & Dock Themes** — 5 built-in icon geometries (`Perimeter Halo`, `Eclipse Disc`, `Progression Monolith`, `Horizon Island`, `Horology Aperture`) × 6 themes applied live to the macOS Dock.
- **Profile & Local Persistence** — Editable display name, lossless profile avatar with non-destructive crop/zoom framing, optional launch at login, and 100% local JSON persistence.

---

## Requirements

- **macOS 14.0 (Sonoma)** or later (compatible with Apple Silicon M1–M5 and Intel Macs built with Swift 5.10+)
- **Swift 5.10+** toolchain / Xcode Command Line Tools (`swift build`, `swift test`)

---

## Building from Source

### Run unit tests

```bash
swift test
```

### Build the `.app` bundle

```bash
./scripts/build_app.sh --release
```

This compiles `Taskaty` in release mode, assembles `dist/Taskaty.app` (with `Resources/AppIcon.icns` and `Resources/Info.plist`), ad-hoc code signs it, and prints architecture, minimum macOS version, and signature verification output.

Pass `--debug` for a debug build or `--regen-icon` to regenerate `Resources/AppIcon.icns` via `scripts/generate_icon.swift`.

### Create a distributable `.dmg`

```bash
./scripts/create_dmg.sh
```

This packages `dist/Taskaty.app` alongside an `/Applications` drop-link into `dist/Taskaty.dmg` and verifies the image with `hdiutil verify`.

---

## Project Structure

```text
Taskaty/
├── Package.swift
├── Prototypes/             # Self-contained offline HTML/CSS/JS design prototypes
│   ├── dashboard-icons.html
│   ├── dashboard-prototype.html
│   ├── dynamic-island-timer.html
│   ├── dynamic-island-timer-v2.html
│   ├── header-alignment-prototype.html
│   ├── icon-studio.html
│   ├── profile-orbit-icode-prototypes.html
│   └── tasks-page-themes.html
├── Resources/
│   ├── AppIcon.icns
│   └── Info.plist
├── Sources/
│   ├── Taskaty/
│   │   ├── App/            # AppDelegate, Dock icon manager, window & menu bar controllers
│   │   ├── DesignSystem/   # Palette, perimeter ring, lighting, check circle, icons
│   │   └── Views/          # Main window, Dashboard, Dynamic Island, Settings, Connections
│   └── TaskatyCore/
│       ├── Models/         # TaskItem, TaskPeriod, ProgressionStep, AppSettings, DashboardModels
│       └── Services/       # TaskStore, PersistenceManager, DayProgressCalculator, DashboardMetricsCalculator
├── Tests/
│   └── TaskatyCoreTests/   # Core model, persistence, avatar, day-progress, prediction, and dashboard tests
├── future updates/         # Roadmap notes & architecture research (not yet wired into the app)
│   ├── connectors.txt
│   └── friends-and-performance-sharing.md
└── scripts/
    ├── build_app.sh
    ├── create_dmg.sh
    └── generate_icon.swift
```

---

## License & Attribution

Taskaty is open-sourced under the **[Apache License, Version 2.0](LICENSE)**.

You are free to use, modify, redistribute, and promote Taskaty for personal, commercial, or promotional purposes — **provided that you retain the [`LICENSE`](LICENSE) and [`NOTICE`](NOTICE) files** and clearly reference both:

- **Repository:** [https://github.com/Islamsal/Taskaty](https://github.com/Islamsal/Taskaty)
- **Author & Portfolio:** Eso — [https://esodevelops.com](https://esodevelops.com)

See [`NOTICE`](NOTICE) for the exact Section 4(d) attribution terms.
