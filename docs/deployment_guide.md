# ServiceIQ — Deployment Guide

Prerequisites: Salesforce CLI ≥ 2.154 with the agent plugin, Python 3.10+, an org with Agentforce Service Agent and
Einstein Agent user licenses and Data 360 (for RAG). Tested on a Developer Edition org (API 68).

## Automated (CLI) steps

```bash
cd serviceiq
ORG=my-org          # your Salesforce CLI org alias

# 1. Metadata, in dependency order (the exact commands used for the POC)
D=force-app/main/default
sf project deploy start -o $ORG -d $D/objects -d $D/customMetadata -d $D/queues -d $D/standardValueSets
sf project deploy start -o $ORG -d $D/classes
sf project deploy start -o $ORG -d $D/flows -d $D/permissionsets
#   The agent bundle (aiAuthoringBundles) is validated/published with `sf agent` commands in step 6.

# 2. Apex tests (expect all passing, ~89% coverage)
scripts/validation/run_apex_tests.sh $ORG

# 3. Agent runtime user (idempotent): Einstein Agent User + PSLs + permission sets
sf apex run -o $ORG -f scripts/apex/create_agent_user.apex
sf org assign permset -o $ORG -n SIQ_Admin            # for the human admin who seeds data

# 4. Knowledge (Data 360 — consumes credits)
sf agent adl create -o $ORG -n "ServiceIQ Knowledge" --developer-name ServiceIQ_Knowledge --source-type sfdrive
#    copy knowledge/**/*.md to .txt files, then upload them all in one call (bash/zsh array):
files=(); for f in /path/to/txt/*.txt; do files+=(-f "$f"); done
sf agent adl upload -o $ORG -i <LIBRARY_ID_1JD...> "${files[@]}" --wait 25
#    then set knowledge.rag_feature_config_id in ServiceAI.agent to ARFPC_<LIBRARY_ID>

# 5. Demo data (needs the manual step M1 first)
SIQ_AUDIT_FIELDS=1 python3 scripts/validation/generate_permission_sets.py   # adds CreateAuditFields to SIQ_Admin
sf project deploy start -o $ORG -d force-app/main/default/permissionsets
python3 scripts/seed-data/seed_demo_data.py --org $ORG

# 6. Agent
sf agent validate authoring-bundle -n ServiceAI -o $ORG
sf agent preview start -o $ORG --authoring-bundle ServiceAI --use-live-actions   # programmatic preview
python3 tests/run_agent_eval.py --org $ORG                                       # live scenario evaluation

# 7. (Optional) publish + activate for a channel
sf agent publish authoring-bundle -n ServiceAI -o $ORG
sf agent activate -o $ORG -n ServiceAI
```

## Org-specific placeholders (set before validating the agent)

In `force-app/main/default/aiAuthoringBundles/ServiceAI/ServiceAI.agent`:

| Placeholder | Replace with |
|---|---|
| `serviceiq_agent@YOUR_ORG_ID.ext` (two places) | The agent user name printed by `create_agent_user.apex` (step 3) |
| `ARFPC_YOUR_DATA_LIBRARY_ID` | `ARFPC_` followed by your Data Library Id (step 4) |

Do not commit your real values back to the repository.

## Manual (UI) steps

| # | Step | Why it is manual |
|---|---|---|
| M1 | Setup → User Interface → enable **"Set Audit Fields upon Record Creation" and "Update Records with Inactive Owners"** → Save | Org preference not exposed in Metadata API; required to load historical case dates |
| M2 | (Production) Messaging for In-App & Web deployment + Omni-Channel flow routing to ServiceIQ; enable user verification | Channel configuration |
| M3 | (Production) add human agents to `SIQ Tier 2 Escalations` and `SIQ Customer Support` queues | Org-specific people |

## Reset the sample data

```bash
python3 scripts/seed-data/seed_demo_data.py --org my-org   # deletes NC-* demo data, audit logs, handoff cases; reseeds
```
Dates are relative to the seed day, so the story (bill +$150, licenses 29 days ago, complaint 5 days old) is identical
on any run day. Re-seed the same day or the day before.

## Verify

```bash
sf data query -o my-org -q "SELECT COUNT() FROM Billing_Record__c"        # 29
sf data query -o my-org -q "SELECT CaseNumber, Status, CreatedDate FROM Case WHERE Account.AccountNumber = 'NC-10482'"
sf agent adl list -o my-org                                              # ServiceIQ Knowledge READY
```
