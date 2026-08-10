# Token Usage for Claude — Handoff

macOS menu bar app that shows Claude Code token usage (5-hour session + 7-day
weekly), reading the same rate-limit data Claude Code's `/usage` reports. This is
a native SwiftUI rewrite of an earlier SwiftBar + Python widget. **Target: Mac App Store.**

## Identity / locations

| | |
|---|---|
| Repo | `github.com/sim-vibe/ClaudeUsage` (origin/main) — repo name still says ClaudeUsage |
| Local path | `~/Developer/TokenUsage` |
| App Store Connect | Apple app ID **`6773230249`** · Team **Gwangseop Shim** (personal account) |
| Bundle ID | `com.simvibe.ClaudeUsage` — **App Store identity, do NOT change** (also keyed to the saved folder-access bookmark) |
| User-facing name | "Token Usage for Claude" (`CFBundleDisplayName` + App Store listing name) |
| Bundle / executable / `PRODUCT_NAME` | **`Token Usage`** → bundle is `Token Usage.app` |
| Xcode project / target / scheme | `TokenUsage` |
| Copyright | `Copyright © 2026 Keyz. All rights reserved.` |
| Support email | `support@keyz.dev` (Contact Us → mailto) |

## How it works (architecture)

1. **Onboarding** — sandboxed apps can't read `~/.claude`, so the user grants it
   once via `NSOpenPanel` → security-scoped bookmark (`BookmarkManager`,
   persisted in UserDefaults). Panel opens pre-pointed at `~/.claude`; one click.
2. **Hook install** — `HookInstaller` writes `~/.claude/widgets/save_rate_limits.sh`
   (pure bash + `plutil`, **no python3** — python3 is absent on Macs without Xcode
   CLT) and sets `statusLine` in `~/.claude/settings.json`.
3. **Hook fires on every Claude Code API response**: (a) saves `rate_limits.json`,
   (b) prints `5h:X% | 7d:Y%` → shown in Claude Code's own input status line.
4. **App** reads `rate_limits.json` via `FileWatcher` + the bookmark, draws progress
   bars in a `.window`-style `MenuBarExtra`.
5. **Demo mode** (`loadDemoData`) shows sample data with no Claude Code present —
   for App Store reviewers and curious users. "Exit" returns to onboarding.

## Build & run (local, any machine)

Requires **Xcode** + **xcodegen**. The `.xcodeproj` and `build/` are gitignored and
regenerated:

Requires **Xcode** + **xcodegen**. `project.yml` is configured for **App Store**
distribution (`CODE_SIGN_STYLE=Automatic`, `ENABLE_HARDENED_RUNTIME=YES`,
`ASSETCATALOG_COMPILER_APPICON_NAME=AppIcon`), so a **local** build on a machine
with no Apple account must override those at the CLI:

```bash
brew install xcodegen
cd ~/Developer/TokenUsage
xcodegen generate
xcodebuild -project TokenUsage.xcodeproj -scheme TokenUsage -configuration Debug \
  -derivedDataPath build \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="-" \
  CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=YES \
  ENABLE_HARDENED_RUNTIME=NO build
open "build/Build/Products/Debug/Token Usage.app"
```

`CODE_SIGN_IDENTITY="-"` = ad-hoc "Sign to Run Locally"; sandbox + security-scoped
bookmarks work on the same machine. On a machine **with** the Apple account, drop
the overrides and just set `DEVELOPMENT_TEAM` (see "Remaining"). (First-ever Xcode
use on a machine may need `xcodebuild -runFirstLaunch`.)

To re-test onboarding after granting once, clear the saved bookmark:
```bash
defaults delete "$HOME/Library/Containers/com.simvibe.ClaudeUsage/Data/Library/Preferences/com.simvibe.ClaudeUsage" claudeDirectoryBookmark
killall cfprefsd
```

## Status — DONE

- Native rewrite, verified end-to-end on the original dev Mac (build + install +
  live data + auto-refresh). Latest commit `b1d9f17`, pushed to `origin/main`.
- **Merge resolved** — the repo had diverged into two parallel branches:
  *(a)* App Store assets/config + app icon (`Assets.xcassets/AppIcon.appiconset`,
  Automatic signing, hardened runtime), and *(b)* the native UI / plutil / demo
  rewrite. Merged taking the better side per concern; `.xcodeproj` is now
  gitignored (xcodegen is the single source of truth).
- **App icon** — Icon Composer source at `Sources/TokenUsage/AppIcon.icon`
  (layered, Liquid Glass on macOS 26). Xcode compiles it into `Assets.car` and
  generates the legacy `AppIcon.icns` fallback for macOS 13-25.
- **Name unified** — project, target and scheme are all `TokenUsage`;
  `PRODUCT_NAME = "Token Usage"`. Display/App Store name is "Token Usage for
  Claude". Only the bundle ID and the GitHub repo still read `ClaudeUsage`.
- `plutil` hook (python3 dependency removed).
- `used_percentage` decoded as **Double** — Claude Code sends fractional values;
  Int decoding silently dropped the whole payload.
- Fully **English** UI + local time zone (`CFBundleDevelopmentRegion=en`).
- `.window` `MenuBarExtra`: progress bars render, sharp text, native hover-highlight
  rows (`MenuRowButtonStyle`), left-aligned to section titles.
- Footer: **Refresh** ("Refreshing…" feedback + "Updated h:mm:ss") / **About** /
  **Contact Us** / **Quit**.
- **About** popup: robot icon, name, version, copyright, full-width OK button;
  window sized to content (`fittingSize`) with `animationBehavior = .none` so it
  opens centered with **no jitter**.
- **Onboarding**: robot icon, 2-line copy, 1-click Allow panel (uses
  `realHomeDirectory()` via `getpwuid` so it points at the *real* `~/.claude`, not
  the sandbox container; rolls back the bookmark on install failure), "Preview with
  sample data" + "Install Claude Code", Exit-demo back to onboarding.
- **Menu bar icon settings** (1.1.0) — *Animate icon* (off stops the 1s timer
  entirely and rests on frame 0, the grounded pose) and *Monochrome icon*
  (template rendering, so it follows the menu bar's light/dark appearance).
  Shown as **switches**, not checkmark rows: a leading checkmark is the native
  menu idiom but needs a checkmark column, which would indent the whole footer
  out of line with the 14pt section titles above; switches keep the labels
  aligned and read as state rather than as commands (Wi-Fi/Bluetooth menus do
  the same), and `Toggle` carries the checkbox role and on/off value for
  VoiceOver for free. They appear **both** in the footer and in the
  "Setup complete" panel — the icon is already visible in that state, so its
  settings have to be reachable there too.
  Persisted in `UserDefaults`; *Animate icon* seeds from Reduce Motion on first
  launch and is **written back immediately**, since `didSet` does not fire for
  assignments in `init` and the setting would otherwise re-derive from System
  Settings on every launch. `usageBody` sits in a `TimelineView(.periodic)`
  because the 5h-expiry state is derived from the current time and used to ride
  on the animation timer's 1s publishes.
  The monochrome frames are the same silhouettes with the **eyes punched out to
  transparent** — template rendering keeps only the alpha channel, so opaque eyes
  would flatten into a featureless blob. Regenerate with
  `Art/robot/make_mono_frames.py` if the art ever changes.
- **`FileWatcher`** auto-refresh: the hook updates `rate_limits.json` via `mv`
  (atomic inode swap). Two things are required for live updates in the sandbox and
  both are in place: (1) hold security-scoped access for the watcher's lifetime
  (`BookmarkManager.beginAccess/endAccess`) — otherwise `open(O_EVTONLY)` gets EPERM
  and the watch never establishes (symptom: data loads once at launch, then only
  updates on manual Refresh); (2) watch the **parent directory** (stable inode),
  not the file, so the atomic replace is seen as a directory write.

## Remaining — for App Store

Must be done on a machine signed into the Keyz/simvibe **Apple Developer account**
(the original dev Mac had none). The app icon and signing config already exist in
the repo, so the work is now mostly account-side:

**App Store Connect record already set up** (app ID `6773230249`): name/subtitle/
description/keywords, 2 screenshots, support+marketing+privacy URLs, price (free,
175 countries), privacy ("no data collected", published), age 4+, category
Developer Tools. So only the build upload remains:

1. **Signing** — open in Xcode, select Team **Gwangseop Shim** so `DEVELOPMENT_TEAM`
   is set. The project is already `CODE_SIGN_STYLE=Automatic` +
   `ENABLE_HARDENED_RUNTIME=YES`, so no project edits needed.
2. **Archive → Distribute → App Store Connect → Upload** (Release builds automatically).
3. **Attach the build for review** — after upload (~5–10 min):
   `https://appstoreconnect.apple.com/apps/6773230249/distribution/macos/version/inflight`
   → pick the build in the **Build** section → **Submit for Review**.
4. **Review risk** — reviewers won't have Claude Code → demo mode covers it; the App
   Review note should say "requires Claude Code CLI; use *Preview with sample data*";
   keep "for Claude" naming + a non-affiliation note (Anthropic trademark).
5. **Optional UX** — App Group container so the hook writes data the app reads with
   zero permission (drops the folder-grant dialog for reads). Needs an App Group
   entitlement tied to the Apple account.

> **Support email = `support@keyz.dev`** (decided). The app's Contact Us already
> uses it; update the App Store Connect support contact (currently
> `ccusage@icloud.com`) to match before submitting.

## Machine-local (NOT in the repo)

- On the original dev Mac the old SwiftBar+Python widget was backed up to
  `~/ClaudeUsage-backup-<timestamp>/` with `RESTORE.sh`. Other machines won't have it.
- Real data requires **Claude Code installed and active** to populate `rate_limits.json`.

## Key files

| File | Role |
|---|---|
| `Sources/TokenUsage/TokenUsageApp.swift` | App entry; `.menuBarExtraStyle(.window)` |
| `Sources/TokenUsage/MenuBarLabel.swift` | Menu bar icon (`RobotIcon`, base64 color + monochrome frames) + "Start"/percent label |
| `Sources/TokenUsage/MenuContentView.swift` | Dropdown: sections, progress bars, footer, `MenuRowButtonStyle` |
| `Sources/TokenUsage/OnboardingView.swift` | Onboarding + `NSOpenPanel` grant |
| `Sources/TokenUsage/AboutView.swift` | About popup + its window (`AboutPanel`) |
| `Sources/TokenUsage/HookInstaller.swift` | Installs `plutil` hook + patches `settings.json` |
| `Sources/TokenUsage/BookmarkManager.swift` | Security-scoped bookmark for `~/.claude` (`withAccess` for reads; `beginAccess`/`endAccess` for the long-lived watcher) |
| `Sources/TokenUsage/FileWatcher.swift` | Watches the `widgets/` dir (holds access) → live updates |
| `Sources/TokenUsage/RateLimitsModel.swift` | State + load/refresh/demo |
| `Sources/TokenUsage/AppIcon.icon` | App icon, Icon Composer source (`AppIcon`) |
| `Art/` | Source art that is *not* a build input (menu bar robot frames) |
| `Info.plist` / `project.yml` | Bundle config / xcodegen spec (`.xcodeproj` is generated, gitignored) |
