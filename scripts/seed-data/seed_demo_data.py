#!/usr/bin/env python3
"""Seeds (or re-seeds) the fictional Northstar Connect dataset into a Salesforce org.

    python3 scripts/seed-data/seed_demo_data.py [--org my-org] [--dry-run]

* Source of truth: data/*.csv. All dates are RELATIVE to the day you seed, so the demo story is stable whenever you
  run it (re-seed shortly before testing):
      T-29     29 days before today            T+65    65 days after today
      B0       current invoice date = today - 12 days;  B-1 / B-2 / B-3 = 1/2/3 months earlier;  B-1+5 = 5 days after B-1
      H-122    122 hours before now (case / comment timestamps)
      2026-05-20  absolute date (used for the superseded-policy scenario)
* Idempotent: deletes previously seeded demo records (accounts NC-*, their cases, agent-created handoff cases and
  agent audit logs) before inserting.
* Case and CaseComment CreatedDate values are historical, which requires "Set Audit Fields upon Record Creation"
  (Setup > User Interface) plus the CreateAuditFields user permission (SIQ_Admin permission set).
* Demo passcodes in contacts.csv are fictional; only their SHA-256 hashes are stored in the org.
"""
import argparse
import calendar
import csv
import datetime as dt
import hashlib
import json
import os
import subprocess
import sys
import tempfile

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
DATA = os.path.join(ROOT, "data")


def read(name):
    with open(os.path.join(DATA, name), newline="") as fh:
        return list(csv.DictReader(fh))


def add_months(d, months):
    m = d.month - 1 + months
    y = d.year + m // 12
    m = m % 12 + 1
    return dt.date(y, m, min(d.day, calendar.monthrange(y, m)[1]))


class Dates:
    def __init__(self, today=None):
        self.today = today or dt.date.today()
        self.now = dt.datetime.now(dt.timezone.utc).replace(microsecond=0)
        self.anchor = self.today - dt.timedelta(days=12)

    def date(self, token):
        token = token.strip()
        if token.startswith("T"):
            return self.today + dt.timedelta(days=int(token[1:]))
        if token.startswith("B"):
            body, extra = (token[1:].split("+") + ["0"])[:2] if "+" in token[1:] else (token[1:], "0")
            return add_months(self.anchor, int(body)) + dt.timedelta(days=int(extra))
        return dt.date.fromisoformat(token)

    def datetime(self, token):
        if token.startswith("H"):
            return self.now + dt.timedelta(hours=int(token[1:]))
        raise ValueError(f"datetime token must be H-n: {token}")


def s(v):
    """Apex string literal (or null)."""
    if v is None or v == "":
        return "null"
    return "'" + str(v).replace("\\", "\\\\").replace("'", "\\'").replace("\n", " ") + "'"


def d(v):
    return f"Date.newInstance({v.year}, {v.month}, {v.day})"


def dtm(v):
    return f"Datetime.newInstanceGmt({v.year}, {v.month}, {v.day}, {v.hour}, {v.minute}, {v.second})"


def num(v):
    return "null" if v in (None, "") else str(v)


RESET = """
// ---- reset previously seeded ServiceIQ demo data
Set<Id> accountIds = new Map<Id, Account>([SELECT Id FROM Account WHERE AccountNumber LIKE 'NC-%']).keySet();
List<Case> oldCases = [SELECT Id FROM Case WHERE AccountId IN :accountIds OR Subject LIKE 'ServiceIQ handoff:%'];
delete [SELECT Id FROM CaseComment WHERE ParentId IN :oldCases];
delete oldCases;
delete [SELECT Id FROM Agent_Audit_Log__c];
delete [SELECT Id FROM Account WHERE Id IN :accountIds];
// ---- runtime settings: generate the token-signing secret in the org (never stored in source control)
SIQ_Settings__c st = SIQ_Settings__c.getOrgDefaults();
if (st == null || st.Id == null) { st = new SIQ_Settings__c(SetupOwnerId = UserInfo.getOrganizationId()); }
if (String.isBlank(st.Token_Secret__c)) { st.Token_Secret__c = EncodingUtil.base64Encode(Crypto.generateAesKey(256)); }
if (st.Token_TTL_Minutes__c == null) { st.Token_TTL_Minutes__c = 120; }
if (st.Max_Verification_Attempts__c == null) { st.Max_Verification_Attempts__c = 5; }
if (String.isBlank(st.Data_Provider_Class__c)) { st.Data_Provider_Class__c = 'SIQ_SalesforceDataProvider'; }
upsert st;
System.debug('SIQ_SEED_OK reset');
"""


def chunk_accounts(dates):
    lines = ["Database.DMLOptions dml = new Database.DMLOptions(); dml.DuplicateRuleHeader.allowSave = true;",
             "List<Account> accts = new List<Account>();"]
    for a in read("accounts.csv"):
        lines.append(f"accts.add(new Account(Name = {s(a['name'])}, AccountNumber = {s(a['account_number'])}, "
                     f"Customer_Segment__c = {s(a['segment'])}, Account_Status__c = {s(a['status'])}, BillingCity = {s(a['billing_city'])}, "
                     f"BillingCountry = {s(a['billing_country'])}, Description = {s(a['description'])}));")
    lines.append("Database.insert(accts, dml);  // seed data is intentional: bypass org duplicate rules")
    lines.append("Map<String, Id> acc = new Map<String, Id>(); for (Account a : accts) { acc.put(a.AccountNumber, a.Id); }")
    lines.append("List<Contact> cons = new List<Contact>();")
    for c in read("contacts.csv"):
        h = hashlib.sha256(f"{c['customer_identifier']}:{c['demo_passcode']}".encode()).hexdigest()
        lines.append(f"cons.add(new Contact(AccountId = acc.get({s(c['account_number'])}), FirstName = {s(c['first_name'])}, "
                     f"LastName = {s(c['last_name'])}, Email = {s(c['email'])}, Customer_Identifier__c = {s(c['customer_identifier'])}, "
                     f"Demo_Passcode_Hash__c = {s(h)}));")
    lines.append("Database.insert(cons, dml);")
    lines.append("List<Subscription__c> subs = new List<Subscription__c>();")
    for r in read("subscriptions.csv"):
        lines.append(f"subs.add(new Subscription__c(Name = {s(r['subscription_number'])}, Account__c = acc.get({s(r['account_number'])}), "
                     f"Product_Plan__c = {s(r['plan'])}, Number_of_Licenses__c = {num(r['licenses'])}, Monthly_Price__c = {num(r['monthly_price'])}, "
                     f"Contract_Start_Date__c = {d(dates.date(r['contract_start']))}, Contract_End_Date__c = {d(dates.date(r['contract_end']))}, "
                     f"Subscription_Status__c = {s(r['status'])}, Has_Custom_Terms__c = {r['custom_terms'].lower()}, "
                     f"Source_System__c = 'Simulated Snowflake (POC)'));")
    lines.append("insert subs;")
    lines.append("System.debug('SIQ_SEED_OK accounts ' + accts.size() + ' contacts ' + cons.size() + ' subscriptions ' + subs.size());")
    return "\n".join(lines)


MAPS = """
Map<String, Id> acc = new Map<String, Id>(); for (Account a : [SELECT Id, AccountNumber FROM Account WHERE AccountNumber LIKE 'NC-%']) { acc.put(a.AccountNumber, a.Id); }
Map<String, Id> sub = new Map<String, Id>(); for (Subscription__c x : [SELECT Id, Name FROM Subscription__c WHERE Account__c IN :acc.values()]) { sub.put(x.Name, x.Id); }
Map<String, Id> con = new Map<String, Id>(); for (Contact c : [SELECT Id, Customer_Identifier__c FROM Contact WHERE AccountId IN :acc.values()]) { con.put(c.Customer_Identifier__c, c.Id); }
"""


def chunk_billing(dates):
    lines = [MAPS, "List<Billing_Record__c> bills = new List<Billing_Record__c>();"]
    for b in read("billing_records.csv"):
        start = dates.date(b["billing_date"])
        end = add_months(start, 1) - dt.timedelta(days=1)
        lines.append(f"bills.add(new Billing_Record__c(Name = {s(b['invoice_number'])}, Account__c = acc.get({s(b['account_number'])}), "
                     f"Subscription__c = sub.get({s(b['subscription_number'])}), Billing_Date__c = {d(start)}, Billing_Period_Start__c = {d(start)}, "
                     f"Billing_Period_End__c = {d(end)}, Licenses_Billed__c = {num(b['licenses_billed'])}, Base_Subscription_Amount__c = {num(b['base'])}, "
                     f"Additional_License_Charges__c = {num(b['additional_licenses'])}, Discounts__c = {num(b['discounts'])}, Taxes__c = {num(b['taxes'])}, "
                     f"Payment_Status__c = {s(b['payment_status'])}, Source_System__c = 'Simulated Snowflake (POC)'));")
    lines.append("insert bills;")
    lines.append("List<Account_Activity__c> acts = new List<Account_Activity__c>();")
    for a in read("account_activities.csv"):
        subref = f"sub.get({s(a['subscription_number'])})" if a["subscription_number"] else "null"
        lines.append(f"acts.add(new Account_Activity__c(Account__c = acc.get({s(a['account_number'])}), Subscription__c = {subref}, "
                     f"Activity_Type__c = {s(a['activity_type'])}, Activity_Date__c = {d(dates.date(a['activity_date']))}, "
                     f"Description__c = {s(a['description'])}, Previous_Value__c = {s(a['previous_value'])}, New_Value__c = {s(a['new_value'])}, "
                     f"Source_System__c = 'Simulated Snowflake (POC)'));")
    lines.append("insert acts;")
    lines.append("System.debug('SIQ_SEED_OK billing ' + bills.size() + ' activities ' + acts.size());")
    return "\n".join(lines)


def chunk_cases(dates):
    lines = [MAPS, "Id tier2 = [SELECT Id FROM Group WHERE Type = 'Queue' AND DeveloperName = 'SIQ_Tier2_Escalations' LIMIT 1].Id;",
             "Map<String, Case> cs = new Map<String, Case>();"]
    for c in read("cases.csv"):
        created = dates.datetime(c["created"])
        esc = c["escalated"].lower() == "true"
        extra = (f", IsEscalated = true, OwnerId = tier2, Escalated_On__c = {dtm(created + dt.timedelta(hours=20))}, "
                 f"Escalation_Reason__c = 'High-priority payment issue escalated by support'") if esc else ""
        lines.append(f"cs.put({s(c['case_key'])}, new Case(AccountId = acc.get({s(c['account_number'])}), ContactId = con.get({s(c['customer_identifier'])}), "
                     f"Subject = {s(c['subject'])}, Description = {s(c['description'])}, Type = {s(c['type'])}, Status = {s(c['status'])}, "
                     f"Priority = {s(c['priority'])}, Origin = {s(c['origin'])}, CreatedDate = {dtm(created)}{extra}));")
    lines.append("insert cs.values();")
    lines.append("List<CaseComment> comments = new List<CaseComment>();")
    for cc in read("case_comments.csv"):
        lines.append(f"comments.add(new CaseComment(ParentId = cs.get({s(cc['case_key'])}).Id, IsPublished = {cc['is_public'].lower()}, "
                     f"CommentBody = {s(cc['body'])}, CreatedDate = {dtm(dates.datetime(cc['created']))}));")
    lines.append("insert comments;")
    lines.append("System.debug('SIQ_SEED_OK cases ' + cs.size() + ' comments ' + comments.size());")
    return "\n".join(lines)


def run_apex(org, label, code, dry):
    if dry:
        print(f"--- {label}: {len(code)} chars (dry run)")
        return
    with tempfile.NamedTemporaryFile("w", suffix=".apex", delete=False) as fh:
        fh.write(code)
        path = fh.name
    out = subprocess.run(["sf", "apex", "run", "-o", org, "-f", path, "--json"], capture_output=True, text=True)
    os.unlink(path)
    try:
        payload = json.loads(out.stdout)
        res = payload.get("result") or payload.get("data") or {}
    except Exception:
        sys.exit(f"{label}: could not parse sf output\n{out.stdout[-2000:]}\n{out.stderr[-2000:]}")
    if not res.get("compiled") or not res.get("success"):
        sys.exit(f"{label} FAILED: {res.get('compileProblem') or res.get('exceptionMessage')}\n{res.get('exceptionStackTrace', '')}")
    ok = [l.split("|")[-1] for l in res.get("logs", "").splitlines() if "SIQ_SEED_OK" in l]
    print(f"{label}: {ok[-1] if ok else 'OK'}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--org", default=os.environ.get("SF_ORG", "my-org"))
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args()
    dates = Dates()
    print(f"Seeding relative to {dates.today} (current invoice date B0 = {dates.anchor})")
    run_apex(args.org, "reset", RESET, args.dry_run)
    run_apex(args.org, "accounts", chunk_accounts(dates), args.dry_run)
    run_apex(args.org, "billing", chunk_billing(dates), args.dry_run)
    run_apex(args.org, "cases", chunk_cases(dates), args.dry_run)
    print("Done. Demo login: alex.morgan@example.com / passcode 482019 (fictional, simulated authentication)")


if __name__ == "__main__":
    main()
