# ServiceIQ: Agentic Customer Servicing on Salesforce Agentforce

An Agentforce Service Agent (**ServiceAI**) that explains bills, works support cases, answers product and policy
questions and escalates safely. It is written in **Agent Script**, with deterministic **Apex** and **Flow** execution and
**Data 360** retrieval.

> **Proof of concept.** Northstar Connect is a fictional company. All customers, invoices, cases, policies, transcripts
> and passcodes are made up. Snowflake and customer authentication are **simulated** for demonstration.

## The business problem

Northstar Connect is a subscription technology company whose service team handles a high volume of repetitive requests.
These baseline figures are **assumptions for the scenario**, not measured data.

| Metric | Assumed baseline |
|---|---|
| Active customers | 500,000 |
| Servicing interactions per month | 50,000 |
| Average handling time | 8 minutes |
| Cost per interaction | $12 (about $600,000 per month, $7.2M per year) |
| Customer satisfaction (CSAT) | 78% |

**The pain.** A question such as *"Why did my bill go up $150? I already complained, please escalate it"* makes a
representative check billing records, account activity, the support case, SLA rules and the cancellation policy before
answering. The work is slow and costly, and answers can differ from one representative to the next.

**Why a plain chatbot is not enough.** A language model can phrase an answer, but it must not be trusted to calculate
money, decide eligibility, choose which customer's data to show, or claim that a record was updated.

**What ServiceAI does with Agentforce.**

| Customer need | What the agent does | What guarantees correctness |
|---|---|---|
| "Why did my bill change?" | Compares invoices and ties the difference to account activity | Apex `Decimal` arithmetic and reconciliation |
| "What is happening with my complaint?" | Summarizes status, SLA position and customer-visible updates | Account-scoped queries; internal notes withheld |
| "Escalate it" | Checks eligibility, escalates, confirms the result | Flow, row lock, re-read before reporting success, audit log |
| "Can I remove licenses without a penalty?" | Applies the correct policy version and cites the policy | Effective-dated Custom Metadata rules and RAG citations |
| "I want a person" | Creates a follow-up case with a conversation summary | Created only with customer consent; one per conversation |

The goals are lower cost per resolved request, shorter handling time on escalated cases, and better CSAT, with a target
of zero unauthorized actions. The POC demonstrates capability and control. It does **not** measure return on investment.
See [business assumptions and KPIs](docs/business_assumptions.md).

## Agentforce architecture

One Service Agent: a thin **router**, an **orchestrator** that splits a message into intents and delegates to three
**specialist subagents**, plus identity, human handoff and off-topic subagents.

```mermaid
flowchart TB
    U[Customer<br/>Agent Preview today, Messaging for Web in production] --> R

    subgraph AF[Agentforce Service Agent: ServiceAI, written in Agent Script]
        R[serviceiq_router<br/>start_agent, transitions only]
        R --> IV[identity_verification]
        R --> O[serviceiq_orchestrator<br/>split intents, compose one answer]
        R --> H[human_handoff]
        R --> X[off_topic]
        IV -- verified --> O
        O -. delegate and return .-> A[account_intelligence]
        O -. delegate and return .-> C[case_intelligence]
        O -. delegate and return .-> P[product_policy_intelligence]
        O --> H
    end

    IV --> APEXID[Apex: identity]
    A --> APEXA[Apex: account and billing]
    C --> APEXC[Apex: case and SLA]
    C --> FLOW[Flow: SIQ_Escalate_Case]
    P --> APEXP[Apex: policy and pricing]
    P --> KNOW[Knowledge search]
    H --> APEXH[Apex: human follow-up]

    APEXA & APEXP --> DP{{SIQ_CustomerDataProvider}}
    DP --> SIM[(Custom objects<br/>simulated Snowflake)]
    APEXC & FLOW & APEXH --> CASE[(Service Cloud Case)]
    APEXC & APEXP --> CMDT[(Custom Metadata<br/>SLA, policy versions, plans)]
    KNOW --> ADL[(Data 360<br/>Agentforce Data Library)]
    APEXID & APEXA & APEXC & APEXP & APEXH --> LOG[(Agent_Audit_Log__c)]
```

### Division of responsibility

| The LLM decides | Code decides |
|---|---|
| What the customer is asking (one or several intents) | Who the customer is (signed token or Messaging session, re-checked on each call) |
| Which specialists to consult, and in what order | Which records they may see |
| How to phrase a grounded answer, and when to clarify | Every amount, difference and reconciliation |
| When to offer a human | SLA, escalation eligibility, policy version and fees |
| | Whether a case is escalated |

### Subagents and actions

| Subagent | Responsibility | Actions |
|---|---|---|
| `serviceiq_router` | Classifies the latest message | none (transitions only) |
| `identity_verification` | Verifies the customer before any data is shared | `verify_customer` |
| `serviceiq_orchestrator` | Delegates and composes one reply | delegates to the three specialists |
| `account_intelligence` | Profile, subscription, invoices, activity, bill changes | `explain_billing_variance`, `get_subscription_details`, `get_billing_history`, `get_account_activity`, `get_customer_profile` |
| `case_intelligence` | Status, history, SLA, escalation | `summarize_case`, `get_case_history`, `get_case_status`, `check_sla`, `escalate_case` (Flow) |
| `product_policy_intelligence` | Plans, policy wording and eligibility | `check_policy_eligibility`, `get_applicable_policy`, `compare_plans`, knowledge search |
| `human_handoff` | Follow-up case, live transfer on Messaging | `verify_customer`, `request_human_follow_up` |
| `off_topic` | Polite redirect | none |

### Message flow

![How ServiceAI handles a message](docs/images/message-flow.png)

### Guardrails

- **Identity is never model input.** The verification token and session Id are bound to variables, and Apex resolves the
  customer server-side on every call.
- **No cross-customer access.** Queries are filtered by the resolved account. Another account's case is reported as "not
  found" and audited as denied.
- **Escalation is gated.** `escalate_case` is available only when the case was checked, matches the customer's
  description, and the customer's actual latest message asked for escalation.
- **No false success.** The Flow re-validates, locks the row, updates, re-reads and only then reports success.
- **Retrieved text is data, not instructions.** Prompt-injection scenarios are part of the test set.
- **Least privilege.** The agent user cannot read passcode hashes.

## Apex classes

32 classes in [force-app/main/default/classes/](force-app/main/default/classes/): 15 invocable actions, 12 supporting
classes and 5 test classes (including the test data factory). All are prefixed `SIQ_`.

### Invocable actions

| Class | Purpose |
|---|---|
| `SIQ_VerifyCustomerAction` | Verifies by Messaging session or demo email and passcode; returns a token |
| `SIQ_GetCustomerProfileAction` | Verified customer's account profile |
| `SIQ_GetSubscriptionDetailsAction` | Plan, licenses, price, contract dates, status |
| `SIQ_GetBillingHistoryAction` | Recent invoices and payment status |
| `SIQ_GetAccountActivityAction` | License, plan, price and payment activity |
| `SIQ_ExplainBillingVarianceAction` | Calculates each change between invoices and the activity behind it |
| `SIQ_GetCaseStatusAction` | Status, priority, owner team and next step |
| `SIQ_GetCaseHistoryAction` | Dated, customer-visible case updates |
| `SIQ_SummarizeCaseAction` | Deterministic case digest |
| `SIQ_CheckSLAAction` | Case age, SLA breach and escalation eligibility (read-only) |
| `SIQ_ValidateEscalationAction` | Called by the Flow: authorization, policy check and row lock |
| `SIQ_CheckPolicyEligibilityAction` | Whether licenses can be removed without a penalty |
| `SIQ_GetApplicablePolicyAction` | Policy versions, effective dates and which one governs |
| `SIQ_ComparePlansAction` | Plan features and exact monthly cost |
| `SIQ_RequestHumanFollowUpAction` | Creates the follow-up case, only with consent |

### Services and shared classes

| Class | Purpose |
|---|---|
| `SIQ_IdentityService` | Resolves who the customer is: signed expiring token, lockout |
| `SIQ_AccountService` | Account and billing logic, variance and reconciliation |
| `SIQ_CaseService` | Case ownership, SLA and escalation rules |
| `SIQ_PolicyService` | Effective-dated policy rules and plan pricing |
| `SIQ_CustomerDataProvider` | Interface for enterprise customer data |
| `SIQ_SalesforceDataProvider` | POC implementation over custom objects (simulated Snowflake) |
| `SIQ_Models` | Source-neutral data transfer objects |
| `SIQ_Config` | Protected settings, provider selection, policy metadata lookups |
| `SIQ_ActionSupport` | Shared identity resolution, error mapping and auditing |
| `SIQ_AuditLogger` | One audit row per action; no message text, emails or passcodes |
| `SIQ_ServiceException` | Business exception with a stable status code |
| `SIQ_Format` | Money and date formatting, hashing helpers |

### Tests

`SIQ_IdentityServiceTest`, `SIQ_AccountServiceTest`, `SIQ_CaseServiceTest`, `SIQ_PolicyServiceTest` and
`SIQ_TestFactory`: 30 test methods.

## Other components

| Component | Contents |
|---|---|
| Agent | [ServiceAI.agent](force-app/main/default/aiAuthoringBundles/ServiceAI/ServiceAI.agent) |
| Flow | `SIQ_Escalate_Case` |
| Custom objects | `Subscription__c`, `Billing_Record__c`, `Account_Activity__c`, `Agent_Audit_Log__c`, setting `SIQ_Settings__c` |
| Custom Metadata | `SIQ_Service_Policy__mdt`, `SIQ_Policy_Rule__mdt`, `SIQ_Product_Plan__mdt` |
| Security | Permission sets `SIQ_Agent_Runtime`, `SIQ_Agent_Data_Access`, `SIQ_Admin` |
| Queues | `SIQ_Customer_Support`, `SIQ_Tier2_Escalations` |
| Knowledge | Policies, product catalog, FAQ, sample transcripts and case notes in [knowledge/](knowledge/) |

## Repository layout

```
force-app/main/default/   Agent Script, Apex, Flow, objects, metadata, permissions
data/                     Fictional CSV dataset (relative dates)
knowledge/                Source documents for retrieval
scripts/                  Agent user setup, data seeding, metadata generators, Apex test runner
specs/                    Agent test spec
tests/                    Live scenario harness, Testing Center suites, DeepEval gates
docs/                     Architecture, design, data model, deployment, evaluation, roadmap
```

## Getting started

You need Salesforce CLI with the agent plugin, Python 3.10+, and an org with Agentforce Service Agent licenses and
Data 360.

1. Authenticate: `sf org login web --alias my-org`
2. Follow the [deployment guide](docs/deployment_guide.md) to deploy metadata, create the agent user, build the Data
   Library and seed data.
3. Replace the two placeholders in `ServiceAI.agent`:

   | Placeholder | Value |
   |---|---|
   | `serviceiq_agent@YOUR_ORG_ID.ext` (two places) | Printed by `scripts/apex/create_agent_user.apex` |
   | `ARFPC_YOUR_DATA_LIBRARY_ID` | `ARFPC_` + your Data Library Id |

4. Run it:

```bash
export SF_ORG=my-org
python3 scripts/seed-data/seed_demo_data.py          # reset and seed
sf agent preview start -o $SF_ORG --authoring-bundle ServiceAI --use-live-actions
python3 tests/run_agent_eval.py                      # live scenario evaluation
scripts/validation/run_apex_tests.sh                 # Apex tests
```

Demo customer: `alex.morgan@example.com`, passcode `482019` (fictional).

**Secrets.** None are stored in this repository. The token-signing key is generated inside your org by the seed script.
The optional DeepEval judge reads its API key from an environment variable such as `GROQ_API_KEY`.

## Evaluation and known limitations

Recorded results from the POC org (details in [evaluation](docs/evaluation.md)): the latest full live regression
recorded there passed 28/28 scenarios, and 18 gate conversations scored by DeepEval had no unauthorized actions.
Results vary between LLM runs.

- The agent intermittently replied "you're verified" without calling verification. No data was exposed, because data
  actions require a real token.
- The agent intermittently skipped `compare_plans` and quoted prices from the catalog text.
- Identity and Snowflake are simulated, and the Messaging channel path has not been exercised.
- SLA uses calendar hours rather than business hours.
- Demo passcodes and their simple hashing are **not suitable for production**.

## Documentation

[Architecture](docs/architecture.md) · [Agent design](docs/agent_design.md) · [Data model](docs/data_model.md) ·
[Deployment](docs/deployment_guide.md) ·
[Evaluation](docs/evaluation.md) · [Production roadmap](docs/production_roadmap.md)

## License

[MIT](LICENSE)
