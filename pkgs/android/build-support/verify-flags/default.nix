# pkgs/android/build-support/verify-flags/default.nix
# Dry-run toolchain verification package that logs and asserts canonical Android Bionic flags.
#
# Both C ($CC) and C++ ($CXX) invocations are checked at two layers:
# 1. Wrapper driver arguments (via NIX_DEBUG=1), confirming cc-wrapper forwards canonical flags
#    such as -nostdlibinc, -fno-emulated-tls, -mtls-dialect=gnu (x86_64), and -z max-page-size=16384
#    even when Clang's driver translates or duplicates them.
# 2. Resolved Clang -### backend invocations (-cc1 and ld.lld), confirming those flags actually
#    take effect: -nostdsysteminc and __BIONIC_NO_PAGE_SIZE_MACRO are present, host include paths
#    ("/include", "/usr/include", "/usr/local/include") and -femulated-tls (plus -enable-tlsdesc
#    on x86_64) are absent, and ld.lld receives the 16 KB page-size flags and $ORIGIN/../lib runpath.

{ stdenv, lib }:

let
  # Driver-level compiler flags that cc-wrapper must forward verbatim to clang / clang++.
  requiredWrapperCompilerFlags = [
    "-nostdlibinc"
    "-fno-emulated-tls"
    "-D__BIONIC_NO_PAGE_SIZE_MACRO"
  ]
  ++ lib.optionals stdenv.hostPlatform.isx86_64 [
    "-mtls-dialect=gnu"
  ];

  # Exact linker flag tokens that cc-wrapper must forward via -Wl,... arguments.
  requiredWrapperLinkerFlags = [
    "max-page-size=16384"
    "common-page-size=16384"
    "$ORIGIN/../lib"
  ];

  # Resolved tokens expected in Clang's -### (-cc1 / ld.lld) dry-run output.
  requiredDryRunTokens = [
    ''"-nostdsysteminc"''
    ''"-D" "__BIONIC_NO_PAGE_SIZE_MACRO"''
    ''"-z" "max-page-size=16384"''
    ''"-z" "common-page-size=16384"''
    ''"-rpath" "\$ORIGIN/../lib"''
  ];

  # Resolved tokens that must not appear in Clang's -### (-cc1 / ld.lld) dry-run output.
  forbiddenDryRunTokens = [
    ''"-femulated-tls"''
    ''"/include"''
    ''"/usr/include"''
    ''"/usr/local/include"''
  ]
  ++ lib.optionals stdenv.hostPlatform.isx86_64 [
    ''"-enable-tlsdesc"''
  ];
in
stdenv.mkDerivation {
  pname = "verify-flags";
  version = "1.0.0";

  dontUnpack = true;

  buildPhase = ''
    mkdir -p "$out"

    run_dry_run() {
      local label="$1"
      local debug_level="$2"
      local compiler="$3"
      local src="$4"
      local out_bin="$5"
      local log_file="$6"

      if ! NIX_DEBUG="$debug_level" "$compiler" -### "$src" -o "$out_bin" 2> "$log_file"; then
        echo "ERROR: [$label] compiler dry-run failed ($compiler -### $src)" >&2
        cat "$log_file" >&2
        return 1
      fi
    }

    assert_wrapper_flags() {
      local label="$1"
      local wrapper_log="$2"
      local failures=0
      local flag
      local wl_tokens

      # cc-wrapper prints each forwarded argument on its own two-space-indented line.
      for flag in ${lib.escapeShellArgs requiredWrapperCompilerFlags}; do
        if ! grep -Fxq -- "  $flag" "$wrapper_log"; then
          echo "ERROR: [$label] missing wrapper compiler flag: $flag" >&2
          failures=$((failures + 1))
        fi
      done

      # Split comma-delimited -Wl arguments into whole tokens so prefix collisions
      # (e.g. max-page-size=163840) cannot satisfy exact flag checks.
      wl_tokens=$(grep -E '^  -Wl' "$wrapper_log" | tr ',' '\n' | sed 's/\\$//' || true)
      for flag in ${lib.escapeShellArgs requiredWrapperLinkerFlags}; do
        if ! grep -Fxq -- "$(printf '%q' "$flag")" <<< "$wl_tokens"; then
          echo "ERROR: [$label] missing wrapper linker flag: $flag" >&2
          failures=$((failures + 1))
        fi
      done

      return $((failures > 0 ? 1 : 0))
    }

    assert_dry_run_tokens() {
      local label="$1"
      local dry_run_log="$2"
      local failures=0
      local token

      for token in ${lib.escapeShellArgs requiredDryRunTokens}; do
        if ! grep -Fq -- "$token" "$dry_run_log"; then
          echo "ERROR: [$label] missing expected clang -### token: $token" >&2
          failures=$((failures + 1))
        fi
      done

      for token in ${lib.escapeShellArgs forbiddenDryRunTokens}; do
        if grep -Fq -- "$token" "$dry_run_log"; then
          echo "ERROR: [$label] unexpected clang -### token present: $token" >&2
          failures=$((failures + 1))
        fi
      done

      return $((failures > 0 ? 1 : 0))
    }

    verify_compiler() {
      local label="$1"
      local compiler="$2"
      local src="$3"
      local out_bin="$4"
      local dry_run_log="$5"
      local wrapper_log="$6"
      local failed=0

      run_dry_run "$label" 0 "$compiler" "$src" "$out_bin" "$dry_run_log" || return 1
      run_dry_run "$label" 1 "$compiler" "$src" "$out_bin" "$wrapper_log" || return 1

      echo "--- $label ---" >> "$out/flags.log"
      cat "$dry_run_log" >> "$out/flags.log"

      assert_wrapper_flags "$label" "$wrapper_log" || failed=1
      assert_dry_run_tokens "$label" "$dry_run_log" || failed=1

      if (( failed != 0 )); then
        echo "--- [$label] captured wrapper & clang -### log ---" >&2
        cat "$wrapper_log" >&2
      fi
      return "$failed"
    }

    echo "=== NIX ENVIRONMENT VARIABLES ===" > "$out/flags.log"
    env | grep -E '^NIX_(CFLAGS_COMPILE|LDFLAGS)_' | sort >> "$out/flags.log" || true
    env | grep -E '^(NIX_CFLAGS_COMPILE|NIX_LDFLAGS|CFLAGS|CXXFLAGS|LDFLAGS)=' | sort >> "$out/flags.log" || true

    echo "" >> "$out/flags.log"
    echo "=== CLANG INVOCATION (DRY RUN) ===" >> "$out/flags.log"

    echo "int main() { return 0; }" > dummy.c
    echo "int main() { return 0; }" > dummy.cpp

    failed=0
    verify_compiler "C" "$CC" dummy.c dummy_c c_dry_run.log c_wrapper.log || failed=1
    verify_compiler "C++" "$CXX" dummy.cpp dummy_cpp cpp_dry_run.log cpp_wrapper.log || failed=1
    if (( failed != 0 )); then
      exit 1
    fi
  '';

  installPhase = ''
    # Output is already in $out from buildPhase
  '';

  meta = {
    description = "Utility package to verify Android Bionic clang flags and environment variables";
    homepage = "https://github.com/michalgr/bionic-pkgs";
    license = lib.licenses.mit;
    platforms = lib.platforms.all;
    maintainers = [ ];
    skipElfCheck = true;
  };
}
