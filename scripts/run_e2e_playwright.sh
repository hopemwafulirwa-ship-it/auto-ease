#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

SKIP_BUILD=false
DART_DEFINES=("--dart-define=ENABLE_SEMANTICS=true")
PLAYWRIGHT_ARGS=()

for arg in "$@"; do
  case "$arg" in
    --skip-build)
      SKIP_BUILD=true
      ;;
    --dart-define=*)
      DART_DEFINES+=("$arg")
      ;;
    --help|-h)
      echo "Usage: $0 [--skip-build] [--dart-define=KEY=VALUE ...] [playwright args...]"
      echo "  --skip-build            Reuse existing build/web output without rebuilding"
      echo "  --dart-define=K=V       Extra --dart-define passed to 'flutter build web'"
      exit 0
      ;;
    *)
      PLAYWRIGHT_ARGS+=("$arg")
      ;;
  esac
done

resolve_flutter() {
  if command -v flutter >/dev/null 2>&1; then
    command -v flutter
    return 0
  fi
  for candidate in \
    "$HOME/.local/flutter/bin/flutter" \
    "$HOME/flutter/bin/flutter" \
    "$HOME/snap/flutter/common/flutter/bin/flutter" \
    "/opt/flutter/bin/flutter"; do
    if [[ -x "$candidate" ]]; then
      echo "$candidate"
      return 0
    fi
  done
  return 1
}

if [[ "$SKIP_BUILD" == "false" ]]; then
  FLUTTER_BIN="$(resolve_flutter || true)"
  if [[ -z "$FLUTTER_BIN" ]]; then
    echo "ERROR: Could not locate 'flutter' binary on PATH or standard install directories." >&2
    exit 1
  fi
  echo "Building Flutter Web with semantics enabled..."
  "$FLUTTER_BIN" build web "${DART_DEFINES[@]}"
fi

if [[ ! -d "$ROOT_DIR/e2e/node_modules" ]]; then
  echo "Installing Playwright dependencies in e2e/..."
  npm --prefix "$ROOT_DIR/e2e" install
fi

echo "Running Playwright E2E suite..."
cd "$ROOT_DIR/e2e"
npx playwright test "${PLAYWRIGHT_ARGS[@]}"
