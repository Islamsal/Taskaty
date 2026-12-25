# Next App Update Notes

Notes saved for the next time updates are applied directly to the **Taskaty** macOS app.

## 1. Rename Light Mode Accent Option: "White Light" → "Dark Light" (Label Only)

- **When:** When the user selects **Light Mode** in **Settings**.
- **Change:** Update the label of the accent option directly beneath the theme selector from **"White Light"** to **"Dark Light"** (or equivalent clean wording confirming dark ink lighting on warm ivory).
- **Strict Constraint:** **Label / name change only.** Do **not** alter any Light Mode colors, shadows, blooms, or lighting values from what is currently implemented in `TaskatyPalette`.
- **Dark Mode:** Keep the label as **"White Light"** when **Dark Mode** is selected.
- **Ice Blue:** Keep **"Ice Blue"** unchanged in both modes.
- **Planned Target Files (when requested):**
  - `Sources/TaskatyCore/Models/AppSettings.swift` — add a theme-aware display title helper on `AccentLight` (e.g., `displayName(for themeMode: ThemeMode)`).
  - `Sources/Taskaty/Views/MainWindow/ProfileSettingsView.swift` — display the theme-aware label in the Light Style picker.
