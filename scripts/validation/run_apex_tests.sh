#!/usr/bin/env bash
# Runs the ServiceIQ Apex test classes with coverage and prints a compact summary.
# Usage: scripts/validation/run_apex_tests.sh [org-alias]   (default: $SF_ORG or my-org)
set -euo pipefail
ORG="${1:-${SF_ORG:-my-org}}"
OUT="$(dirname "$0")/../../tests/action_tests/apex_test_results.json"
mkdir -p "$(dirname "$OUT")"
sf apex run test -o "$ORG" --class-names SIQ_IdentityServiceTest --class-names SIQ_AccountServiceTest \
  --class-names SIQ_CaseServiceTest --class-names SIQ_PolicyServiceTest --code-coverage --result-format json --wait 20 > "$OUT" 2>/dev/null || true
python3 - "$OUT" <<'PY'
import json, sys
r = json.load(open(sys.argv[1]))["result"]
s = r["summary"]
print({k: s.get(k) for k in ["outcome", "testsRan", "passing", "failing", "testRunCoverage"]})
for t in r["tests"]:
    if t["Outcome"] != "Pass":
        print("FAIL", t["ApexClass"]["Name"], t["MethodName"], "|", t["Message"][:400], "|", (t.get("StackTrace") or "")[:250])
cov = sorted((c["name"], c["coveredPercent"]) for c in r.get("coverage", {}).get("coverage", []) if c["name"].startswith("SIQ_"))
print("coverage:", ", ".join(f"{n} {p}%" for n, p in cov))
PY
