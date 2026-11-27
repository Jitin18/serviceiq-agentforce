# ServiceIQ — Production Readiness Roadmap

## What exists today vs what production needs

| Area | POC today | Production step | Phase |
|---|---|---|---|
| Customer data | Custom objects simulating Snowflake | Snowflake → Data 360 zero-copy federation; `SIQ_Data360DataProvider` behind the existing interface; data freshness SLAs | 1 |
| Identity | Email + demo passcode → signed token | Authenticated Messaging for In-App & Web (verified users) / Experience Cloud login; remove demo verification path and `Demo_Passcode_Hash__c` | 1 |
| Channel | Agent Preview | Messaging for Web deployment, Omni-Channel flow, live transfer via `@utils.escalate`, business-hours routing | 1 |
| Activation | Bundle validated and previewed; publish/activate on request | Publish version, activate, change control per version, rollback plan | 1 |
| Evaluation | 25-scenario live harness + 30 Apex tests | Agentforce Testing Center suite (`AiEvaluationDefinition`) in CI; nightly regression; retrieval eval set; red-team set | 1 |
| Knowledge | 12 files uploaded via CLI | Source from policy CMS with owner approval; automated re-index; document versioning (`Effective`, `Superseded`) in metadata; separate data spaces per audience | 2 |
| Transcripts | Redacted samples | Service Cloud Voice / Messaging transcripts with automated PII redaction before indexing; never index customer-specific content in a shared customer-facing library | 2 |
| Observability | `Agent_Audit_Log__c`, session traces | Agentforce analytics, Data 360 session tracing model, dashboards for the KPI tree, alerting on failure/denial spikes | 2 |
| SLA | Calendar hours from Custom Metadata | Entitlements + Milestones with Business Hours; escalation reads milestone status | 2 |
| Write actions | Escalation only | Additional transactional actions (e.g. license removal request) through Approval Processes / human approval, with idempotency keys | 3 |
| Multi-agent | Subagents | Promote specialists to separate agents where team ownership or reuse justifies it, once agent-to-agent is GA in the org | 3 |
| Scale | Synchronous audit DML | Platform Events for audit, load tests, limits review | 3 |
| Compliance | Fictional data | DPIA, retention policy for transcripts and audit, consent banner, data residency for Enterprise Plus | 1–2 |

## Rollout

1. **Shadow mode** (2–4 weeks): ServiceIQ drafts answers for human agents (employee-facing) on real traffic; measure
   groundedness and action correctness against what humans did.
2. **Assisted**: customer-facing for read-only intents (billing explanation, case status, policy questions) in one
   segment; escalations still human-executed.
3. **Autonomous** for escalation and handoff; expand segments by KPI gates (business_assumptions.md §3).

## Known limitations of this POC (honest list)

- Identity is simulated; the Messaging path is coded but not exercised (no live Messaging deployment in this test).
- Snowflake is simulated; no real federation or API latency/availability behaviour is exercised.
- SLA uses calendar hours, not business hours or Entitlement milestones.
- Seed data dates are relative to the seed day; re-seed before testing (the penalty-free window is 30 days from T-29).
- Evaluation is a scripted regression set (25 scenarios), not a statistically representative sample; LLM responses vary
  between runs, so results are reported per run.
- The agent is validated and previewed from its authoring bundle; it is not published/activated to a channel.
