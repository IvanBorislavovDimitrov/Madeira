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
