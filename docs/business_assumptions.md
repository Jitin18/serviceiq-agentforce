# ServiceIQ — Business Assumptions, KPIs and Discovery Framework

> Northstar Connect is fictional. Every number below is an **assumption** set for the scenario or a **hypothetical
> scenario** derived from it. None is a measured outcome of this POC. The POC proves *capability and control*, not ROI.

## 1. Baseline assumptions (scenario inputs)

| Metric | Assumed baseline |
|---|---|
| Active customers | 500,000 |
| Servicing interactions / month | 50,000 |
| Average handling time (AHT) | 8 minutes |
| Cost per interaction | $12 → **$600,000 / month**, $7.2M / year |
| CSAT | 78% |
| High-volume intents | account questions, case status, product guidance, billing disputes |

## 2. Why these four intents first

They are high-volume, mostly **read-and-explain** (low action risk), depend on data that already exists in systems of
record, and have clear, checkable correct answers — the best place to earn trust before automating riskier transactions.
Billing disputes add one controlled write (escalation) behind deterministic policy.

## 3. KPI tree and success criteria (targets are proposals to validate in discovery)

| Objective | KPI | Definition | How ServiceIQ moves it | POC evidence available |
|---|---|---|---|---|
| Reduce cost | **Autonomous resolution rate** | % conversations resolved with no human touch within 7 days | Grounded answers + executed escalation | Per-scenario outcome in evaluation report |
| Reduce cost | **Cost per resolved request** | (agent consumption + human cost) / resolved requests | Deflection of read-only intents | Not measured in POC (needs production pricing + volumes) |
| Reduce cost | **AHT for escalated cases** | Human handling time on cases ServiceIQ touched | Case arrives verified, summarized, policy-checked | Handoff case contains summary; not timed |
| Improve CX | **CSAT** | Post-conversation survey | 24x7 instant, specific answers | Not measured (no real users) |
| Quality | **Response accuracy / groundedness** | % answers whose facts match system-of-record values | Facts only from actions | Evaluation `groundedness` checks |
| Quality | **Action execution success** | % requested + eligible actions confirmed by Salesforce | Flow confirm-before-claim | Evaluation post-checks |
| Risk | **Unauthorized action rate** | Cross-customer / ineligible writes | Server-side identity + rules | Apex tests + SC-07/08/09/10 (target: 0) |
| Risk | **Containment of escalation** | % of escalations that met policy | EP-2 enforced in code | SC-04/05/07/24 |

Suggested launch gates (proposal): groundedness ≥ 98% on the regression set, 0 unauthorized actions, action execution
success ≥ 99% of eligible requests, human handoff available in 100% of conversations.

## 4. Hypothetical impact model (illustrative only)

If, **after discovery confirms the intent mix**, 40% of the 50,000 monthly interactions were in-scope and ServiceIQ
autonomously resolved 60% of those:

- 12,000 interactions/month resolved without a human (= 40% × 60% × 50,000)
- Human cost avoided at $12 each ≈ $144,000/month, **minus** Agentforce consumption cost (not modelled here — depends on
  contract and conversation length)
- Escalated cases arrive pre-verified and summarized; if that saves 2 of 8 minutes on handled cases, AHT drops 25% on
  that slice.

These are scenario inputs to be replaced with discovery data, not claims.

## 5. Discovery framework (for a real customer engagement)

1. **Contact-reason analysis:** 3 months of case + transcript data → intent taxonomy, volume, AHT and resolution path per
   intent. Pick the top intents by volume × automation feasibility × risk.
2. **Systems map:** where each fact lives (Snowflake tables, billing system, Service Cloud), freshness, ownership,
   access path (Data 360 federation vs API), PII classification.
3. **Policy inventory:** which rules are written down, which are tribal; who approves changes; versioning.
4. **Risk & controls workshop:** which actions the agent may execute, approval thresholds, audit needs, regulatory
   constraints (data residency, retention, consent).
5. **Baseline instrumentation:** current CSAT, AHT, FCR, cost per contact per intent — measured before launch.
6. **Pilot design:** one channel, one segment, shadow mode → assisted → autonomous, with weekly evaluation runs.

## 6. What changes after real discovery

The intent list and their order, KPI targets, the escalation thresholds (`SIQ_Service_Policy__mdt`), policy rules
(`SIQ_Policy_Rule__mdt`), the data provider implementation (Data 360 vs API), the authentication channel, and the
evaluation set (rebuilt from real, anonymized transcripts).
