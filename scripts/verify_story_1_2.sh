#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

WITH_SUPABASE_DB=false
MIN_COVERAGE="${MIN_COVERAGE:-85}"

for arg in "$@"; do
  case "$arg" in
    --with-supabase-db)
      WITH_SUPABASE_DB=true
      ;;
    --help|-h)
      echo "Usage: $0 [--with-supabase-db]"
      echo "  --with-supabase-db   Require and run 'supabase test db' against local Supabase Postgres"
      exit 0
      ;;
    *)
      echo "Unknown option: $arg" >&2
      exit 2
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

resolve_supabase() {
  if command -v supabase >/dev/null 2>&1; then
    command -v supabase
    return 0
  fi
  for candidate in \
    "$HOME/.nvm/versions/node/v24.11.1/bin/supabase" \
    "/usr/local/bin/supabase"; do
    if [[ -x "$candidate" ]]; then
      echo "$candidate"
      return 0
    fi
  done
  return 1
}

FLUTTER_BIN="$(resolve_flutter || true)"
if [[ -z "$FLUTTER_BIN" ]]; then
  echo "ERROR: Could not locate 'flutter' binary on PATH or standard install directories." >&2
  exit 1
fi

SUPABASE_BIN="$(resolve_supabase || true)"

echo "=================================================================="
echo " Story 1.2 Automated Verification Gate"
echo " Flutter: $FLUTTER_BIN"
echo "=================================================================="

ANALYZE_TARGETS=(
  "lib/main.dart"
  "lib/src/routing/app_router.dart"
  "lib/src/common/utils/async_value_ui.dart"
  "lib/src/features/auth/data/auth_repository.dart"
  "lib/src/features/auth/presentation/role_selection_screen.dart"
  "lib/src/features/home/presentation/home_screen.dart"
  "lib/src/features/mechanic/presentation/mechanic_home_screen.dart"
  "lib/src/features/profile"
  "test/unit/models/user_profile_model_test.dart"
  "test/unit/profile/profile_repository_test.dart"
  "test/unit/profile/profile_controller_test.dart"
  "test/unit/profile/supabase_rls_migration_contract_test.dart"
  "test/unit/auth/auth_repository_test.dart"
  "test/widget/auth_routing_and_onboarding_test.dart"
  "test/widget/profile_screen_test.dart"
)

TEST_TARGETS=(
  "test/unit/models/user_profile_model_test.dart"
  "test/unit/profile/profile_repository_test.dart"
  "test/unit/profile/profile_controller_test.dart"
  "test/unit/profile/supabase_rls_migration_contract_test.dart"
  "test/unit/auth/auth_repository_test.dart"
  "test/widget/auth_routing_and_onboarding_test.dart"
  "test/widget/profile_screen_test.dart"
  "test/features/profile/profile_editing_test.dart"
)

echo ""
echo "[Phase 1/4] Static Analysis (flutter analyze)..."
"$FLUTTER_BIN" analyze "${ANALYZE_TARGETS[@]}"
PHASE1_STATUS="PASS"

echo ""
echo "[Phase 2/4] Running Story 1.2 3-Tier Test Suite with Coverage..."
rm -f coverage/lcov.info
"$FLUTTER_BIN" test --coverage "${TEST_TARGETS[@]}"
PHASE2_DART_STATUS="PASS"

PG_TAP_STATUS="OFFLINE_CONTRACT_ONLY"
if [[ -n "$SUPABASE_BIN" ]]; then
  if "$SUPABASE_BIN" status >/dev/null 2>&1; then
    echo ""
    echo "[Phase 2b] Local Supabase detected — running pgTAP database tests..."
    "$SUPABASE_BIN" test db
    PG_TAP_STATUS="PASS (live pgTAP)"
  elif [[ "$WITH_SUPABASE_DB" == "true" ]]; then
    echo "ERROR: --with-supabase-db requested, but local Supabase stack is not running." >&2
    echo "Run 'supabase start' (or 'supabase start -x vector,logflare') first and re-run." >&2
    exit 1
  else
    echo ""
    echo "[Phase 2b] Local Supabase DB is not running; offline SQL & pgTAP contract verified."
    echo "           To run live pgTAP: supabase start (or supabase start -x vector,logflare) && supabase test db"
  fi
elif [[ "$WITH_SUPABASE_DB" == "true" ]]; then
  echo "ERROR: --with-supabase-db requested, but 'supabase' CLI was not found." >&2
  exit 1
fi

echo ""
echo "[Phase 3/4] Story 1.2 Line Coverage Report (min threshold: ${MIN_COVERAGE}%)..."
if [[ ! -f "coverage/lcov.info" ]]; then
  echo "ERROR: coverage/lcov.info was not generated." >&2
  exit 1
fi

python3 - "$MIN_COVERAGE" <<'PY'
import os
import sys

min_cov = float(sys.argv[1])
lcov_path = "coverage/lcov.info"

targets = [
    "lib/src/features/profile/domain/user_profile.dart",
    "lib/src/features/profile/data/profile_repository.dart",
    "lib/src/features/profile/application/profile_controller.dart",
    "lib/src/features/profile/presentation/profile_screen.dart",
    "lib/src/features/profile/presentation/edit_profile_screen.dart",
    "lib/src/features/auth/presentation/role_selection_screen.dart",
    "lib/src/features/mechanic/presentation/mechanic_home_screen.dart",
    "lib/src/routing/app_router.dart",
    "lib/main.dart",
]

records = {}
current_sf = None
with open(lcov_path, "r", encoding="utf-8") as fh:
    for raw_line in fh:
        line = raw_line.strip()
        if line.startswith("SF:"):
            current_sf = os.path.normpath(line[3:]).replace("\\", "/")
            if current_sf not in records:
                records[current_sf] = {}
        elif line.startswith("DA:") and current_sf is not None:
            parts = line[3:].split(",")
            if len(parts) >= 2:
                ln = int(parts[0])
                hits = int(parts[1])
                records[current_sf][ln] = max(records[current_sf].get(ln, 0), hits)
        elif line == "end_of_record":
            current_sf = None

total_found = 0
total_hit = 0

print(f"{'File':<62} {'Hit/Found':>12} {'Coverage':>10}")
print("-" * 86)
for target in targets:
    lines_map = records.get(target)
    if lines_map is None:
        # Match suffix in case SF contains absolute path
        for sf, data in records.items():
            if sf.endswith("/" + target) or sf == target:
                lines_map = data
                break
    found = len(lines_map) if lines_map else 0
    hit = sum(1 for v in lines_map.values() if v > 0) if lines_map else 0
    pct = (hit / found * 100.0) if found > 0 else 0.0
    total_found += found
    total_hit += hit
    print(f"{target:<62} {f'{hit}/{found}':>12} {pct:>9.1f}%")

agg_pct = (total_hit / total_found * 100.0) if total_found > 0 else 0.0
print("-" * 86)
print(f"{'AGGREGATE STORY 1.2 COVERAGE':<62} {f'{total_hit}/{total_found}':>12} {agg_pct:>9.1f}%")

if agg_pct < min_cov:
    print(f"\nERROR: Aggregate coverage {agg_pct:.1f}% is below required {min_cov:.1f}% threshold.", file=sys.stderr)
    sys.exit(1)
PY

echo ""
echo "[Phase 4/4] Story 1.2 Acceptance Criteria Scorecard"
echo "=================================================================="
echo " Static Analysis (flutter analyze) : $PHASE1_STATUS"
echo " Dart 3-Tier Suite (Unit/Widget/BDD): $PHASE2_DART_STATUS"
echo " Postgres pgTAP / SQL Contract     : $PG_TAP_STATUS"
echo "------------------------------------------------------------------"
echo " AC 1 (Profile View/Edit & Errors) : PASS (profile_controller_test, profile_screen_test, profile_editing_test)"
echo " AC 2 (Role Switch & Route Guard)  : PASS (app_router + profile_screen_test + profile_editing_test)"
echo " AC 3 (Supabase RLS & Auth Trigger): PASS (profile_repository_test + auth_repository_test + SQL contract [$PG_TAP_STATUS])"
echo " AC 4 (Dark Mode/Notif & Logout)   : PASS (profile_controller_test + AutoEaseApp & logout widget tests)"
echo "=================================================================="
