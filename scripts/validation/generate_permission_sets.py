#!/usr/bin/env python3
"""Generates the ServiceIQ permission sets from the deployed field metadata (least privilege, complete FLS).

SIQ_Agent_Runtime  - the Einstein Agent User: read customer data, read/edit Case, create audit rows,
                     run the agent Apex actions and the escalation flow. Cannot read passcode hashes.
SIQ_Admin          - human administrators / seed script: full access to ServiceIQ objects and fields.
Run from the project root: python3 scripts/validation/generate_permission_sets.py
"""
import glob
import os
import re

BASE = os.path.join(os.path.dirname(__file__), "..", "..", "force-app", "main", "default")
OBJ = os.path.join(BASE, "objects")
OUT = os.path.join(BASE, "permissionsets")

AGENT_CLASSES = sorted(os.path.basename(p)[:-4] for p in glob.glob(os.path.join(BASE, "classes", "SIQ_*Action.cls")))
AGENT_FLOWS = ["SIQ_Escalate_Case"]
# object -> (read, create, edit, delete, viewAll, modifyAll) for the agent
AGENT_OBJECTS = {
    "Account": (True, False, False, False), "Contact": (True, False, False, False), "Case": (True, True, True, False),
    "Subscription__c": (True, False, False, False), "Billing_Record__c": (True, False, False, False),
    "Account_Activity__c": (True, False, False, False), "Agent_Audit_Log__c": (True, True, False, False),
}
AGENT_EDITABLE = {"Case.Escalated_On__c", "Case.Escalation_Reason__c"} | {
    f"Agent_Audit_Log__c.{n}" for n in ["Interaction_Id__c", "Correlation_Id__c", "Agent_Action__c", "Related_Account__c",
                                        "Related_Case__c", "Execution_Status__c", "Status_Code__c", "Error_Message__c", "Subject_Key__c"]}
AGENT_HIDDEN = {"Contact.Demo_Passcode_Hash__c"}
# Standard fields the agent reads (R) or writes (E). Einstein Agent User / Standard User profiles do not grant all of them.
AGENT_STANDARD_FIELDS = {"Case.Type": "E", "Case.Description": "E", "Case.Origin": "E", "Case.Reason": "R",
                         "Case.ContactId": "E", "Case.AccountId": "E", "Case.IsEscalated": "E", "Case.ClosedDate": "R",
                         "Account.AccountNumber": "R", "Account.BillingAddress": "R", "Contact.Email": "R"}
ADMIN_OBJECTS = ["Subscription__c", "Billing_Record__c", "Account_Activity__c", "Agent_Audit_Log__c"]


def fields():
    """Yields (object, field, editable_allowed) for every FLS-eligible field."""
    for path in sorted(glob.glob(os.path.join(OBJ, "*", "fields", "*.field-meta.xml"))):
        obj = path.split(os.sep)[-3]
        if obj.endswith("__mdt") or obj == "SIQ_Settings__c":
            continue
        xml = open(path).read()
        name = os.path.basename(path).replace(".field-meta.xml", "")
        if "<type>MasterDetail</type>" in xml or "<required>true</required>" in xml:
            continue  # FLS cannot be set on required / master-detail fields
        formula = "<formula>" in xml
        yield obj, name, not formula


def fls(obj, name, readable, editable):
    return (f"    <fieldPermissions>\n        <editable>{str(editable).lower()}</editable>\n        <field>{obj}.{name}</field>\n"
            f"        <readable>{str(readable).lower()}</readable>\n    </fieldPermissions>\n")


def objperm(obj, r, c, e, d, va=False, ma=False):
    return (f"    <objectPermissions>\n        <allowCreate>{str(c).lower()}</allowCreate>\n        <allowDelete>{str(d).lower()}</allowDelete>\n"
            f"        <allowEdit>{str(e).lower()}</allowEdit>\n        <allowRead>{str(r).lower()}</allowRead>\n"
            f"        <modifyAllRecords>{str(ma).lower()}</modifyAllRecords>\n        <object>{obj}</object>\n"
            f"        <viewAllRecords>{str(va).lower()}</viewAllRecords>\n    </objectPermissions>\n")


def write(name, label, desc, body):
    os.makedirs(OUT, exist_ok=True)
    with open(os.path.join(OUT, f"{name}.permissionset-meta.xml"), "w") as fh:
        fh.write('<?xml version="1.0" encoding="UTF-8"?>\n<PermissionSet xmlns="http://soap.sforce.com/2006/04/metadata">\n'
                 + body + f"    <description>{desc}</description>\n    <hasActivationRequired>false</hasActivationRequired>\n"
                 f"    <label>{label}</label>\n</PermissionSet>\n")


# ---- agent runtime
body = "".join(f"    <classAccesses>\n        <apexClass>{c}</apexClass>\n        <enabled>true</enabled>\n    </classAccesses>\n" for c in AGENT_CLASSES)
for obj, name, can_edit in fields():
    key = f"{obj}.{name}"
    if key in AGENT_HIDDEN:
        body += fls(obj, name, False, False)
    else:
        body += fls(obj, name, True, can_edit and key in AGENT_EDITABLE)
for key, mode in AGENT_STANDARD_FIELDS.items():
    obj, name = key.split(".")
    body += fls(obj, name, True, mode == "E")
body += "".join(f"    <flowAccesses>\n        <enabled>true</enabled>\n        <flow>{f}</flow>\n    </flowAccesses>\n" for f in AGENT_FLOWS)
body += "".join(objperm(o, *p) for o, p in AGENT_OBJECTS.items())
write("SIQ_Agent_Runtime", "SIQ Agent Runtime",
      "Least-privilege runtime access for the ServiceIQ Einstein Agent User: read simulated customer data, read/edit Case for escalation, create audit rows, run ServiceIQ actions and the escalation flow. No access to demo passcode hashes.", body)

# ---- admin
body = ""
for obj, name, can_edit in fields():
    body += fls(obj, name, True, can_edit)
body += "".join(objperm(o, True, False, True, False) for o in ["Account", "Contact"]) + objperm("Case", True, True, True, False)
# View/Modify All on master-detail children would require it on Account, so only the audit log gets it.
body += "".join(objperm(o, True, True, True, True, o == "Agent_Audit_Log__c", o == "Agent_Audit_Log__c") for o in ADMIN_OBJECTS)
if os.environ.get("SIQ_AUDIT_FIELDS") == "1":  # only once Setup > User Interface enables the permission
    body += "    <userPermissions>\n        <enabled>true</enabled>\n        <name>CreateAuditFields</name>\n    </userPermissions>\n"
write("SIQ_Admin", "SIQ Admin",
      "Full access to ServiceIQ objects and fields for administrators and the demo seed script, plus Set Audit Fields upon Record Creation so historical case dates can be loaded (as in a legacy-history migration).", body)

# ---- data 360 access for the Data Library (same pattern already proven in this org)
tmpl = open(os.path.join(os.path.dirname(__file__), "dataspace_scope.xml")).read()
write("SIQ_Agent_Data_Access", "SIQ Agent Data Access",
      "Data 360 default data space access so the ServiceIQ agent user can ground answers in the ServiceIQ Knowledge Data Library. Separate so orgs without Data 360 can deploy everything else.", tmpl)
print("agent classes:", len(AGENT_CLASSES), AGENT_CLASSES)
