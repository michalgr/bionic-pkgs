# pkgs/default.nix
# Package collection for bionic-pkgs evaluated against targetPackages.

{ targetPkgs }:

targetPkgs.lib.makeScope targetPkgs.newScope (self: {
  # Core Compatibility Libraries & Shims
  bionic = targetPkgs.bionic;
  llvmSrc = targetPkgs.buildPackages.callPackage ./libs/llvm/src.nix { };
  tblgen = targetPkgs.buildPackages.callPackage ./libs/llvm/tblgen.nix {
    inherit (self) llvmSrc;
  };
  libllvm = self.callPackage ./libs/llvm/libllvm.nix { };
  libclang = self.callPackage ./libs/llvm/libclang.nix { };
  libpcap = self.callPackage ./libs/libpcap { };
  pcre2 = self.callPackage ./libs/pcre2 { };
  libevent = self.callPackage ./libs/libevent { };
  oniguruma = self.callPackage ./libs/oniguruma { };
  libffi = self.callPackage ./libs/libffi { };
  libedit = self.callPackage ./libs/libedit { };
  readline = self.callPackage ./libs/readline { };
  sqlite = self.callPackage ./libs/sqlite { };
  xz = self.callPackage ./libs/xz { };
  zstd = self.callPackage ./libs/zstd { };
  bzip2 = self.callPackage ./libs/bzip2 { };
  cereal = self.callPackage ./libs/cereal { };
  elfutils = self.callPackage ./libs/elfutils { };
  openssl = self.callPackage ./libs/openssl { };
  expat = targetPkgs.expat;
  gmp = targetPkgs.gmp;
  mpfr = targetPkgs.mpfr;
  ncurses = self.callPackage ./libs/ncurses { };

  # Build Support Utilities
  verify-flags = self.callPackage ./build-support/verify-flags { };
  make-archive = self.callPackage ./build-support/make-archive { };
  makeArchive = self.make-archive;
  runtime-archive = self.callPackage ./build-support/runtime-archive { };
  runtimeArchive = self.runtime-archive;

  # Diagnostics & System Tracing
  strace = self.callPackage ./diagnostics/strace { };
  lldb = self.callPackage ./diagnostics/lldb { };
  gdb = self.callPackage ./diagnostics/gdb { };
  tcpdump = self.callPackage ./diagnostics/tcpdump { };
  iperf3 = self.callPackage ./diagnostics/iperf3 { };
  lsof = self.callPackage ./diagnostics/lsof { };
  nmap = self.callPackage ./diagnostics/nmap { };
  jdwpy = self.callPackage ./diagnostics/jdwpy { };

  # Tracing & Kernel Diagnostics
  libbpf = self.callPackage ./tracing/libbpf { };
  bcc = self.callPackage ./tracing/bcc { };
  bpftrace = self.callPackage ./tracing/bpftrace { static = false; };
  bpftrace-static = self.callPackage ./tracing/bpftrace { static = true; };

  # Reversing & Binary Analysis
  radare2 = self.callPackage ./reversing/radare2 { };
  rizin = self.callPackage ./reversing/rizin { };

  # Runtime Environments & Interpreters
  python3 = self.callPackage ./runtime/python3 { };

  # Core Unix Utilities
  curl = self.callPackage ./core/curl { };
  socat = self.callPackage ./core/socat { };
  htop = self.callPackage ./core/htop { };
  tmux = self.callPackage ./core/tmux { };
  jq = self.callPackage ./core/jq { };

  # Bundled Archives
  sysroot = self.callPackage ./bundles/sysroot {
    packages = [
      self.bpftrace
      self.lldb
      self.gdb
      self.python3
      self.strace
      self.elfutils
      self.radare2
      self.rizin
      self.bcc
      self.curl
      self.socat
      self.htop
      self.tcpdump
      self.iperf3
      self.lsof
      self.nmap
      self.tmux
      self.jq
      self.jdwpy
    ];
  };

  bpftrace-static-archive = self.callPackage ./bundles/bpftrace-static-archive { };
})
