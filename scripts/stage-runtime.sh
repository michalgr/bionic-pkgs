#!/usr/bin/env bash
# scripts/stage-runtime.sh
# Staging helper for Android runtime packages and sysroots.
#
# Usage:
#   stage-runtime.sh --stage <dir> [--launcher <bin>] [--launcher-name <name>] \
#     [--env-script <path>] [--verify-needed] [--readelf <bin>] [--] <pkg-path>...
#
# When --verify-needed is set, inspects staged ELF binaries and shared libraries
# with llvm-readelf -d and fails loudly if any ELF requires a libc++/libc++abi
# runtime library that is not staged as a valid ELF inside <stage-dir>/lib/.

set -euo pipefail

usage() {
  local code="${1:-1}"
  local msg="Usage: $0 --stage <dir> [--launcher <bin>] [--launcher-name <name>] [--env-script <path>] [--verify-needed] [--readelf <bin>] [--] <pkg-path>..."
  if [ "$code" -eq 0 ]; then
    echo "$msg"
  else
    echo "$msg" >&2
  fi
  exit "$code"
}

require_arg() {
  if [ "$1" -lt 2 ]; then
    echo "ERROR: Option '$2' requires an argument." >&2
    usage 1
  fi
}

is_elf_file() {
  [ "$(od -An -N4 -tx1 -- "$1" 2>/dev/null | tr -d '[:space:]')" = "7f454c46" ]
}

# Resolve symlinks relative to $base_dir, rejecting absolute targets (e.g. host /nix/store) and escapes.
resolve_staged_path() {
  local base_dir="$1"
  local current="$2"
  local depth=0
  local target dir

  while [ -L "$current" ]; do
    depth=$((depth + 1))
    [ "$depth" -le 40 ] || return 1
    target="$(readlink -- "$current")" || return 1
    case "$target" in
      /*) return 1 ;;
    esac
    dir="$(CDPATH='' cd -- "$(dirname -- "$current")" 2>/dev/null && pwd -P)" || return 1
    current="$dir/$target"
  done

  [ -f "$current" ] || return 1
  dir="$(CDPATH='' cd -- "$(dirname -- "$current")" 2>/dev/null && pwd -P)" || return 1
  current="$dir/${current##*/}"
  case "$current" in
    "$base_dir"/*) printf '%s\n' "$current" ;;
    *) return 1 ;;
  esac
}

has_staged_lib() {
  local canonical_stage="$1"
  local lib_name="$2"
  local resolved

  resolved="$(resolve_staged_path "$canonical_stage" "$canonical_stage/lib/$lib_name")" || return 1
  is_elf_file "$resolved"
}

# Parse DT_NEEDED entries from both GNU/llvm-readelf `(NEEDED)` and llvm-readobj `NEEDED` output.
extract_needed_libs() {
  awk '$2 == "(NEEDED)" || $2 == "NEEDED" {
    if (match($0, /\[[^]]+\]/)) print substr($0, RSTART + 1, RLENGTH - 2)
  }'
}

stage_package() {
  local stage_dir="$1"
  local pkg="$2"
  local item base

  [ -d "$pkg" ] || return 0

  if [ -d "$pkg/bin" ]; then
    cp -af -- "$pkg/bin/." "$stage_dir/bin/"
  fi

  if [ -d "$pkg/lib" ]; then
    for item in "$pkg"/lib/*; do
      [ -e "$item" ] || [ -L "$item" ] || continue
      base="${item##*/}"
      case "$base" in
        *.a|*.la|*.o|pkgconfig|cmake) ;;
        *) cp -af -- "$item" "$stage_dir/lib/" ;;
      esac
    done
  fi

  if [ -d "$pkg/share" ]; then
    for item in "$pkg"/share/*; do
      [ -e "$item" ] || [ -L "$item" ] || continue
      base="${item##*/}"
      case "$base" in
        man|doc|info|locale|aclocal|pkgconfig) ;;
        *) cp -af -- "$item" "$stage_dir/share/" ;;
      esac
    done
  fi

  # Nix store directories are copied read-only (0555); re-enable owner write so subsequent packages can merge in.
  find "$stage_dir" -type d -exec chmod u+w -- {} +
}

prune_staged_tree() {
  local stage_dir="$1"
  local sub d

  find "$stage_dir" \( -type f -o -type l \) \( -name "*.a" -o -name "*.la" -o -name "*.o" \) -delete
  find "$stage_dir" -type d \( -name "pkgconfig" -o -name "cmake" \) -prune -exec rm -rf -- {} +

  for sub in bin lib share; do
    d="$stage_dir/$sub"
    if [ -d "$d" ] && [ ! -L "$d" ] && [ -z "$(ls -A -- "$d")" ]; then
      rmdir -- "$d"
    fi
  done
}

# Returns 0 on pass, 1 on read/tool error, 2 when a required libc++ runtime library is missing.
check_elf_libcxx() {
  local canonical_stage="$1"
  local readelf_bin="$2"
  local rel_path="${3#./}"
  local full_path="$canonical_stage/$rel_path"
  local readelf_out needed_libs needed
  local status=0

  if [ ! -r "$full_path" ]; then
    echo "ERROR: Staged candidate '$rel_path' is not readable." >&2
    return 1
  fi
  is_elf_file "$full_path" || return 0

  if ! readelf_out="$("$readelf_bin" -d "$full_path")"; then
    echo "ERROR: '$readelf_bin -d' failed on staged ELF '$rel_path'." >&2
    return 1
  fi
  if ! needed_libs="$(printf '%s\n' "$readelf_out" | extract_needed_libs)"; then
    echo "ERROR: Failed to parse DT_NEEDED entries for '$rel_path'." >&2
    return 1
  fi

  while IFS= read -r needed; do
    [ -n "$needed" ] || continue
    case "$needed" in
      libc++.so|libc++.so.*|libc++_shared.so|libc++_shared.so.*|libc++abi.so|libc++abi.so.*)
        if ! has_staged_lib "$canonical_stage" "$needed"; then
          echo "ERROR: Staged ELF '$rel_path' requires '$needed', but a valid staged '$canonical_stage/lib/$needed' ELF is missing." >&2
          status=2
        fi
        ;;
    esac
  done <<< "$needed_libs"

  return "$status"
}

VERIFY_TMP_LIST=""

cleanup_verify_tmp() {
  if [ -n "${VERIFY_TMP_LIST:-}" ]; then
    rm -f -- "$VERIFY_TMP_LIST"
    VERIFY_TMP_LIST=""
  fi
}

# Guard against C++ packages omitting meta.needsLibcxx = true (which leaves libc++.so.1 out of standalone pushes).
verify_libcxx_needed() {
  local canonical_stage="$1"
  local readelf_bin="$2"
  local elf_file rc
  local loop_rc=0
  local missing=0

  if ! command -v -- "$readelf_bin" >/dev/null 2>&1; then
    echo "ERROR: --verify-needed cannot execute readelf binary '$readelf_bin'." >&2
    return 1
  fi

  VERIFY_TMP_LIST="$(mktemp "${TMPDIR:-/tmp}/stage-runtime.XXXXXX")"
  trap 'cleanup_verify_tmp' EXIT RETURN
  trap 'cleanup_verify_tmp; trap - INT; kill -INT $$' INT
  trap 'cleanup_verify_tmp; trap - TERM; kill -TERM $$' TERM
  trap 'cleanup_verify_tmp; trap - HUP; kill -HUP $$' HUP

  if ! (CDPATH='' cd -- "$canonical_stage" && find . -type f \
    \( -path './bin/*' -o -path './sbin/*' -o -path './libexec/*' \
       -o -name '*.so' -o -name '*.so.*' \
       -o -perm -0100 -o -perm -0010 -o -perm -0001 \) -print0 > "$VERIFY_TMP_LIST"); then
    echo "ERROR: Failed to scan staged files under '$canonical_stage'." >&2
    return 1
  fi

  while IFS= read -r -d '' elf_file; do
    rc=0
    check_elf_libcxx "$canonical_stage" "$readelf_bin" "$elf_file" || rc=$?
    if [ "$rc" -eq 2 ]; then
      missing=1
    elif [ "$rc" -ne 0 ]; then
      loop_rc="$rc"
      break
    fi
  done < "$VERIFY_TMP_LIST"

  cleanup_verify_tmp

  if [ "$loop_rc" -ne 0 ]; then
    return "$loop_rc"
  fi

  if [ "$missing" -ne 0 ]; then
    echo "HINT: Set 'needsLibcxx = true;' in the package's meta (or pass 'includeLibcxx = true' to runtimeArchive)." >&2
    return 1
  fi
}

install_scripts() {
  local stage_dir="$1"
  local env_script="$2"
  local env_script_explicit="$3"
  local launcher_bin="$4"
  local launcher_name="$5"
  local sq="'"
  local sq_esc="'\\''"
  local escaped_bin

  if [ -f "$env_script" ]; then
    cp -f -- "$env_script" "$stage_dir/env.sh"
    chmod 755 -- "$stage_dir/env.sh"
  elif [ "$env_script_explicit" -eq 1 ]; then
    echo "ERROR: --env-script file not found: '$env_script'." >&2
    return 1
  fi

  if [ -n "$launcher_bin" ]; then
    if [ -z "$launcher_name" ]; then
      launcher_name="${launcher_bin##*/}-launcher.sh"
    fi
    escaped_bin="${launcher_bin//"$sq"/$sq_esc}"
    rm -f -- "$stage_dir/$launcher_name"
    cat << 'LAUNCHER_HEADER' > "$stage_dir/$launcher_name"
#!/system/bin/sh
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
LAUNCHER_HEADER
    # shellcheck disable=SC2016 # $SCRIPT_DIR and $@ expand at launcher runtime, not staging time.
    printf 'exec "$SCRIPT_DIR/env.sh" '\''%s'\'' "$@"\n' "$escaped_bin" >> "$stage_dir/$launcher_name"
    chmod 755 -- "$stage_dir/$launcher_name"
  fi
}

main() {
  local stage_dir=""
  local launcher_bin=""
  local launcher_name=""
  local env_script=""
  local env_script_explicit=0
  local verify_needed=0
  local readelf_bin="llvm-readelf"
  local pkg_paths=()
  local script_dir pkg

  script_dir="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]:-$0}")" && pwd)"

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --stage)
        require_arg "$#" "$1"
        stage_dir="$2"
        shift 2
        ;;
      --launcher)
        require_arg "$#" "$1"
        launcher_bin="$2"
        shift 2
        ;;
      --launcher-name)
        require_arg "$#" "$1"
        launcher_name="$2"
        shift 2
        ;;
      --env-script)
        require_arg "$#" "$1"
        env_script="$2"
        env_script_explicit=1
        shift 2
        ;;
      --verify-needed)
        verify_needed=1
        shift
        ;;
      --readelf)
        require_arg "$#" "$1"
        readelf_bin="$2"
        shift 2
        ;;
      -h|--help)
        usage 0
        ;;
      --)
        shift
        pkg_paths+=("$@")
        break
        ;;
      -*)
        echo "ERROR: Unknown option: $1" >&2
        usage 1
        ;;
      *)
        pkg_paths+=("$1")
        shift
        ;;
    esac
  done

  if [ -z "$stage_dir" ] || [ "${#pkg_paths[@]}" -eq 0 ]; then
    usage 1
  fi

  while [[ "$stage_dir" == */ && "$stage_dir" != "/" ]]; do
    stage_dir="${stage_dir%/}"
  done
  if [ "$stage_dir" = "/" ]; then
    echo "ERROR: Refusing to use '/' as --stage directory." >&2
    exit 1
  fi

  mkdir -p -- "$stage_dir"
  stage_dir="$(CDPATH='' cd -- "$stage_dir" && pwd -P)"
  if [ "$stage_dir" = "/" ]; then
    echo "ERROR: Refusing to use '/' as --stage directory." >&2
    exit 1
  fi

  env_script="${env_script:-$script_dir/env.sh}"

  find "$stage_dir" -type d -exec chmod u+w -- {} +
  mkdir -p -- "$stage_dir/bin" "$stage_dir/lib" "$stage_dir/share"

  for pkg in "${pkg_paths[@]}"; do
    stage_package "$stage_dir" "$pkg"
  done

  prune_staged_tree "$stage_dir"

  if [ "$verify_needed" -eq 1 ]; then
    verify_libcxx_needed "$stage_dir" "$readelf_bin"
  fi

  install_scripts "$stage_dir" "$env_script" "$env_script_explicit" "$launcher_bin" "$launcher_name"
}

main "$@"
