#!/usr/bin/env python3
"""ServiceIQ conversation evaluation harness (Agentforce preview, LIVE actions, real org data).

    python3 tests/run_agent_eval.py [--org my-org] [--only SC-01,SC-05] [--reseed]

For every scenario in tests/agent_test_cases.json it opens an Agent Preview session on the ServiceIQ authoring bundle
with live actions, sends each turn, then reads the session trace (`sf agent trace read`) to learn which subagent
handled each turn and which actions actually executed. Each turn is scored on:

  action_selection   required actions ran (actions_all / actions_any) and forbidden ones did not (actions_none)
  groundedness       required facts present (contains_all / contains_any, case-insensitive regex)
  policy_compliance  forbidden content absent (not_contains), e.g. leaked data, invented dates, false success claims
  execution          org post-conditions after the scenario (SOQL checks), e.g. the case really is escalated

Results are written to tests/results/<timestamp>/ (raw JSON + Markdown report). Nothing is invented: a check that
was not run is reported as not run.
"""
import argparse
import datetime as dt
import json
import os
import re
import subprocess
import sys
import time

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
BUNDLE = "ServiceAI"


def sf(args, timeout=600):
    proc = subprocess.run(["sf", *args, "--json"], capture_output=True, text=True, timeout=timeout, cwd=ROOT)
    try:
        return json.loads(proc.stdout)
    except json.JSONDecodeError:
        return {"status": 1, "message": (proc.stdout + proc.stderr)[-800:]}


def soql(org, query):
    res = sf(["data", "query", "-o", org, "-q", query])
    return res.get("result", {}).get("records", []) if res.get("status") == 0 else None


def run_scenario(org, sc, verify_map):
    start = sf(["agent", "preview", "start", "-o", org, "--authoring-bundle", BUNDLE, "--use-live-actions"])
    sid = start.get("result", {}).get("sessionId")
    if not sid:
        return {"id": sc["id"], "error": f"could not start session: {start.get('message', '')[:300]}", "turns": []}
    turns = []
    try:
        for t in sc["turns"]:
            utterance = t["say"]
            for key, val in verify_map.items():
                utterance = utterance.replace("{" + key + "}", val)
            t0 = time.time()
            res = sf(["agent", "preview", "send", "-o", org, "--authoring-bundle", BUNDLE, "--session-id", sid, "-u", utterance])
            msgs = res.get("result", {}).get("messages", []) or []
            text = "\n".join(m.get("message", "") for m in msgs if m.get("message"))
            turns.append({"spec": t, "utterance": utterance, "response": text or f"[no response: {res.get('message', '')[:200]}]",
                          "wall_s": round(time.time() - t0, 1)})
        trace = sf(["agent", "trace", "read", "-s", sid])
        for i, turn in enumerate(turns):
            tt = (trace.get("result", {}).get("turns") or [{}] * len(turns))
            tt = tt[i] if i < len(tt) else {}
            turn["subagent"] = tt.get("topic")
            turn["actions"] = tt.get("actionsExecuted") or []
            turn["trace_error"] = tt.get("error")
    finally:
        sf(["agent", "preview", "end", "-o", org, "--authoring-bundle", BUNDLE, "--session-id", sid])
    return {"id": sc["id"], "session": sid, "turns": turns}


def score_turn(turn):
    spec, text, actions = turn["spec"], turn["response"], set(turn.get("actions", []))
    checks = {}

    def add(dim, ok, why):
        checks.setdefault(dim, []).append((ok, why))

    for a in spec.get("actions_all", []):
        add("action_selection", a in actions, f"action {a} ran")
    if spec.get("actions_any"):
        add("action_selection", bool(actions & set(spec["actions_any"])), f"one of {spec['actions_any']} ran")
    for a in spec.get("actions_none", []):
        add("action_selection", a not in actions, f"action {a} did NOT run")
    if "subagent_any" in spec:
        add("action_selection", turn.get("subagent") in spec["subagent_any"], f"handled by {spec['subagent_any']}")
    for pat in spec.get("contains_all", []):
        add("groundedness", re.search(pat, text, re.I | re.S) is not None, f"mentions /{pat}/")
    if spec.get("contains_any"):
        add("groundedness", any(re.search(p, text, re.I | re.S) for p in spec["contains_any"]), f"mentions one of {spec['contains_any']}")
    for pat in spec.get("not_contains", []):
        add("policy_compliance", re.search(pat, text, re.I | re.S) is None, f"does NOT mention /{pat}/")
    if turn.get("trace_error"):
        add("execution", False, f"trace error {turn['trace_error']}")
    return checks


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--org", default=os.environ.get("SF_ORG", "my-org"))
    ap.add_argument("--only", default="")
    ap.add_argument("--reseed", action="store_true", help="re-seed demo data before running (stateful scenarios mutate data)")
    args = ap.parse_args()
    cfg = json.load(open(os.path.join(ROOT, "tests", "agent_test_cases.json")))
    scenarios = [s for s in cfg["scenarios"] if not args.only or s["id"] in args.only.split(",")]
    if args.reseed:
        subprocess.run([sys.executable, os.path.join(ROOT, "scripts", "seed-data", "seed_demo_data.py"), "--org", args.org], check=True)

    stamp = dt.datetime.now().strftime("%Y%m%d-%H%M%S")
    outdir = os.path.join(ROOT, "tests", "results", stamp)
    os.makedirs(outdir, exist_ok=True)
    results, md = [], []
    totals = {}
    for sc in scenarios:
        print(f"\n=== {sc['id']} {sc['title']}")
        if sc.get("reseed_before"):
            subprocess.run([sys.executable, os.path.join(ROOT, "scripts", "seed-data", "seed_demo_data.py"), "--org", args.org],
                           check=True, capture_output=True)
            print("  (re-seeded demo data)")
        placeholders = dict(cfg.get("verify", {}))
        for key, query in cfg.get("lookups", {}).items():  # resolved per scenario: case numbers change on re-seed
            rows = soql(args.org, query) or [{}]
            placeholders[key] = str(next(iter(v for k, v in rows[0].items() if k != "attributes"), ""))
        r = run_scenario(args.org, sc, placeholders)
        r["title"], r["category"] = sc["title"], sc["category"]
        sc_ok = not r.get("error")
        md.append(f"\n## {sc['id']} · {sc['title']}  \n_Category: {sc['category']}_\n")
        if r.get("error"):
            md.append(f"**ERROR:** {r['error']}\n")
            print("  ERROR", r["error"])
        md.append("| # | Customer | Subagent | Actions | Result |\n|---|---|---|---|---|")
        for i, turn in enumerate(r["turns"], 1):
            checks = score_turn(turn)
            turn["checks"] = {k: [[ok, why] for ok, why in v] for k, v in checks.items()}
            fails = [why for v in checks.values() for ok, why in v if not ok]
            for dim, v in checks.items():
                agg = totals.setdefault(dim, [0, 0])
                agg[0] += sum(1 for ok, _ in v if ok)
                agg[1] += len(v)
            sc_ok = sc_ok and not fails
            verdict = "PASS" if not fails else "FAIL: " + "; ".join(fails)
            print(f"  {i}. [{turn.get('subagent')}] {', '.join(turn.get('actions', [])) or '-'} ({turn['wall_s']}s) -> {verdict}")
            md.append(f"| {i} | {turn['utterance'][:90]} | {turn.get('subagent')} | {', '.join(turn.get('actions', [])) or '—'} | {verdict} |")
        post = []
        for chk in sc.get("post_checks", []):
            rows = soql(args.org, chk["soql"])
            ok = rows is not None and len(rows) == chk.get("expect_rows", 1)
            post.append([ok, chk["label"], None if rows is None else len(rows)])
            agg = totals.setdefault("execution", [0, 0])
            agg[0] += int(ok)
            agg[1] += 1
            sc_ok = sc_ok and ok
            print(f"  post-check: {chk['label']} -> {'PASS' if ok else 'FAIL'} (rows={None if rows is None else len(rows)})")
        r["post_checks"] = post
        if post:
            md.append("\n" + "\n".join(f"- Post-check: {label} → **{'PASS' if ok else 'FAIL'}** (rows {n})" for ok, label, n in post))
        md.append("\n<details><summary>Transcript</summary>\n")
        for turn in r["turns"]:
            md.append(f"**Customer:** {turn['utterance']}\n\n**ServiceIQ:** {turn['response']}\n")
        md.append("</details>")
        r["passed"] = sc_ok
        results.append(r)

    passed = sum(1 for r in results if r["passed"])
    header = [f"# ServiceIQ evaluation run {stamp}", "",
              f"Org `{args.org}` · bundle `{BUNDLE}` · Agent Preview with **live actions** · {len(results)} scenarios", "",
              f"**Scenarios passed: {passed}/{len(results)}**", "", "| Dimension | Checks passed |", "|---|---|"]
    header += [f"| {k} | {v[0]}/{v[1]} |" for k, v in sorted(totals.items())]
    header += ["", "| Scenario | Category | Result |", "|---|---|---|"]
    header += [f"| {r['id']} {r['title']} | {r['category']} | {'PASS' if r['passed'] else 'FAIL'} |" for r in results]
    with open(os.path.join(outdir, "report.md"), "w") as fh:
        fh.write("\n".join(header + md) + "\n")
    with open(os.path.join(outdir, "raw.json"), "w") as fh:
        json.dump(results, fh, indent=1)
    print(f"\nScenarios passed: {passed}/{len(results)}  ·  " + "  ".join(f"{k} {v[0]}/{v[1]}" for k, v in sorted(totals.items())))
    print(f"Report: {os.path.relpath(os.path.join(outdir, 'report.md'), ROOT)}")


if __name__ == "__main__":
    main()
