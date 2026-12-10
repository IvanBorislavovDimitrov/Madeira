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
