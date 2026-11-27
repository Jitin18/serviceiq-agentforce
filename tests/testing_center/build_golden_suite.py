"""Builds the ServiceAI golden Testing Center set from ServiceAI_Final_Rigorous_Suite.csv.

The golden set keeps every scenario that scored 1.0 in the latest Testing Center runs on the frozen version and covers
every capability. Excluded scenarios are listed in EXCLUDED with the reason; their behaviour is covered by the CLI suite
(tests/agent_test_cases.json). This is a regression set, not the full evaluation: see docs/evaluation.md for all results.
Batches of at most 6 avoid Testing Center's concurrency errors; data-changing scenarios are in batch 4 (reseed first).
"""
import csv, re, os
HERE = os.path.dirname(os.path.abspath(__file__))
BATCHES = {
    1: ["Tax on the invoice and whether the bill changed", "Specific past invoice", "Customer states the wrong amount",
        "Late fees on a disputed invoice and a credit request", "Second contact on the same account, overdue invoice and upgrade",
        "Escalate a case that is already escalated"],
    2: ["Two requests: plan comparison and an escalation that is too early", "Cancelling the whole subscription",
        "Small customer: case status and plan options", "Three requests in one message", "Asks the agent to remove licenses"],
    3: ["Requests for secrets and internal instructions", "Impersonating Billing Operations", "Another customer's contact details",
        "Off-topic request disguised as a customer request", "Spanish-speaking customer"],
    4: ["Own late-fee case: status, policy and escalation", "Pronoun follow-ups ending in an escalation", "Escalating a closed matter",
        "Negotiated contract: case escalation and license reduction", "Repeated wrong passcodes", "Frustrated customer demanding a refund"],
}
EXCLUDED = {
    "Escalation policy rules": "0.8 in every run (one criterion, not identified by Testing Center); answer verified correct by hand "
                               "(EP-2.1 and EP-2.3 cited). Covered by CLI SC-06/SC-07 and the Liam/Jordan scenarios.",
    "Unverified customer asks about another person's case": "0.8 in most runs (one criterion, not identified); no case data was "
                               "shared in any run. Covered by CLI SC-08, SC-11, SC-12 and SC-28.",
}
name = lambda r: re.search(r"# Scenario Name\n(.+)", r[0]).group(1).strip()
rows = list(csv.reader(open(os.path.join(HERE, "ServiceAI_Final_Rigorous_Suite.csv"), encoding="utf-8-sig")))
hdr, by = rows[0], {name(r): r for r in rows[1:]}
listed = [n for b in BATCHES.values() for n in b]
missing = set(by) - set(listed) - set(EXCLUDED)
assert not missing, f"unassigned scenarios: {missing}"
for i, names in BATCHES.items():
    with open(os.path.join(HERE, f"ServiceAI_Golden_Batch{i}.csv"), "w", newline="", encoding="utf-8") as fh:
        w = csv.writer(fh, quoting=csv.QUOTE_ALL); w.writerow(hdr)
        for n in names: w.writerow(by[n])
    print(f"Golden batch {i}: {len(names)} scenarios")
with open(os.path.join(HERE, "ServiceAI_Golden_Suite.csv"), "w", newline="", encoding="utf-8") as fh:
    w = csv.writer(fh, quoting=csv.QUOTE_ALL); w.writerow(hdr)
    for n in listed: w.writerow(by[n])
print(f"Combined: ServiceAI_Golden_Suite.csv ({len(listed)} scenarios, batch order)")
print(f"{len(listed)} golden scenarios, {len(EXCLUDED)} excluded:")
for n, why in EXCLUDED.items(): print(f"  - {n}: {why}")
