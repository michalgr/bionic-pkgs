# Project Roadmap

This document outlines the phased development roadmap for `bionic-pkgs`.

---

## 🎯 Phase 1: Core Infrastructure & Flake Matrix (Completed)
- [x] Initial architectural design & document suite.
- [x] Implement `flake.nix` with multi-target (`aarch64-android`, `x86_64-android`) matrix generators across standard hosts (`aarch64-linux`, `x86_64-linux`, `aarch64-darwin`).
- [x] Setup Nixpkgs cross-compilation baseline wrappers and Bionic shim overlay (`lib/bionic-compat.nix`).
- [x] Implement ADB deployment helpers (`nix run .#push-<target>-<pkg>`) with staging directory creation and launcher scripts.
- [x] Configure GitHub Actions workflow for CI matrix building.

---

## 🛠 Phase 2: Initial Core Tooling (Diagnostics, Reversing & Python)
Port, patch, and verify initial priority packages for `aarch64-android` (`arm64-v8a`) and `x86_64-android`:
- [x] **`pkgs/android/diagnostics/` (System Diagnostics & Tracing)**:
  - [x] `pkgs/android/diagnostics/strace`: Full syscall decoding, MPERS support, and verified live on Android devices.
- [x] **`pkgs/android/runtime/` & `pkgs/android/libs/` (Python 3 Runtime & Shared Libraries)**:
  - [x] `pkgs/android/runtime/python3`: Standalone minimal CLI runtime for Android.
  - [x] `pkgs/android/libs/libffi`: Cross-compiled for Bionic to support Python `ctypes` (essential for dynamic C library interaction and memory inspection without APK wrappers).
  - [x] `lib/sysroot`: Unified Android / API 34 Bionic libc & NDK r27 sysroot with built-in shims and platform stubs (`libz.so`, `liblog.so`, `libandroid.so`, etc.).
  - [x] `pkgs/android/libs/xz`: Cross-compiled XZ Utils compression library (`liblzma`) and CLI tools (`xz`, `unxz`, `xzcat`, `lzma`) for Android.
  - [x] `pkgs/android/libs/zstd`: Cross-compiled Zstandard compression library (`libzstd`) and CLI tools (`zstd`, `unzstd`, `zstdcat`, `zstdmt`) for Android.
  - [x] `pkgs/android/libs/bzip2`: Cross-compiled bzip2 compression library (`libbz2`) and CLI tools (`bzip2`, `bunzip2`, `bzcat`) for Android.
  - [x] `pkgs/android/libs/readline`: Cross-compiled GNU Readline library for Android (Bionic).
  - [x] Supporting optional libraries: `pkgs/android/libs/openssl`.
  - [x] `pkgs/android/libs/libevent`: Event notification library for tmux.
  - [x] `pkgs/android/libs/pcre2`: Perl-compatible regular expressions library.
  - [x] `pkgs/android/libs/oniguruma`: Regular expression library for jq.
  - [x] `pkgs/android/libs/elfutils`: Minimalistic ELF manipulation (`libelf`, `eu-readelf`, `eu-nm`, `eu-strip`, etc.) and DWARF debugging (`libdw`, `libasm`) suite.
- [x] **`pkgs/android/reversing/` (Disassembly & Binary Analysis)**:
  - [x] `pkgs/android/reversing/radare2`: Standalone binary analysis framework.
  - [x] `pkgs/android/reversing/rizin`: Reverse engineering framework and command-line disassembler.
- [x] **`pkgs/android/core/` (Core Unix CLI Utilities)**:
  - [x] `pkgs/android/core/htop`: Interactive terminal process viewer cross-compiled for Android Bionic.
  - [x] `pkgs/android/core/socat`: Multipurpose relay tool for Android IPC, UNIX domain sockets, and TCP/UDP forwarding.
  - [x] `pkgs/android/core/curl`: Cross-compiled cURL with OpenSSL 3 TLS and Zstandard support for Android.
  - [x] `pkgs/android/core/tmux`: Terminal multiplexer with multi-pane session persistence (with `pkgs/android/libs/libevent`).
  - [x] `pkgs/android/core/jq`: Command-line JSON processor with Oniguruma (`pkgs/android/libs/oniguruma`) regex support for Android.

---

## 🔬 Phase 3: eBPF Tracing & Advanced Debuggers
- [x] **`pkgs/android/tracing/` & Kernel Diagnostics**:
  - [x] `pkgs/android/tracing/bcc`: BPF Compiler Collection.
  - [x] `pkgs/android/tracing/bpftrace`: High-level kernel dynamic tracing language and runtime.
  - [x] `pkgs/android/tracing/libbpf`: Core BPF object loader library.
- [x] **`pkgs/android/diagnostics/` (Debuggers)**:
  - [x] `pkgs/android/diagnostics/gdb`: GDB & `gdbserver` cross-compiled for Bionic with Python 3 scripting support.
  - [x] `pkgs/android/diagnostics/lldb`: LLVM native target debugger & `lldb-server`.

---

## ⚡ Phase 4: Extended Tools & Legacy 32-bit ABI Support
- [ ] Legacy 32-bit Android ABI support (`armv7a-android`, `i686-android`) via custom Bionic sysroot bootstrap.
- [x] Port additional diagnostic & networking utilities:
  - [x] `pkgs/android/diagnostics/tcpdump`: Network packet analyzer and live capture suite (with `pkgs/android/libs/libpcap`).
  - [x] `pkgs/android/diagnostics/lsof`: Full list open files utility with socket & IPC tracking.
  - [x] `pkgs/android/diagnostics/nmap`: Network discovery, port scanning, Ncat, and Nping suite.
  - [x] `pkgs/android/diagnostics/iperf3`: Active network bandwidth and throughput measurement tool.

---

## 🤖 Phase 5: Developer Experience, ADB Automation & Modular Test Framework
- [x] Implement `nix run .#push-<target>-<pkg>` ADB push helpers with runtime dependency closure synchronization and launcher wrapper.
- [x] `devShells` featuring cross-compilers, ADB binaries, and environment variables.
- [x] Modular on-device test framework (`tests/lib/`, `tests/tools/`, `tests/test-integration.sh`, `tests/run-device-tests.sh`) with codified tests for ported packages (`strace`, `python3`, `radare2`, `rizin`, `elfutils`, `bpftrace`, `bcc`, `lldb`).
- [x] 2-tier CI testing matrix: Tier 1 Fast Smoke with single emulator instance (`strace`, `elfutils`, `python3` via `.github/workflows/fast-smoke.yml`), Tier 2 Full Sysroot Integration runner (`.github/workflows/ci.yml` & `scripts/ci-emulator-test.sh`), and unified Audit workflow (`.github/workflows/audit.yml`).
- [x] Enable Cachix binary cache substituters for prebuilt package distribution.
- [x] Automated GitHub Releases publishing tested sysroot and static tool bundles on tag and main push.
