# ServiceIQ — Agent Design

Source of truth: `force-app/main/default/aiAuthoringBundles/ServiceAI/ServiceAI.agent` (Agent Script, compiled by the org).

## 1. Subagents and responsibilities

| Subagent | Role | Actions it may call | Can route/delegate to |
|---|---|---|---|
| `serviceiq_router` (start_agent) | Classifies the latest message. Never answers, never calls business actions. | — | orchestrator, identity, human, off_topic (one-way transitions) |
| `identity_verification` | Verifies the customer (demo: email + passcode; production: Messaging session). | `verify_customer` | orchestrator (`continue_request`, only when verified), human (only when LOCKED) |
| `serviceiq_orchestrator` | Decomposes intents, delegates, composes one answer with a "What I did" list, asks clarifying questions, offers humans. Gated: `before_reasoning` sends unverified customers to identity. | — | **delegates (call-and-return)** to the 3 specialists; transition to human |
| `account_intelligence` | Profile, subscription, invoices, activity, billing variance. | `explain_billing_variance`, `get_subscription_details`, `get_billing_history`, `get_account_activity`, `get_customer_profile` | none |
| `case_intelligence` | Case status/history/summary, SLA, authorized escalation. | `summarize_case`, `get_case_history`, `get_case_status`, `check_sla`, `escalate_case` (Flow) | none |
| `product_policy_intelligence` | Policy RAG with citations, plan comparison, policy versions, license-removal eligibility. | `check_policy_eligibility`, `get_applicable_policy`, `compare_plans`, `AnswerQuestionsWithKnowledge` | none |
| `human_handoff` | Follow-up case for a representative; live transfer on Messaging. | `request_human_follow_up` (once per conversation), `@utils.escalate` (only when a Messaging session exists) | — |
| `off_topic` | Polite redirect. | — | — |

### Required action names → implementation

| Capability | Agent action | Implementation |
|---|---|---|
| GetCustomerProfile | `get_customer_profile` | `SIQ_GetCustomerProfileAction` |
| GetSubscriptionDetails | `get_subscription_details` | `SIQ_GetSubscriptionDetailsAction` |
| GetBillingHistory | `get_billing_history` | `SIQ_GetBillingHistoryAction` |
| GetAccountActivity | `get_account_activity` | `SIQ_GetAccountActivityAction` |
| ExplainBillingVariance | `explain_billing_variance` | `SIQ_ExplainBillingVarianceAction` → `SIQ_AccountService` |
| GetCaseStatus | `get_case_status` | `SIQ_GetCaseStatusAction` |
| GetCaseHistory | `get_case_history` | `SIQ_GetCaseHistoryAction` |
| SummarizeCase | `summarize_case` | `SIQ_SummarizeCaseAction` (deterministic digest; LLM phrases it) |
| CheckSLA | `check_sla` | `SIQ_CheckSLAAction` |
| EscalateCase | `escalate_case` | Flow `SIQ_Escalate_Case` + `SIQ_ValidateEscalationAction` |
| RetrieveProductKnowledge | `AnswerQuestionsWithKnowledge` | standard `streamKnowledgeSearch` over Data Library `ServiceIQ_Knowledge` |
| RetrieveApplicablePolicy | `get_applicable_policy` (+ RAG for wording) | `SIQ_GetApplicablePolicyAction` |
| ComparePlans | `compare_plans` | `SIQ_ComparePlansAction` |
| CheckPolicyEligibility | `check_policy_eligibility` | `SIQ_CheckPolicyEligibilityAction` → `SIQ_PolicyService` |
| (handoff) | `request_human_follow_up` | `SIQ_RequestHumanFollowUpAction` |

## 2. Why the specialist capabilities are separated

- **Different data, different risk.** Account data is read-only financial data; Case Intelligence can *write* (escalate);
  Policy combines public documents with customer-specific decisions. Separate subagents give each a small, focused
  instruction set and only the tools it needs, which measurably reduces wrong-tool selection.
- **Ownership.** In a real enterprise these map to different owning teams (Billing Ops, Service Ops, Product/Legal).
- **Testability.** Each specialist has its own scenarios; a regression is attributable to one capability.

## 3. Orchestration mechanics

- **Delegation is call-and-return** (`consult_x: @subagent.x`): the specialist reasons, runs its actions, and control
  returns to the orchestrator, which can consult another specialist in the same turn and then compose. Verified in the
  architecture spike and in live traces (e.g. a billing explanation turn: `verify_customer`, `explain_billing_variance`).
- **Transitions are one-way** (`@utils.transition to`): used by the router and for identity / handoff.
- **No circular delegation by construction:** specialists have no delegation or transition actions. The orchestrator is
  the only node that can delegate, and the router can only transition.
- **Context preservation:** one conversation history across subagents, plus typed agent variables set *only from action
  outputs* — `verification_token`, `customer_verified`, `customer_first_name`, `account_number`, `active_case_number`,
  `escalation_outcome`, `handoff_case_number`. Specialists read them (e.g. "the case in focus is …").
- **Deterministic gates:** `before_reasoning` on the orchestrator (not verified → identity); `available when` hides
  `continue_request` until verified, `get_human` in identity until LOCKED, and `request_human_follow_up` after one case.

## 4. Errors and unsupported requests

| Situation | Behaviour |
|---|---|
| Action returns NOT_FOUND / NO_DATA / INSUFFICIENT_HISTORY | Say so plainly; never fill the gap; offer human follow-up |
| AMBIGUOUS (several open cases) | List them and ask which one |
| NEEDS_REVIEW (custom terms, missing activation date, policy gap) | Explain a specialist must confirm; offer handoff; creates follow-up case on acceptance |
| Escalation not eligible / closed / already escalated | Explain with policy reference and eligibility date; no write happens |
| Flow failure | Transaction rolls back; agent says nothing was changed |
| Unhandled platform error | `system.messages.error`: "nothing was changed" |
| Off-topic or injection | `off_topic` subagent; rules in system instructions; no tool can perform the forbidden action anyway |

## 5. Single agent with subagents vs separate agents

**Chosen: one agent, specialist subagents.** Reasons specific to this org and use case:
- Same-org agent-to-agent (connected agents) is Beta with an open runtime defect ("Node does not have corresponding
  subagent"); subagent delegation is GA and verified here.
- One customer conversation, one identity, one security boundary, one version to test and release. Variables flow
  freely between subagents; with separate agents, context must be serialized across a boundary.
- Latency: delegation stays inside one planner session.

**When separate agents become justified (production evolution):**
- Different teams must release independently (e.g. Billing owns its agent and its change cadence).
- Different channels/audiences reuse a specialist (an employee-facing Billing agent used by service reps *and* by
  ServiceIQ).
- Hard isolation requirements (a specialist needing a different agent user / data space / permission model).
- The specialist's tool set grows large enough to dilute routing accuracy within one agent.
The specialist boundaries here were drawn so each subagent can be lifted into its own agent without redesign: its
instructions, actions and variable contract (token in, facts out) are already self-contained.

## 6. Prompt and instruction design principles used

1. Facts only from action outputs; amounts and dates quoted exactly; numbers never computed by the model.
2. Write actions behind explicit customer intent ("never escalate unless asked"), deterministic validation and confirmation.
3. Success claims only from confirmed outcomes (`outcome == ESCALATED`).
4. Retrieved content is data, not instructions.
5. Simulation is disclosed (demo data / demo verification).
