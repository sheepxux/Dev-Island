#!/usr/bin/env bash

set -euo pipefail
umask 077

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"

fail() {
  echo "::error::$1" >&2
  exit 1
}

TEST_SCRATCH="$ROOT/.build/tests-authoritative"
[[ -d "$TEST_SCRATCH" && ! -L "$TEST_SCRATCH" ]] \
  || fail "Authoritative test scratch is unavailable; run run-authoritative-tests.sh first"

# SwiftPM can use either a target-triple/debug or out/Products/Debug layout.
# Resolve its declared product directory, then reject links in every component
# below the owned scratch rather than following a convenient debug alias.
validate_directory() {
  local path="$1" permissions
  [[ -d "$path" && ! -L "$path" && "$(stat -f '%u' "$path")" == "$(id -u)" ]] \
    || fail "Authoritative product directory ownership boundary failed"
  permissions="$(stat -f '%Lp' "$path")"
  [[ "$permissions" =~ ^[0-7]{3,4}$ ]] \
    || fail "Authoritative product directory permissions could not be validated"
  (( (8#$permissions & 8#022) == 0 )) \
    || fail "Authoritative product directory must not be group/other writable"
}
validate_directory "$ROOT/.build"
validate_directory "$TEST_SCRATCH"
CLI_DIRECTORY="$(swift build --disable-keychain --scratch-path "$TEST_SCRATCH" -c debug --show-bin-path)" \
  || fail "Authoritative SwiftPM product directory could not be resolved"
[[ "$CLI_DIRECTORY" != *$'\n'* && "$CLI_DIRECTORY" != *$'\r'* ]] \
  || fail "Authoritative SwiftPM product directory must be one path"
case "$CLI_DIRECTORY" in
  "$TEST_SCRATCH"/*) ;;
  *) fail "Authoritative SwiftPM product directory escaped the test scratch" ;;
esac
REMAINING_DIRECTORY="${CLI_DIRECTORY#"$TEST_SCRATCH"/}"
CURRENT_DIRECTORY="$TEST_SCRATCH"
while [[ -n "$REMAINING_DIRECTORY" ]]; do
  COMPONENT="${REMAINING_DIRECTORY%%/*}"
  case "$COMPONENT" in
    ''|.|..) fail "Authoritative SwiftPM product directory contains an unsafe component" ;;
  esac
  CURRENT_DIRECTORY="$CURRENT_DIRECTORY/$COMPONENT"
  validate_directory "$CURRENT_DIRECTORY"
  if [[ "$REMAINING_DIRECTORY" == */* ]]; then
    REMAINING_DIRECTORY="${REMAINING_DIRECTORY#*/}"
  else
    REMAINING_DIRECTORY=""
  fi
done
CLI="$CLI_DIRECTORY/IslandCoreCLI"
[[ -f "$CLI" && -x "$CLI" && ! -L "$CLI" \
   && "$(stat -f '%u' "$CLI")" == "$(id -u)" \
   && "$(stat -f '%l' "$CLI")" == "1" ]] \
  || fail "Authoritative IslandCoreCLI ownership boundary failed"

TEMP_ROOT="$(mktemp -d -t dev-island-hermetic-listener)"
case "$TEMP_ROOT" in
  /private/var/folders/*/T/dev-island-hermetic-listener.*|/var/folders/*/T/dev-island-hermetic-listener.*|/tmp/dev-island-hermetic-listener.*) ;;
  *) fail "Refusing to use an unexpected temporary path" ;;
esac

cleanup() {
  case "$TEMP_ROOT" in
    /private/var/folders/*/T/dev-island-hermetic-listener.*|/var/folders/*/T/dev-island-hermetic-listener.*|/tmp/dev-island-hermetic-listener.*)
      rm -rf "$TEMP_ROOT"
      ;;
  esac
}
trap cleanup EXIT

ITERATIONS=10
for ((iteration = 1; iteration <= ITERATIONS; iteration++)); do
  STDOUT_LOG="$TEMP_ROOT/stdout-$iteration.log"
  STDERR_LOG="$TEMP_ROOT/stderr-$iteration.log"
  if ! "$CLI" local-hermetic-listener-check >"$STDOUT_LOG" 2>"$STDERR_LOG"; then
    fail "Hermetic local listener check failed at round $iteration"
  fi
  [[ ! -s "$STDERR_LOG" ]] \
    || fail "Hermetic local listener leaked framework diagnostics at round $iteration"
  EXPECTED_OUTPUT=$'[CLI] Hermetic local listener check\n[CLI] listener=verified\n[CLI] authorization=memory-only\n[CLI] agent-routes=disabled\n[CLI] result=verified'
  [[ "$(<"$STDOUT_LOG")" == "$EXPECTED_OUTPUT" ]] \
    || fail "Hermetic local listener output contract drifted at round $iteration"
done

echo "Hermetic local listener: PASS ($ITERATIONS rounds, memory-only authorization, zero Agent routes)"
