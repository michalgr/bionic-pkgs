#!/usr/bin/env bash
# scripts/ci-fast-smoke-test.sh
# Unified entrypoint for the fast-smoke CI workflow and local targeted runs:
#   --validate-only  Validate tools/API inputs and tool test scripts (pre-Nix).
#   --prebuild-only  Validate push-* flake apps, build ELF checks, and realize
#                    push-* app closures before booting the Android emulator.
#   (default)        Deploy selected x86_64-android push apps and run tests.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

readonly DEFAULT_TOOLS="strace,elfutils,python3"
readonly TOOLS_CSV_REGEX='^[a-z0-9_-]+(,[a-z0-9_-]+)*$'
readonly API_LEVEL_REGEX='^(34|35)$'

TOOLS="${FAST_SMOKE_TOOLS:-$DEFAULT_TOOLS}"
API_LEVEL="${FAST_SMOKE_API_LEVEL:-}"
MODE="run"
DRY_RUN=0

log_error() {
  if [[ -n "${GITHUB_ACTIONS:-}" ]]; then
    echo "::error::$*" >&2
  else
    echo "Error: $*" >&2
  fi
}

usage() {
  cat <<'EOF'
Usage: ci-fast-smoke-test.sh [OPTIONS]

Options:
  --tools <csv>     Comma-separated tool names matching push-x86_64-android-<tool>
                    and tests/tools/test-<tool>.sh (overrides FAST_SMOKE_TOOLS;
                    default: strace,elfutils,python3)
  --validate-only   Validate inputs and tool test scripts without invoking Nix
  --prebuild-only   Validate flake apps, build ELF checks, and pre-build push apps
  --dry-run         With --prebuild-only, pass --dry-run to nix build
  -h, --help        Show this help message
EOF
}

validate_tools_csv() {
  local tools_csv="$1"
  if [[ ! "$tools_csv" =~ $TOOLS_CSV_REGEX ]]; then
    log_error "Invalid tools list '${tools_csv}'. Expected comma-separated tool names matching ${TOOLS_CSV_REGEX} (e.g. strace,elfutils,python3)."
    return 1
  fi
}

validate_api_level() {
  local api_level="$1"
  if [[ -n "$api_level" && ! "$api_level" =~ $API_LEVEL_REGEX ]]; then
    log_error "Unsupported api_level '${api_level}'. Expected '34' or '35'."
    return 1
  fi
}

# Remove duplicate tool entries while preserving order so each tool is built,
# pushed, and verified only once.
dedupe_tools_csv() {
  local tools_csv="$1"
  local -a raw_tools=()
  local -a unique_tools=()
  local tool existing found

  IFS=',' read -ra raw_tools <<< "$tools_csv"
  for tool in "${raw_tools[@]}"; do
    found=0
    for existing in "${unique_tools[@]+"${unique_tools[@]}"}"; do
      if [[ "$existing" == "$tool" ]]; then
        found=1
        break
      fi
    done
    if [[ "$found" -eq 0 ]]; then
      unique_tools+=("$tool")
    fi
  done

  local IFS=','
  printf '%s\n' "${unique_tools[*]}"
}

list_available_test_scripts() {
  local script base
  for script in "$ROOT_DIR"/tests/tools/test-*.sh; do
    [[ -x "$script" ]] || continue
    base="$(basename "$script" .sh)"
    printf '%s\n' "${base#test-}"
  done | sort | paste -sd, -
}

verify_test_scripts() {
  local tools_csv="$1"
  local -a tools=()
  local tool test_script
  local missing=0

  IFS=',' read -ra tools <<< "$tools_csv"
  for tool in "${tools[@]}"; do
    test_script="$ROOT_DIR/tests/tools/test-${tool}.sh"
    if [[ ! -x "$test_script" ]]; then
      log_error "Missing or non-executable test script 'tests/tools/test-${tool}.sh' for tool '${tool}'."
      missing=1
    fi
  done

  if [[ "$missing" -ne 0 ]]; then
    echo "Available tool test scripts: $(list_available_test_scripts)" >&2
    return 1
  fi
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --tools)
        if [[ $# -lt 2 || -z "$2" ]]; then
          log_error "--tools requires a non-empty comma-separated value."
          usage >&2
          return 1
        fi
        TOOLS="$2"
        shift 2
        ;;
      --tools=*)
        TOOLS="${1#--tools=}"
        shift
        ;;
      --validate-only)
        MODE="validate"
        shift
        ;;
      --prebuild-only)
        MODE="prebuild"
        shift
        ;;
      --dry-run)
        DRY_RUN=1
        shift
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      *)
        log_error "Unknown argument: $1"
        usage >&2
        return 1
        ;;
    esac
  done

  if [[ "$DRY_RUN" -eq 1 && "$MODE" != "prebuild" ]]; then
    log_error "--dry-run is only supported with --prebuild-only."
    return 1
  fi
}

contains_line() {
  local needle="$1"
  local haystack="$2"
  grep -Fxq -- "$needle" <<< "$haystack"
}

nix_list_attr_names() {
  local flake_attr="$1"
  nix eval --raw "$flake_attr" \
    --apply 'attrs: builtins.concatStringsSep "\n" (builtins.attrNames attrs)'
}

verify_flake_apps() {
  local system="$1"
  local tools_csv="$2"
  local available_apps="$3"
  local -a tools=()
  local tool app_attr valid_push_tools
  local missing=0

  IFS=',' read -ra tools <<< "$tools_csv"
  for tool in "${tools[@]}"; do
    app_attr="push-x86_64-android-${tool}"
    if ! contains_line "$app_attr" "$available_apps"; then
      log_error "No flake app '.#apps.${system}.${app_attr}' found (tool '${tool}' may be sysroot-only or misspelled)."
      missing=1
    fi
  done

  if [[ "$missing" -ne 0 ]]; then
    valid_push_tools="$(sed -n 's/^push-x86_64-android-//p' <<< "$available_apps" | sort | paste -sd, -)"
    echo "Available push-x86_64-android-* tools: ${valid_push_tools}" >&2
    return 1
  fi
}

collect_elf_checks() {
  local system="$1"
  local tools_csv="$2"
  local available_checks="$3"
  local -a tools=()
  local tool check_attr

  IFS=',' read -ra tools <<< "$tools_csv"
  for tool in "${tools[@]}"; do
    check_attr="check-elf-x86_64-android-${tool}"
    if contains_line "$check_attr" "$available_checks"; then
      printf '.#checks.%s.%s\n' "$system" "$check_attr"
    else
      echo "Note: No ELF check '.#checks.${system}.${check_attr}' found; skipping ELF check for '${tool}'." >&2
    fi
  done
}

# Flake apps are `{ type, program }` attrsets rather than derivations; extract
# the underlying derivation outputs from each `program` string context so
# `nix run .#push-x86_64-android-<tool>` is a direct Nix store hit.
resolve_push_app_drvs() {
  local system="$1"
  local tools_csv="$2"
  local -a tools=()
  local tool nix_tool_list="" nix_apply_expr

  IFS=',' read -ra tools <<< "$tools_csv"
  for tool in "${tools[@]}"; do
    nix_tool_list+=" \"${tool}\""
  done

  nix_apply_expr="apps: let tools = [${nix_tool_list} ]; in $(cat <<'NIX'
let
  drvsFor = t:
    let
      ctx = builtins.getContext apps."push-x86_64-android-${t}".program;
      drvNames = builtins.filter (k: ctx.${k} ? outputs) (builtins.attrNames ctx);
    in
    builtins.map (drv: "${drv}^${builtins.concatStringsSep "," ctx.${drv}.outputs}") drvNames;
in
builtins.concatStringsSep "\n" (builtins.concatLists (builtins.map drvsFor tools))
NIX
)"

  nix eval --raw ".#apps.${system}" --apply "$nix_apply_expr"
}

run_nix_build() {
  local -a build_flags=(--no-link)
  if [[ "$DRY_RUN" -eq 1 ]]; then
    build_flags=(--dry-run --no-link)
  fi
  nix build "${build_flags[@]}" "$@"
}

prebuild_targets() {
  local tools_csv="$1"
  local system available_apps available_checks raw_checks raw_drvs
  local -a elf_checks=()
  local -a app_drvs=()
  local line

  system="$(nix eval --raw --impure --expr 'builtins.currentSystem')"
  echo "==> Host system: ${system}"

  available_apps="$(nix_list_attr_names ".#apps.${system}")"
  verify_flake_apps "$system" "$tools_csv" "$available_apps"

  available_checks="$(nix_list_attr_names ".#checks.${system}")"
  raw_checks="$(collect_elf_checks "$system" "$tools_csv" "$available_checks")"
  while IFS= read -r line; do
    [[ -n "$line" ]] && elf_checks+=("$line")
  done <<< "$raw_checks"

  if [[ "${#elf_checks[@]}" -gt 0 ]]; then
    echo "==> Building static ELF checks: ${elf_checks[*]}"
    run_nix_build "${elf_checks[@]}"
  fi

  raw_drvs="$(resolve_push_app_drvs "$system" "$tools_csv")"
  while IFS= read -r line; do
    [[ -n "$line" ]] && app_drvs+=("$line")
  done <<< "$raw_drvs"

  if [[ "${#app_drvs[@]}" -eq 0 ]]; then
    log_error "Failed to resolve push app derivations for tools: ${tools_csv}"
    return 1
  fi

  echo "==> Pre-building push app closures for: ${tools_csv}"
  run_nix_build "${app_drvs[@]}"
}

deploy_tools() {
  local tools_csv="$1"
  local -a tools=()
  local tool

  IFS=',' read -ra tools <<< "$tools_csv"
  for tool in "${tools[@]}"; do
    echo "==> Deploying ${tool} via push-x86_64-android-${tool}..."
    nix run ".#push-x86_64-android-${tool}"
  done
}

log_resolved_config() {
  local tools_csv="$1"
  local api_level="$2"

  echo "==> Fast smoke target tools: ${tools_csv}"
  if [[ -n "$api_level" ]]; then
    echo "==> Target Android API level: ${api_level}"
  fi
}

main() {
  parse_args "$@"
  validate_tools_csv "$TOOLS"
  validate_api_level "$API_LEVEL"
  TOOLS="$(dedupe_tools_csv "$TOOLS")"
  verify_test_scripts "$TOOLS"
  log_resolved_config "$TOOLS" "$API_LEVEL"

  cd "$ROOT_DIR"

  case "$MODE" in
    validate)
      return 0
      ;;
    prebuild)
      prebuild_targets "$TOOLS"
      ;;
    run)
      deploy_tools "$TOOLS"
      echo "==> Executing smoke tests via test orchestrator..."
      exec "$ROOT_DIR/tests/run-device-tests.sh" --tools "$TOOLS"
      ;;
  esac
}

main "$@"
