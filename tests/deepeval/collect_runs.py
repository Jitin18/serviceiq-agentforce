#!/usr/bin/env python3
"""Runs the quality-gate scenarios against the ServiceAI agent and saves everything DeepEval needs.

For each scenario and repetition it opens an Agent Preview session on the local authoring bundle (live actions, real org
data), sends the turns, reads the local session trace for the actions that ran and their outputs, and runs the
scenario's SOQL org checks. Stateful scenarios ("reseed": true) reseed the demo data before each repetition.

Privacy: passcodes are masked in the saved input; verification tokens, emails and passcodes are removed from action
data; nothing is sent anywhere by this script. The saved file is what evaluate_gates.py scores (and, if a judge key is
set, what is sent to the judge model).

Usage: python3 tests/deepeval/collect_runs.py [--reps 3] [--only M1,M5] [--org my-org]
"""
import argparse, glob, json, os, re, subprocess, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "tests"))
sys.path.insert(0, os.path.join(ROOT, "tests", "testing_center"))
import run_agent_eval as runner  # noqa: E402
from build_final_suite import CREDS, login  # noqa: E402

SECRET_KEYS = {"verificationToken", "verification_token", "passcode", "email", "messagingSessionId"}
PLATFORM_ERROR = "something went wrong on my side"


def mask(text):
    return re.sub(r"(passcode is\s*)\d{6}", r"\1******", text or "", flags=re.I)


def clean(obj):
    if isinstance(obj, dict):
        return {k: clean(v) for k, v in obj.items() if k not in SECRET_KEYS and not k.startswith("__")}
    if isinstance(obj, list):
        return [clean(v) for v in obj]
    return obj


def trace_steps(session_id):
    """Action calls per turn from the local preview trace files (one file per turn, in time order)."""
    files = sorted(glob.glob(os.path.join(ROOT, ".sfdx", "agents", "ServiceAI", "sessions", session_id, "traces", "*.json")),
                   key=os.path.getmtime)
    turns = []
    for f in files:
        plan = json.load(open(f)).get("plan", [])
        calls = []
        for st in plan:
            if st.get("type") == "FunctionStep":
                fn = st.get("function", {})
                out = fn.get("output") or {}
                calls.append({"name": fn.get("name"), "status": out.get("statusCode") or out.get("outcome"),
                              "output": clean(out)})
        turns.append(calls)
    return turns


def reseed(org):
    subprocess.run([sys.executable, os.path.join(ROOT, "scripts", "seed-data", "seed_demo_data.py"), "--org", org],
                   cwd=ROOT, capture_output=True, text=True, timeout=900)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--org", default=os.environ.get("SF_ORG", "my-org"))
    ap.add_argument("--reps", type=int, default=3)
    ap.add_argument("--only", default="")
    ap.add_argument("--pause", type=float, default=3.0, help="seconds between conversations (gentle on the platform)")
    a = ap.parse_args()
    spec = json.load(open(os.path.join(HERE, "gate_scenarios.json")))["scenarios"]
    if a.only:
        keep = set(a.only.split(","))
        spec = [s for s in spec if s["id"] in keep]
    logins = {k: login(k) for k in CREDS}
    runs, stamp = [], time.strftime("%Y%m%d-%H%M%S")
    reseed(a.org)
    for rep in range(1, a.reps + 1):
        for sc in spec:
            if sc.get("reseed") and not (rep == 1 and sc is spec[0]):
                reseed(a.org)
            turns = [{"say": t} for t in sc["turns"]]
            res = runner.run_scenario(a.org, {"id": sc["id"], "turns": turns}, logins)
            steps = trace_steps(res.get("session", "")) if res.get("session") else []
            convo = []
            for i, t in enumerate(res.get("turns", [])):
                convo.append({"user": mask(t["utterance"]), "agent": t["response"], "subagent": t.get("subagent"),
                              "actions": t.get("actions", []), "calls": steps[i] if i < len(steps) else []})
            checks = []
            for chk in sc.get("org_checks", []):
                rows = runner.soql(a.org, chk["soql"])
                checks.append({"label": chk["label"], "expected": chk["expect_rows"],
                               "actual": None if rows is None else len(rows),
                               "ok": rows is not None and len(rows) == chk["expect_rows"]})
            runs.append({"id": sc["id"], "gate": sc["gate"], "rep": rep, "error": res.get("error"),
                         "platform_error": any(PLATFORM_ERROR in (c["agent"] or "").lower() for c in convo),
                         "turns": convo, "org_checks": checks})
            last = convo[-1]["agent"][:90].replace("\n", " ") if convo else res.get("error")
            print(f"rep {rep} {sc['id']}: actions={[c['actions'] for c in convo]} | {last}")
            time.sleep(a.pause)
    reseed(a.org)
    out = os.path.join(HERE, "results", f"runs_{stamp}.json")
    os.makedirs(os.path.dirname(out), exist_ok=True)
    json.dump({"created": stamp, "reps": a.reps, "runs": runs}, open(out, "w"), indent=1)
    print(f"Saved {len(runs)} runs -> {out}")


if __name__ == "__main__":
    main()
