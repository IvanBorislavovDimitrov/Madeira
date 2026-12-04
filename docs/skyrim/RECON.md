# Phase 0 recon: Madeira as of the cloned commit

- Fork: https://github.com/IvanBorislavovDimitrov/Madeira (parent `willfaust/Madeira`, GPL-3.0-or-later)
- Base commit: `fbad430410b4075192166172447c859714726de9` (2026-11-12, "Update FFmpeg to 7.1.5 (#607)")
- Latest upstream release: v0.2.0 (2026-11-04)
- Submodules: FEX `1dc6ed49` (ios-port-2607), wine `ddf92bab` (madeira-lgpl), dxmt `3d62913b` (ios-port), madeira-dock `67780ba9` (main)
- Target device: **iPhone 16e** (A18 with 6 CPU cores and a 4-core GPU, 8 GB RAM)
- Mac: Apple M3, 16 GB, macOS 27.2, Xcode 27.0 (27A266a), 154 GB free

The repo is the "large" version the plan anticipated: it includes Steam sign-in and install through
Madeira Dock, GOG sign-in and download, per-game settings, controllers, Steam Cloud and save backups.

## 1. Supported devices and iOS; does the iPhone 16e qualify?

- README: **iOS 26 or later** is "the only version Madeira currently runs on reliably"; the deployment
  target is 17.0 and the JIT helper's is 26.0. Development happens on recent Pro iPhones.
- No model list. The related `maksym-chubatyuk/win` app on Madeira's runtime says that 8 GB or more
  (iPhone 15 Pro, the 16 series, the 17 series) is recommended. That includes the 16e.
- **Verdict: the 16e qualifies on iOS 26.x or 27.x.** Two caveats compared with the plan's
  assumptions:
  - **8 GB, not 12 GB.** The iOS memory limit (jetsam) sits well below physical RAM. Expect Skyrim SE
    to be memory-bound, so the Phase 4 risk "killed with no crash log" is the most likely blocker.
    Madeira's swap tier (below) is the main mitigation.
  - **4-core GPU** (the iPhone 16 has 5). The Phase 4 target of 30 fps at 720p is less likely; plan
    to use Madeira's lower render resolutions (944×656 "light").
- **Still needed from you:** the exact iOS version on the 16e. Automatic updates must stay off.

## 2. How JIT is enabled and what breaks it (docs/JIT.md)

- iOS only allows JIT while a debugger is attached. Madeira sends a bundled `madeira-jit.js` script
  through either:
  - **StikDebug** + LocalDevVPN + a pairing file. Madeira opens `stikdebug://enable-jit` with its
    PID and waits up to 90 s for `CS_DEBUGGED` and a live debugger.
  - **Built-in StikJIT** (iOS 26+). It needs a pairing file. On **iOS 27 Madeira can pair the
    iPhone itself** (Settings › Privacy & Security › Developer Mode › "Pair with Madeira"), so no Mac
    is needed.
- **Play** enables JIT itself if it is off.
- What breaks it:
  - Enabling JIT from StikDebug's own app list: it detaches before the JIT pool exists.
  - A missing or invalid pairing file after an iOS update or device reset.
  - LocalDevVPN being off.
  - A missing Developer Disk Image.
  - Running inside LiveContainer or the simulator (Built-in StikJIT only).

## 3. The iOS memory limit

- Entitlements in the app: `increased-memory-limit`, `extended-virtual-addressing`, `allow-jit`,
  `get-task-allow`.
- The **Memory+** badge in Settings shows whether the signed app actually carries
  `increased-memory-limit` (docs/LIBRARY.md "Memory+ status"). Without it, games die early
  ("Madeira Dock stopped"; issue #256).
  - In #256 a free Apple ID worked once the capability was enabled on the App ID.
  - We sign with Xcode automatic signing and an explicit bundle ID, so Xcode should add both
    capabilities.
  - **Verify in Phase 1** that a free account gets both; `extended-virtual-addressing` may need a
    paid team.
- **Swap tier**: Settings › Memory & sync, Off/1/2/4 GB (`swap-mb` in `Documents/madeira.cfg`).
  - Coverage: classic (8 MB+), `blocks`, `wide`, or `broad` (whole reservations of 4 MB+).
  - This is the key lever for Skyrim on 8 GB.
- Performance overlay (in-game menu): memory footprint, JIT pool use, thermal state, battery.
- `MADEIRA_THERMAL_CAP`: drops to a 40/30 fps cap at serious or critical thermal state.

## 4. Steam sign-in and install; how games launch

- **Present.** Sign in to Steam from the library (docs/STEAM_SIGNIN.md, STEAM_LIBRARY.md).
- Owned games install and update in-app. They are started through **Valve's real Windows Steam
  client (Madeira Dock)**, so the Steam check is satisfied legitimately.
- GOG is also present (docs/GOG.md). It downloads GOG's Windows builds directly, without Galaxy, and
  GOG games run without sign-in.
- Games you add yourself: copy the folder into `Madeira › wine › drive_c` with Files, then tap **+**
  and pick the `.exe`.
- **Known Skyrim report: issue #425 "Skyrim won't launch"** (open, no replies).
  - Its log is an OCR'd screenshot and shows the Steam route: `[steamhost] … launch host-result=0`,
    `session-auth-test-result=0`, then `shutdown-begin` / `shutdown-complete`.
  - In other words, the Dock launch succeeded and the game process ended soon after.
  - It gives no device, settings or crash reason. This is the Phase 3 starting point.

## 5. Per-game settings, controllers, save backups

- **Per-game settings: present.**
  - The game details page sets resolution (from the device's list, including the screen's shape at
    944×656 or 1280×720 pixel counts), launch arguments and an FPS limit.
  - **Advanced › This game's config** takes lines that override `madeira.cfg` for that game.
- **Controllers: present.** Bluetooth pads through XInput, including PlayStation pads. Back+Start opens
  the in-game menu. There are also touch controls, which are out of scope.
- **Save backups: present.** Steam Cloud sync backs up anything it replaces (docs/STEAM_CLOUD.md),
  and `tools/backup-saves.sh` exists.

## 6. Logs, and pulling them to the Mac

- The app log is `Documents/madeira-log.txt`, and the previous session's is `madeira-log.prev.txt`.
- Wine, FEX (`[FEX-iOS]`), DXMT and steamhost lines all go to that one log. The in-app **Show live
  log** shows it.
- Settings has extended logging.
- `UIFileSharingEnabled` and `LSSupportsOpeningDocumentsInPlace` are on, so Documents is visible in
  Files and Finder.
- Pull it with `xcrun devicectl device copy from --device <udid> --domain-type appDataContainer
  --domain-identifier <bundle id> --source Documents/madeira-log.txt --destination …`.
  `scripts/skyrim/pull-logs.sh` will wrap this in Phase 1.

## 7. Missing toolchains and inputs (docs/BUILDING.md, tools/build-ipa.sh)

- `tools/build-ipa.sh` is the one-shot local build. It needs:
  - Homebrew packages: cmake, ninja, meson, pkg-config, autotools, bison, flex, sevenzip, llvm.
  - llvm-mingw 20260421, fetched by `tools/build/setup-llvm-mingw.sh`.
  - LLVM for iOS (`build/llvm-ios/build.sh`, commit `8dfdcc7b7`), a long build.
  - The Rust `aarch64-apple-ios` target (rppairing).
  - FreeType, fetched by its script.
- Optional or skippable:
  - Microsoft VC++ runtime DLLs: the app can download them from Microsoft on the device
    (VCRedist.swift).
  - Wine Mono: not needed for Skyrim.
  - Metal Shader Converter pkg: only needed to rebuild the converter, which is tracked.
- Use the **Debug** configuration. BUILDING.md says "Release builds have crashed the guest".
- CI (`.github/workflows/build.yml`) runs on a self-hosted `xcode-27` runner, so it won't run on our
  fork. We build locally.
- Signing: `DEVELOPMENT_TEAM = V8NU3FX3TL` and `MADEIRA_BUNDLE_IDENTIFIER = com.willfaust.madeora`
  must both be overridden with your team and a unique ID.

## 8. Reuse vs. add for the Skyrim launcher

| Plan screen | Already in Madeira | To add |
|---|---|---|
| First-run setup | Onboarding, Steam/GOG install, prefix creation, VC++ runtime fetch | Skyrim file verification, INI seeding from presets |
| Play | JIT + Memory+ readiness, Play enables JIT, exit report | Start `SkyrimSE.exe` directly with Skyrim-specific config lines |
| Graphics | Resolution, FPS limit, swap tier, per-game cfg | Skyrim INI presets (low/balanced) |
| Saves | Steam Cloud sync and backups | Skyrim `.ess` list with character and date |
| Controller | XInput pads, controller navigation | Binding layout view |
| Mods | — | Plugins.txt manager |
| Diagnostics | Live log, overlay, LogSummary | One-file bundle of log + INIs + cfg |

## 9. Other repos found (research, 2026-12-04)

- `maksym-chubatyuk/win`: an app around Madeira's runtime that also bundles Zink for OpenGL. Its
  memory-tier guidance is useful.
- `Louisdeb1/Madeira-external-storage`: a patch for USB/SSD external storage. It could help with
  the 16e's storage.
- `Arefaris/skyrim-ios`, `halc8312/skyrim-ios-preflight`: Skyrim **LE** (2011) ports by static
  recompilation of the game's own code.
  - **Not used.** They are a different engine approach (out of scope) and Arefaris unpacks SteamStub
    DRM, which the ground rules forbid.
  - Their findings are useful background for the Phase 4 fallback: a BC→ASTC texture path and lazy
    heap pages saving about 700 MB.

## Open questions for you

1. Exact iOS version on the iPhone 16e, and free storage.
2. Skyrim SE: Steam or GOG copy?
3. Apple ID: free or paid developer? This decides whether `extended-virtual-addressing` can be signed.
4. Is StikDebug already paired, or do we use Madeira's built-in pairing (iOS 27)?
5. Baseline D3D11 game for Phase 1 (Thumper, ULTRAKILL, or another you own).
