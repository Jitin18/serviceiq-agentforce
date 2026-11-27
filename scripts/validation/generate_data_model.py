#!/usr/bin/env python3
"""Generates ServiceIQ object/field metadata XML from one compact spec.

Run from the project root:  python3 scripts/validation/generate_data_model.py
The generated XML under force-app/ is the source of truth that gets deployed; this script only keeps
the ~70 field definitions consistent (labels, help text, picklists) and is safe to re-run.
"""
import os
from xml.sax.saxutils import escape

ROOT = os.path.join(os.path.dirname(__file__), "..", "..", "force-app", "main", "default", "objects")
SIM = "Simulated Snowflake record (POC). In production this data is read from Snowflake via Data 360 / an authorized API."


def f(name, label, ftype, desc="", **kw):
    return dict(name=name, label=label, type=ftype, desc=desc, **kw)


def picklist_xml(values, restricted=True):
    vals = "".join(
        f"\n            <value><fullName>{escape(v)}</fullName><default>false</default><label>{escape(v)}</label></value>"
        for v in values)
    return (f"\n    <valueSet>\n        <restricted>{'true' if restricted else 'false'}</restricted>"
            f"\n        <valueSetDefinition>\n            <sorted>false</sorted>{vals}\n        </valueSetDefinition>\n    </valueSet>")


def field_xml(fd):
    t = fd["type"]
    parts = [f"<fullName>{fd['name']}</fullName>", f"<label>{escape(fd['label'])}</label>"]
    if fd.get("desc"):
        parts.append(f"<description>{escape(fd['desc'])}</description>")
        parts.append(f"<inlineHelpText>{escape(fd['desc'][:510])}</inlineHelpText>")
    body = ""
    if t == "Text":
        parts += [f"<length>{fd.get('length', 255)}</length>", "<type>Text</type>"]
        if fd.get("unique"):
            parts += ["<unique>true</unique>", "<caseSensitive>false</caseSensitive>"]
        if fd.get("external"):
            parts.append("<externalId>true</externalId>")
    elif t == "LongTextArea":
        parts += [f"<length>{fd.get('length', 32768)}</length>", "<type>LongTextArea</type>", "<visibleLines>5</visibleLines>"]
    elif t in ("Currency", "Number", "Percent"):
        parts += [f"<precision>{fd.get('precision', 18)}</precision>", f"<scale>{fd.get('scale', 2)}</scale>", f"<type>{t}</type>"]
    elif t in ("Date", "DateTime", "Email"):
        parts.append(f"<type>{t}</type>")
    elif t == "Checkbox":
        parts += [f"<defaultValue>{fd.get('default', 'false')}</defaultValue>", "<type>Checkbox</type>"]
    elif t == "Picklist":
        parts.append("<type>Picklist</type>")
        body = picklist_xml(fd["values"])
    elif t == "Lookup":
        parts += [f"<referenceTo>{fd['ref']}</referenceTo>", f"<relationshipName>{fd['rel']}</relationshipName>",
                  f"<relationshipLabel>{escape(fd['rel_label'])}</relationshipLabel>",
                  f"<deleteConstraint>{fd.get('delete', 'SetNull')}</deleteConstraint>", "<type>Lookup</type>"]
    elif t == "MasterDetail":
        parts += [f"<referenceTo>{fd['ref']}</referenceTo>", f"<relationshipName>{fd['rel']}</relationshipName>",
                  f"<relationshipLabel>{escape(fd['rel_label'])}</relationshipLabel>", "<relationshipOrder>0</relationshipOrder>",
                  "<reparentableMasterDetail>false</reparentableMasterDetail>", "<writeRequiresMasterRead>false</writeRequiresMasterRead>",
                  "<type>MasterDetail</type>"]
    elif t == "FormulaCurrency":
        parts += [f"<formula>{escape(fd['formula'])}</formula>", "<formulaTreatBlanksAs>BlankAsZero</formulaTreatBlanksAs>",
                  "<precision>18</precision>", "<scale>2</scale>", "<type>Currency</type>"]
    elif t == "FormulaText":
        parts += [f"<formula>{escape(fd['formula'])}</formula>", "<formulaTreatBlanksAs>BlankAsZero</formulaTreatBlanksAs>",
                  "<type>Text</type>"]
    else:
        raise ValueError(t)
    if fd.get("required") and t not in ("MasterDetail", "Checkbox", "FormulaCurrency"):
        parts.append("<required>true</required>")
    if fd.get("_kind") == "mdt":
        parts.append("<fieldManageability>DeveloperControlled</fieldManageability>")
    elif fd.get("_kind") != "setting" and t not in ("MasterDetail", "FormulaCurrency", "Checkbox", "FormulaText"):
        parts.append("<trackTrending>false</trackTrending>")
    inner = "\n    ".join(p for p in parts if p)
    return f'<?xml version="1.0" encoding="UTF-8"?>\n<CustomField xmlns="http://soap.sforce.com/2006/04/metadata">\n    {inner}{body}\n</CustomField>\n'


def write(obj, fields, object_xml=None):
    d = os.path.join(ROOT, obj)
    os.makedirs(os.path.join(d, "fields"), exist_ok=True)
    if object_xml:
        with open(os.path.join(d, f"{obj}.object-meta.xml"), "w") as fh:
            fh.write(object_xml)
    kind = "mdt" if obj.endswith("__mdt") else ("setting" if obj == "SIQ_Settings__c" else "")
    for fd in fields:
        fd["_kind"] = kind
        with open(os.path.join(d, "fields", f"{fd['name']}.field-meta.xml"), "w") as fh:
            fh.write(field_xml(fd))


def custom_object(label, plural, desc, name_label, name_type="Text", auto_format=None, sharing="ControlledByParent", kind="object"):
    if kind == "mdt":
        return (f'<?xml version="1.0" encoding="UTF-8"?>\n<CustomObject xmlns="http://soap.sforce.com/2006/04/metadata">\n'
                f"    <description>{escape(desc)}</description>\n    <label>{escape(label)}</label>\n"
                f"    <pluralLabel>{escape(plural)}</pluralLabel>\n    <visibility>Public</visibility>\n</CustomObject>\n")
    if kind == "setting":
        return (f'<?xml version="1.0" encoding="UTF-8"?>\n<CustomObject xmlns="http://soap.sforce.com/2006/04/metadata">\n'
                f"    <customSettingsType>Hierarchy</customSettingsType>\n    <description>{escape(desc)}</description>\n"
                f"    <enableFeeds>false</enableFeeds>\n    <label>{escape(label)}</label>\n    <visibility>Protected</visibility>\n</CustomObject>\n")
    nf = f"<label>{escape(name_label)}</label>\n        <type>{name_type}</type>"
    if auto_format:
        nf += f"\n        <displayFormat>{auto_format}</displayFormat>"
    return f'''<?xml version="1.0" encoding="UTF-8"?>
<CustomObject xmlns="http://soap.sforce.com/2006/04/metadata">
    <deploymentStatus>Deployed</deploymentStatus>
    <description>{escape(desc)}</description>
    <enableActivities>false</enableActivities>
    <enableBulkApi>true</enableBulkApi>
    <enableHistory>false</enableHistory>
    <enableReports>true</enableReports>
    <enableSearch>true</enableSearch>
    <enableSharing>true</enableSharing>
    <enableStreamingApi>true</enableStreamingApi>
    <label>{escape(label)}</label>
    <nameField>
        {nf}
    </nameField>
    <pluralLabel>{escape(plural)}</pluralLabel>
    <sharingModel>{sharing}</sharingModel>
    <externalSharingModel>{"ControlledByParent" if sharing == "ControlledByParent" else "Private"}</externalSharingModel>
</CustomObject>
'''


PLANS = ["Starter", "Business", "Enterprise", "Enterprise Plus"]

# ---------------------------------------------------------------- standard objects (only genuinely missing fields)
write("Account", [
    f("Customer_Segment__c", "Customer Segment", "Picklist", "Commercial segment used for routing and reporting.", values=["Enterprise", "Mid-Market", "SMB"]),
    f("Account_Status__c", "Account Status", "Picklist", "Lifecycle status of the customer account at Northstar Connect.", values=["Active", "Suspended", "Closed"]),
])
write("Contact", [
    f("Customer_Identifier__c", "Customer Identifier", "Text", "Stable enterprise customer identifier (would map to the Snowflake customer key).", length=40, unique=True, external=True),
    f("Demo_Passcode_Hash__c", "Demo Passcode Hash", "Text", "DEMO ONLY: SHA-256 hash of a fictional verification passcode used to simulate customer authentication in Agent Preview. Production uses the authenticated Messaging session.", length=64),
])
write("Case", [
    f("Escalated_On__c", "Escalated On", "DateTime", "When the case was escalated (set by the SIQ Escalate Case flow)."),
    f("Escalation_Reason__c", "Escalation Reason", "Text", "Short reason recorded at escalation.", length=255),
])

# ---------------------------------------------------------------- simulated Snowflake objects
write("Subscription__c", [
    f("Account__c", "Account", "MasterDetail", "Customer account that owns the subscription.", ref="Account", rel="Subscriptions", rel_label="Subscriptions"),
    f("Product_Plan__c", "Product Plan", "Picklist", "Subscribed plan.", values=PLANS),
    f("Number_of_Licenses__c", "Number of Licenses", "Number", "Licenses currently active on the subscription.", precision=6, scale=0),
    f("Monthly_Price__c", "Monthly Price", "Currency", "Current recurring monthly price for this subscription (before tax)."),
    f("Contract_Start_Date__c", "Contract Start Date", "Date"),
    f("Contract_End_Date__c", "Contract End Date", "Date"),
    f("Subscription_Status__c", "Subscription Status", "Picklist", values=["Active", "Pending Cancellation", "Cancelled", "Suspended"]),
    f("Has_Custom_Terms__c", "Has Custom Terms", "Checkbox", "True when the contract has negotiated terms that override standard policy. Policy decisions then require human review."),
    f("Source_System__c", "Source System", "Text", SIM, length=80),
], custom_object("Subscription", "Subscriptions", "Customer subscription. " + SIM, "Subscription Number"))

write("Billing_Record__c", [
    f("Account__c", "Account", "MasterDetail", "Billed customer account.", ref="Account", rel="Billing_Records", rel_label="Billing Records"),
    f("Subscription__c", "Subscription", "Lookup", "Subscription this invoice bills.", ref="Subscription__c", rel="Billing_Records", rel_label="Billing Records"),
    f("Billing_Period_Start__c", "Billing Period Start", "Date", required=True),
    f("Billing_Period_End__c", "Billing Period End", "Date", required=True),
    f("Billing_Date__c", "Billing Date", "Date", "Invoice issue date.", required=True),
    f("Licenses_Billed__c", "Licenses Billed", "Number", "Total licenses billed in this period.", precision=6, scale=0),
    f("Base_Subscription_Amount__c", "Base Subscription Amount", "Currency", "Plan base fee (includes the plan's included licenses)."),
    f("Additional_License_Charges__c", "Additional License Charges", "Currency", "Charges for licenses above the plan's included licenses."),
    f("Discounts__c", "Discounts", "Currency", "Discounts applied (positive number, subtracted from the total)."),
    f("Taxes__c", "Taxes", "Currency"),
    f("Total_Amount__c", "Total Amount", "FormulaCurrency", "Base + additional licenses - discounts + taxes. Calculated by the platform, never by the AI.",
      formula="Base_Subscription_Amount__c + Additional_License_Charges__c - Discounts__c + Taxes__c"),
    f("Payment_Status__c", "Payment Status", "Picklist", values=["Paid", "Due", "Overdue", "Disputed"]),
    f("Source_System__c", "Source System", "Text", SIM, length=80),
], custom_object("Billing Record", "Billing Records", "Invoice-level billing record. " + SIM, "Invoice Number"))

write("Account_Activity__c", [
    f("Account__c", "Account", "MasterDetail", "Customer account.", ref="Account", rel="Account_Activities", rel_label="Account Activities"),
    f("Subscription__c", "Related Subscription", "Lookup", ref="Subscription__c", rel="Account_Activities", rel_label="Account Activities"),
    f("Activity_Type__c", "Activity Type", "Picklist", values=["License Added", "License Removed", "Plan Changed", "Price Change", "Discount Applied",
                                                                 "Payment Received", "Contract Renewed", "Admin Login", "Support Contact"]),
    f("Activity_Date__c", "Activity Date", "Date", required=True),
    f("Description__c", "Description", "Text", length=255),
    f("Previous_Value__c", "Previous Value", "Text", length=100),
    f("New_Value__c", "New Value", "Text", length=100),
    f("Source_System__c", "Source System", "Text", SIM, length=80),
], custom_object("Account Activity", "Account Activities", "Customer account activity event. " + SIM, "Activity Id", "AutoNumber", "ACT-{00000}"))

write("Agent_Audit_Log__c", [
    f("Interaction_Id__c", "Interaction Id", "Text", "Agent session / messaging session identifier.", length=80),
    f("Correlation_Id__c", "Correlation Id", "Text", "Unique id per action invocation, for tracing across systems.", length=40, external=True),
    f("Agent_Action__c", "Agent Action", "Text", length=80),
    f("Related_Account__c", "Related Account", "Lookup", ref="Account", rel="Agent_Audit_Logs", rel_label="Agent Audit Logs"),
    f("Related_Case__c", "Related Case", "Lookup", ref="Case", rel="Agent_Audit_Logs", rel_label="Agent Audit Logs"),
    f("Execution_Status__c", "Execution Status", "Picklist", values=["Success", "Not Found", "Not Eligible", "Denied", "Invalid Input", "Failed"]),
    f("Status_Code__c", "Status Code", "Text", length=60),
    f("Error_Message__c", "Error Message", "Text", "Technical error (never shown to customers).", length=255),
    f("Subject_Key__c", "Subject Key", "Text", "SHA-256 of the identifier used in a verification attempt (no raw email stored). Used for lockout.", length=64),
], custom_object("Agent Audit Log", "Agent Audit Logs", "One row per ServiceIQ agent action invocation. Contains no customer PII beyond record lookups.",
                 "Log Number", "AutoNumber", "AUD-{000000}", sharing="ReadWrite"))

# ---------------------------------------------------------------- configuration (custom metadata + protected setting)
write("SIQ_Service_Policy__mdt", [
    f("Priority__c", "Case Priority", "Text", "Case priority this rule applies to (High, Medium, Low).", length=20),
    f("Resolution_Target_Hours__c", "Resolution Target Hours", "Number", "Resolution SLA in calendar hours.", precision=6, scale=0),
    f("Escalation_Min_Open_Days__c", "Escalation Min Open Days", "Number", "Customer-requested escalation is allowed once the case has been open at least this many days.", precision=4, scale=0),
    f("Escalation_Queue__c", "Escalation Queue", "Text", "DeveloperName of the queue that receives escalated cases.", length=80),
    f("Policy_Reference__c", "Policy Reference", "Text", "Clause in the escalation policy document.", length=40),
], custom_object("SIQ Service Policy", "SIQ Service Policies", "SLA targets and escalation thresholds per case priority (configurable, no code change).", "", kind="mdt"))

write("SIQ_Policy_Rule__mdt", [
    f("Rule_Type__c", "Rule Type", "Text", "e.g. LICENSE_REDUCTION.", length=40),
    f("Policy_Code__c", "Policy Code", "Text", length=20),
    f("Version__c", "Version", "Text", length=10),
    f("Effective_From__c", "Effective From", "Date"),
    f("Effective_To__c", "Effective To", "Date", "Blank = still in effect."),
    f("Penalty_Free_Window_Days__c", "Penalty Free Window Days", "Number", precision=4, scale=0),
    f("Early_Reduction_Fee_Percent__c", "Early Reduction Fee Percent", "Number", "Percent of remaining-term charges for the removed licenses.", precision=5, scale=2),
    f("Document_Title__c", "Document Title", "Text", "Title of the governing document in the knowledge library.", length=120),
], custom_object("SIQ Policy Rule", "SIQ Policy Rules", "Versioned, effective-dated policy rules evaluated deterministically by Apex.", "", kind="mdt"))

write("SIQ_Product_Plan__mdt", [
    f("Plan_Name__c", "Plan Name", "Text", length=40),
    f("Monthly_Base_Price__c", "Monthly Base Price", "Number", precision=10, scale=2),
    f("Included_Licenses__c", "Included Licenses", "Number", precision=6, scale=0),
    f("Additional_License_Price__c", "Additional License Price", "Number", "Monthly price per license above the included count.", precision=10, scale=2),
    f("Support_Tier__c", "Support Tier", "Text", length=40),
    f("Uptime_SLA__c", "Uptime SLA", "Text", length=20),
    f("Key_Features__c", "Key Features", "Text", length=255),
    f("Sort_Order__c", "Sort Order", "Number", precision=3, scale=0),
], custom_object("SIQ Product Plan", "SIQ Product Plans", "Northstar Connect plan catalog (pricing source of truth for plan comparison).", "", kind="mdt"))

write("SIQ_Settings__c", [
    f("Token_Secret__c", "Token Secret", "Text", "HMAC key for demo verification tokens. Generated by the seed script; never committed.", length=255),
    f("Token_TTL_Minutes__c", "Token TTL Minutes", "Number", precision=5, scale=0),
    f("Max_Verification_Attempts__c", "Max Verification Attempts", "Number", "Failed attempts per identifier within 15 minutes before lockout.", precision=3, scale=0),
    f("Data_Provider_Class__c", "Data Provider Class", "Text", "Apex class implementing SIQ_CustomerDataProvider. Swap to a Data 360 / API-backed provider in production.", length=80),
], custom_object("SIQ Settings", "SIQ Settings", "ServiceIQ runtime settings (protected).", "", kind="setting"))
print("data model generated")
