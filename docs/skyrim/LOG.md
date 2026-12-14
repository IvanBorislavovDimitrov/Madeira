# Skyrim on iPhone 16e: experiment log

Each entry records the hypothesis, the single change made, and the result with the relevant log lines.

## 2026-12-04 — Phase 0 recon

- Forked willfaust/Madeira to IvanBorislavovDimitrov/Madeira; cloned at `fbad430` with submodules.
- Host: Apple M3 16 GB, macOS 27.2, Xcode 27.0 (27A266a).
- Target: iPhone 16e (A18, 4-core GPU, 8 GB).
- No code changes. Findings in RECON.md.

## 2026-12-04 — Phase 0 gate answers

- iPhone 16e on the latest iOS (27.x), 40 GB free.
- Skyrim SE on Steam, so the route is Steam inside Madeira (Madeira Dock).
- Free Apple ID (Personal Team).
- JIT: Madeira's built-in StikJIT with in-app pairing (iOS 27). StikDebug is not needed.
- Baseline: no owned D3D11 game. Use Madeira's bundled `cube-x64.exe` (in `arm64ec-windows/`), an
  x86-64 D3D11 program on the same FEX → Wine → DXMT path. It's free and needs no store.

## 2026-12-04 — Phase 1 toolchain

- Homebrew: cmake, ninja, meson, pkg-config, autoconf, automake, libtool, bison, flex, sevenzip,
  llvm, rustup.
- Rust: cargo 1.100.1 (stable) + target aarch64-apple-ios.
- llvm-mingw 20260421 via `tools/build/setup-llvm-mingw.sh` (inside build-ipa.sh).
- VC++ runtime: `tools/build/prepare-vcruntime.sh` (inside build-ipa.sh). The DLLs are not committed.
- Full log: `../buildlogs/build-ipa.log`.
- Signing: Personal Team, Xcode automatic signing, unique bundle ID (in the git-ignored
  `scripts/skyrim/local.env`).
- `deploy.sh` reports whether increased-memory-limit and extended-virtual-addressing made it into
  the signature.
- If the free team refuses EVA, rerun with `ENTITLEMENTS=minimal`. Skyrim SE is 64-bit, and EVA
  only matters for WoW64.

## 2026-12-04 — Phase 1 build and signing

- `tools/build-ipa.sh` succeeded in 66 min (real 3995 s) on the M3 and produced `dist/Madeira.ipa`
  (215 MB, unsigned).
- Signing with the free Personal Team:
  - Hypothesis: a free team can sign every entitlement Madeira asks for.
  - Result: **rejected.** Xcode said: "Personal development teams … do not support the Extended
    Virtual Addressing capability".
  - Change: `ENTITLEMENTS=minimal` drops EVA from `Madeira.entitlements` for the build only. A trap
    restores the file.
  - A first attempt overrode `CODE_SIGN_ENTITLEMENTS` on the command line. That applied the app's
    entitlements to the JIT helper and memory-host extensions too, which failed: "Entitlement
    increased-memory-limit not found …".
- The signed profile grants `increased-memory-limit` and `get-task-allow`. So Memory+ is expected
  green, and JIT works through the attached debugger. `allow-jit` is not in iOS development
  profiles; the debugger route doesn't need it.
- EVA is lost, so the WoW64 (32-bit) guest window is limited. That doesn't affect Skyrim SE
  (x86-64). The Phase 4 fallback to 2011 Skyrim (32-bit) would need a paid team.
- Deploy command from here on: `ENTITLEMENTS=minimal scripts/skyrim/deploy.sh`

## 2026-12-04 — Phase 1 install

- Installed com.ivandimitrov.madeira-skyrim on the iPhone 16e with devicectl. Signed with the free team; the profile expires 7 days from the build.

## 2026-12-10 — Deploys and 7-day renewal through Orchestrator

- `deploy.sh` saves every build to `app/DerivedData-signed/deployed/Madeira.app` (the snapshot).
  `--renew` moves the cached profiles aside, gets new ones from an incremental `xcodebuild`, and
  re-signs the snapshot's extensions and app with them. It does not rebuild what gets installed.
- Verified: after `--renew`, the app, JIT helper and memory host profiles all expire on 2026-12-17.
  `codesign --verify --deep --strict` passes.
- Orchestrator commit 534041f adds the optional `ios.build`, `ios.app` and `ios.renew` fields.
  Madeira's entry is in `~/.config/orchestrator/local-projects.json` (local path, keepAlive every 3
  days plus nightly at 02:00 when the phone is reachable on Wi-Fi).

## 2026-12-10 — Steam Cloud upload fails for Skyrim saves

- Symptom (phone): Steam Cloud page shows "Steam did not accept a save file", with 9 saves not synced
  and 162 the same on both sides.
- Upstream willfaust/Madeira has nothing newer than `fbad430` (our base), so there is no upstream fix.
- Log (`logs/skyrim/20261210-215435`): `app=489830 upload file=1/5 bytes=6822375 parts=0 http=
  committed=0`. `Cloud.ClientBeginFileUpload` returns no upload parts for a 6.8 MB save. Nothing is
  sent, so the commit is refused.
- Cause of the confusing message: the call drops the response header's EResult, so a refusal looks
  like "0 parts". The cloud holds 166 Skyrim saves, roughly 1.1 GB, so the quota may be full
  (unconfirmed).
- Change: begin-file and commit calls now keep the EResult. A refusal logs `begin-upload refused
  eresult=N quota-files=a/b quota-bytes=c/d` from `Cloud.ClientGetAppQuotaUsage`. The UI then says
  either that the game's Steam Cloud is full, or gives the EResult.
- Next: Sync now on the phone, pull logs, and read the EResult and quota line.
- Result (phone, after ef6756d8): "Steam Cloud is full (166 of 1000 files, 999 MB of 1 GB)". Confirmed.
- Second problem: Madeira never deleted cloud files. Choosing "Keep this device's saves" for saves
  missing on the device only marked them `deleted:<sha>` and left them in the cloud, so deleting
  saves in the game could not free the quota.
- Change (user chose this): the sync plan now deletes cloud saves marked `deleted:<sha>` that are
  unchanged in the cloud. Each cloud copy goes to Steam Cloud Backups first, then
  BeginAppUploadBatch (files_to_delete) runs, then Cloud.ClientDeleteFile (is_explicit_delete),
  then CompleteAppUploadBatch. Deletes run before uploads. A deleted file's baseline entry is
  dropped, so a later save with that name (e.g. autosave1) counts as new.
- Change (user asked "delete the oldest and override with the newest"): before an upload,
  `makeCloudRoom` reads the quota. If the uploads won't fit, it deletes the oldest cloud saves that
  are identical on the device (kind `.same`, sorted by cloud time) until they fit, with a 1 MB
  margin. No backup is made because the device keeps them, and their baseline SHA stays, so they
  are not uploaded again. Turn it off with `MADEIRA_STEAM_CLOUD_ROTATE=0`. The log shows
  `make-room ... evict=N fits=1`, and the page shows "deleted its N oldest to make room".
- Verified on the phone (22:10): 4 left-gone saves and the 2 oldest were deleted (eresult=1), then
  5 new saves uploaded (http 201, committed=1). The cloud now has 165 saves, the same on both sides.
- UX: the sync showed nothing for about 30 s while backing up and deleting. New steps now show
  progress: "Checking Steam Cloud space…", "Saving cloud copies… n of N" and "Removing old saves
  from Steam Cloud: n of N".
- Git: all work is now on `main` (fast-forward from `phase-1-baseline`; upstream had nothing new).

## 2026-12-14 — Renewal blocked by Apple's App ID limit

- Upstream willfaust/Madeira: nothing new (main `fbad430`, release v0.2.0); fork `main` matches.
- Orchestrator keep-alive failed: "Your maximum App ID limit has been reached. You may create up to
  10 App IDs every 7 days." Free-team App IDs expire 7 days after they are made, and making one
  again counts. Madeira's IDs (made Dec 4) expired Dec 11. At 04:53, `MemoryHost` took the last
  slot; the app and `JITHelper` were refused at 04:53, 04:57 and 05:01.
- Weekly use: Madeira 3, Cuddleberry 2, Find Product 1, Homesearch 1, Electrician 1. LiveContainer
  added 6 on Dec 12 (`livecontainer`, `LiveProcess`, `SideStoreSupport`, `LiveContainerShared`,
  `LiveContainerSwiftUI`, `SwiftASN1`).
- The phone is unaffected: build 1546, profile valid until 2026-12-17 19:50. The snapshot is intact.
- Fixes: a failed signing now puts back the profiles it moved aside (deploy.sh and Orchestrator)
  and names the App ID limit. Orchestrator backs off keep-alive for that team for 6 h instead of
  every 30 min. The Dec 10 app and JITHelper profiles were put back in Xcode's cache by hand.
