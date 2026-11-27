# ServiceIQ — Data Model

Principle: use standard objects and fields wherever they carry the meaning; add custom objects only for data that would
live in Snowflake in production, and label it as simulated.

## Standard objects

| Object | Standard fields used | Custom fields added (why) |
|---|---|---|
| Account | Name, AccountNumber (`NC-10482`), BillingAddress, Description | `Customer_Segment__c` (picklist: Enterprise, Mid-Market, SMB), `Account_Status__c` (Active, Suspended, Closed) — no standard equivalents |
| Contact | FirstName, LastName, Email, AccountId | `Customer_Identifier__c` (unique external ID = enterprise customer key, maps to Snowflake), `Demo_Passcode_Hash__c` (**DEMO ONLY**, SHA-256; agent user has no FLS) |
| Case | CaseNumber, AccountId, ContactId, Subject, Description, Status (incl. existing `Escalated`), Priority, Type (+ `Billing`, `Account`, `Product` values), Origin, OwnerId, CreatedDate, ClosedDate, **IsEscalated** | `Escalated_On__c`, `Escalation_Reason__c` — no standard timestamp/reason for escalation without Entitlements |
| CaseComment | CommentBody, **IsPublished** (customer-visible vs internal), CreatedDate | — (IsPublished is how internal notes are kept from customers) |

## Custom objects (simulated Snowflake)

All three are master-detail to Account (sharing follows the account; deleting an account removes them) and carry
`Source_System__c = 'Simulated Snowflake (POC)'`.

**Subscription__c** — Name (subscription number), `Product_Plan__c`, `Number_of_Licenses__c`, `Monthly_Price__c`,
`Contract_Start_Date__c`, `Contract_End_Date__c`, `Subscription_Status__c`, `Has_Custom_Terms__c`.

**Billing_Record__c** — Name (invoice number), `Subscription__c`, `Billing_Period_Start__c`, `Billing_Period_End__c`,
`Billing_Date__c`, `Licenses_Billed__c`, `Base_Subscription_Amount__c`, `Additional_License_Charges__c`, `Discounts__c`,
`Taxes__c`, **`Total_Amount__c` (formula: base + additional − discounts + taxes)**, `Payment_Status__c`.
The total is a platform formula so it cannot drift from its components.

**Account_Activity__c** — Auto-number, `Subscription__c`, `Activity_Type__c` (License Added/Removed, Plan Changed, Price
Change, Discount Applied, Payment Received, Contract Renewed, Admin Login, Support Contact), `Activity_Date__c`,
`Description__c`, `Previous_Value__c`, `New_Value__c`.

## Audit

**Agent_Audit_Log__c** — Auto-number `AUD-000001`, `Agent_Action__c`, `Execution_Status__c` (Success, Not Found, Not
Eligible, Denied, Invalid Input, Failed), `Status_Code__c`, `Related_Account__c`, `Related_Case__c`,
`Interaction_Id__c`, `Correlation_Id__c`, `Error_Message__c` (technical, never shown to customers), `Subject_Key__c`
(SHA-256 of a verification identifier, used for lockout). CreatedDate/CreatedBy are the timestamp and actor (the agent
user). Stores **no** message text, emails, passcodes or tokens. Native Field History / Setup Audit Trail cover config
changes; Agentforce session traces cover reasoning.

## Configuration (no code change to tune)

| Custom Metadata | Records | Used by |
|---|---|---|
| `SIQ_Service_Policy__mdt` | High (24h target, escalate after 1 day), Medium (72h, 3 days), Low (120h, 5 days); queue `SIQ_Tier2_Escalations`; ref EP-2.1 | SLA + escalation rules |
| `SIQ_Policy_Rule__mdt` | License Reduction v1.0 (2025-01-01→2026-06-30, 14 days, 50%), v2.0 (from 2026-07-01, 30 days, 25%) | Effective-dated eligibility |
| `SIQ_Product_Plan__mdt` | Starter, Business, Enterprise, Enterprise Plus (price, included licenses, per-license price, support, SLA, features) | Plan comparison, variance price check |

`SIQ_Settings__c` (protected hierarchy setting): token secret (generated in-org by the seed script, never in source),
token TTL, lockout threshold, data provider class.

## Queues
`SIQ_Tier2_Escalations` (escalated cases), `SIQ_Customer_Support` (human follow-up cases).

## Entity relationships

```mermaid
erDiagram
    Account ||--o{ Contact : has
    Account ||--o{ Case : has
    Account ||--o{ Subscription__c : "master-detail"
    Account ||--o{ Billing_Record__c : "master-detail"
    Account ||--o{ Account_Activity__c : "master-detail"
    Subscription__c ||--o{ Billing_Record__c : bills
    Subscription__c ||--o{ Account_Activity__c : "relates to"
    Contact ||--o{ Case : raises
    Case ||--o{ CaseComment : "public + internal notes"
    Account ||--o{ Agent_Audit_Log__c : "audited actions"
    Case ||--o{ Agent_Audit_Log__c : "audited actions"
```

## Sample dataset (data/*.csv, all fictional, dates relative to seed day)

10 accounts · 12 contacts · 10 subscriptions · 29 invoices · 34 activities · 18 cases · 15 case comments ·
12 knowledge documents (6 policy/product/FAQ, 5 redacted transcripts, 1 historical case-note file).

| Customer | Scenario |
|---|---|
| Alex Morgan · NC-10482 · Enterprise Plus | **Primary demo**: $350 → $500 (+2 licenses activated T-29 = Oct 15 when seeded 2026-11-13); billing dispute (Medium, open 5 days → eligible); SSO question (Low, 1 day → not eligible); closed case |
| Jordan Lee · NC-20991 | "Other customer" for unauthorized-access tests |
| Sam Okafor · NC-30517 | Licenses added 45 days ago → penalty applies (CP-3 v2.0) |
| Priya Natarajan · NC-41206 | Custom contract terms → NEEDS_REVIEW → human |
| Marcus Brennan · NC-52240 | Licenses activated 2026-05-20 → governed by superseded CP-3 v1.0; only closed cases |
| Elena Silva · NC-63318 | Case already escalated |
| Noah Patel · NC-74405 | Single invoice → INSUFFICIENT_HISTORY |
| Grace & David Kim · NC-85126 | Billing case open ~1 day → not eligible |
| Olivia & Ethan Brooks · NC-96037 | High priority, 24h SLA breached → eligible |
| Liam Walsh · NC-10759 | Plan upgrade → base-price variance |

Demo passcodes are in `data/contacts.csv` (fictional; only hashes are stored in the org).
