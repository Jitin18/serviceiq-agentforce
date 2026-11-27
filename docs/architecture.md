# ServiceIQ — Solution Architecture

> Fictional enterprise: **Northstar Connect**. All customer data, documents and metrics are fictional.
> Status labels used throughout: **[Implemented]** built and deployed in a Developer Edition org · **[Tested]** verified by Apex tests
> or live agent evaluation · **[Simulated]** stands in for a production system · **[Proposed]** production design, not built.

## 1. One-paragraph summary

ServiceIQ is one Agentforce Service Agent (Agent Script) in which a **router** hands every service request to an
**orchestrator** subagent. The orchestrator splits the customer's message into intents and *delegates* (call-and-return)
to three **specialist subagents** — Account Intelligence, Case Intelligence, Product & Policy Intelligence — then composes
one grounded reply. The LLM decides *what the customer wants and which specialist to ask*; **Apex and Flow decide what is
true and what is allowed**: identity, money arithmetic, SLA, policy eligibility, case updates, duplicate prevention and
audit. Policy wording is retrieved from a **Data 360 Agentforce Data Library** (semantic RAG with citations).

## 2. POC vs production

| Layer | POC (what runs today) | Production (proposed) |
|---|---|---|
| Customer records, subscriptions, billing, activity | **[Simulated]** Salesforce custom objects `Subscription__c`, `Billing_Record__c`, `Account_Activity__c` (every row stamped `Source_System__c = 'Simulated Snowflake (POC)'`) | **[Proposed]** Snowflake → Data 360 (zero-copy data federation / data streams) or an authorized enterprise API via Named Credential |
| Data-access seam | **[Implemented]** `SIQ_CustomerDataProvider` interface returning source-neutral DTOs; `SIQ_SalesforceDataProvider` implementation; selected by `SIQ_Settings__c.Data_Provider_Class__c` | **[Proposed]** `SIQ_Data360DataProvider` (Data Cloud query API over DMOs) or `SIQ_ApiDataProvider` — same interface, no change to services or agent |
| Cases | **[Implemented]** Service Cloud `Case`, `CaseComment` (published vs internal) | Same |
| Knowledge / RAG | **[Implemented]** Agentforce Data Library `ServiceIQ_Knowledge` (Data 360, SFDRIVE, 12 documents, vector/hybrid retriever) | Same, sourced from the policy CMS; transcripts flow from Service Cloud Voice with PII redaction |
| Identity | **[Simulated]** email + fictional passcode → HMAC-signed, 2-hour token, lockout after 5 failures | **[Implemented path, not exercised]** authenticated Messaging for In-App & Web: `@MessagingSession.Id` → `MessagingEndUser.ContactId` |
| Reasoning / orchestration | **[Implemented]** Agentforce Service Agent `ServiceIQ` (Agent Script), router + orchestrator + 3 specialists + identity + handoff + off-topic | Same; optionally separate agents per domain team (see agent_design.md §5) |
| Deterministic execution | **[Implemented]** 15 Apex invocable actions, Flow `SIQ_Escalate_Case`, Custom Metadata rules | Same |
| Human escalation | **[Implemented]** follow-up case to `SIQ Customer Support` queue; Tier 2 queue for escalations; `@utils.escalate` wired for live chat | **[Proposed]** Omni-Channel routing with skills, live transfer on the Messaging channel |
| Observability | **[Implemented]** `Agent_Audit_Log__c` per action, Agentforce session traces | **[Proposed]** Agentforce analytics / Data 360 session tracing data model, dashboards on KPIs |

## 3. Component diagram

```mermaid
flowchart TB
    U[Customer<br/>Agent Preview today · Messaging for Web in production] --> R
    subgraph AF[Agentforce Service Agent: ServiceIQ · Agent Script]
        R[start_agent serviceiq_router<br/>transitions only]
        R --> IV[identity_verification]
        R --> O[serviceiq_orchestrator<br/>intent decomposition + composition]
        R --> H[human_handoff]
        R --> X[off_topic]
        IV -- verified --> O
        O -. delegate & return .-> A[account_intelligence]
        O -. delegate & return .-> C[case_intelligence]
        O -. delegate & return .-> P[product_policy_intelligence]
        O --> H
    end
    IV --> V[SIQ_VerifyCustomerAction]
    A --> AS[SIQ_AccountService<br/>variance math, reconciliation]
    C --> CS[SIQ_CaseService<br/>ownership, SLA, EP-2 rules]
    C --> F[Flow SIQ_Escalate_Case<br/>validate+lock → update → confirm → audit]
    F --> VA[SIQ_ValidateEscalationAction<br/>FOR UPDATE row lock]
    P --> PS[SIQ_PolicyService<br/>effective-dated CP-3 rules, plan pricing]
    P --> K[AnswerQuestionsWithKnowledge] --> ADL[(Data 360 Data Library<br/>ServiceIQ_Knowledge)]
    H --> HF[SIQ_RequestHumanFollowUpAction] --> Q1[(Queue: SIQ Customer Support)]
    AS & PS --> DP{{SIQ_CustomerDataProvider}}
    DP --> SIM[(Custom objects<br/>SIMULATED Snowflake)]
    DP -. production .-> SF[(Snowflake via Data 360 / API)]
    CS & VA --> CASE[(Service Cloud Case)]
    F --> Q2[(Queue: SIQ Tier 2 Escalations)]
    V & AS & CS & PS & F --> LOG[(Agent_Audit_Log__c)]
    CFG[(Custom Metadata<br/>SLA · policy versions · plans)] --> CS & PS
```

## 4. Request lifecycle (multi-intent example)

```mermaid
sequenceDiagram
    participant Cu as Customer
    participant R as Router
    participant IV as Identity
    participant O as Orchestrator
    participant A as Account Intel
    participant C as Case Intel
    participant Ap as Apex / Flow
    Cu->>R: "Bill +$150, I raised a complaint: explain, check it, escalate"
    R->>IV: transition (not verified)
    IV-->>Cu: ask for email + passcode
    Cu->>R: email + passcode
    R->>IV: transition
    IV->>Ap: SIQ_VerifyCustomerAction → signed token (variable, never shown)
    IV->>O: continue_request (transition)
    O->>A: delegate
    A->>Ap: ExplainBillingVariance(token) → +$150.00, licenses 5→7 on Oct 15, reconciled
    A-->>O: facts
    O->>C: delegate
    C->>Ap: CheckSLA(token, topic=Billing) → Medium, 5 days ≥ 3, 72h breached → ELIGIBLE (EP-2.1)
    C->>Ap: Flow SIQ_Escalate_Case → re-validate + lock → update → re-read → audit
    Ap-->>C: ESCALATED (confirmed by Salesforce)
    C-->>O: facts
    O-->>Cu: one answer + "What I did" list
```

## 5. Trust boundaries (why the LLM cannot do damage)

| Risk | Control | Where |
|---|---|---|
| Model invents identity / acts for another customer | Token and session Id are **bound** (`with x = @variables.y`), never model-filled; Apex re-resolves the customer on every call | `.agent`, `SIQ_IdentityService` |
| Cross-customer disclosure | Every query filtered by the server-resolved `AccountId`; another account's case is reported as "not found on your account" and audited `CROSS_ACCOUNT / Denied` | `SIQ_CaseService.findCase`, data provider |
| Wrong money | Totals are a formula field; differences, reconciliation and per-license price checks computed in Apex with `Decimal` | `Billing_Record__c.Total_Amount__c`, `SIQ_AccountService` |
| Wrong policy decision | Effective-dated rules in Custom Metadata; version chosen by activation date | `SIQ_Policy_Rule__mdt`, `SIQ_PolicyService` |
| Unauthorized / duplicate case update | Flow re-validates; Apex takes a `FOR UPDATE` row lock; update filtered on `IsEscalated = false`; success reported only after re-read | `SIQ_Escalate_Case`, `SIQ_ValidateEscalationAction` |
| Partial writes | Write steps have no fault path, so any DML error aborts the action transaction and the platform rolls back everything | Flow design |
| Internal notes leak | Only `CaseComment.IsPublished = true` is ever returned; internal notes are counted, not shown | `SIQ_CaseService.publicUpdates` |
| Prompt injection (user or retrieved) | System + specialist instructions treat retrieved text as data; no action can waive fees or reveal other accounts regardless of instructions | `.agent`; tested SC-19, SC-20 |
| Brute force on demo identity | 5 failures / 15 min → LOCKED (hashed subject key, no raw email stored) | `SIQ_IdentityService` |
| Least privilege | Agent user holds `SIQ_Agent_Runtime` only: read customer data, edit Case, create audit rows, no access to passcode hashes | permission sets |

## 6. Key platform findings (verified in this org, not assumed)

1. `start_agent` cannot hold call-and-return delegation (`Cannot resolve action target`); a regular subagent can.
   Evidence: spike bundle, `docs/evidence/delegation_spike_response.json`.
2. One subagent can delegate to several specialists **within a single turn** and compose one answer (trace showed
   `consult_billing` and `consult_case` in one planner turn).
3. Apex `Integer` action parameters must be declared `object` + `lightning__integerType` in Agent Script (preview
   validation error otherwise).
4. Autolaunched flows cannot use Roll Back Records → atomicity achieved by fail-closed write steps.
5. Salesforce Knowledge is disabled in the org; Data 360 is provisioned, so RAG uses an Agentforce Data Library.
