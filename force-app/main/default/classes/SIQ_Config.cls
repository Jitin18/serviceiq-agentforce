/**
 * Runtime configuration: protected settings, the customer data provider, and policy metadata lookups.
 */
public inherited sharing class SIQ_Config {
    @TestVisible
    private static SIQ_CustomerDataProvider providerOverride;

    public static SIQ_Settings__c settings() {
        SIQ_Settings__c s = SIQ_Settings__c.getOrgDefaults();
        return s == null ? new SIQ_Settings__c() : s;
    }

    public static Integer tokenTtlMinutes() {
        Decimal v = settings().Token_TTL_Minutes__c;
        return v == null || v <= 0 ? 120 : v.intValue();
    }

    public static Integer maxVerificationAttempts() {
        Decimal v = settings().Max_Verification_Attempts__c;
        return v == null || v <= 0 ? 5 : v.intValue();
    }

    /** Returns the configured provider (default: the POC Salesforce-objects provider). */
    public static SIQ_CustomerDataProvider dataProvider() {
        if (providerOverride != null) {
            return providerOverride;
        }
        String className = settings().Data_Provider_Class__c;
        if (String.isNotBlank(className)) {
            Type t = Type.forName(className);
            if (t != null) {
                Object instance = t.newInstance();
                if (instance instanceof SIQ_CustomerDataProvider) {
                    return (SIQ_CustomerDataProvider) instance;
                }
            }
            throw SIQ_ServiceException.of('CONFIG_ERROR', 'The customer data service is not configured correctly.');
        }
        return new SIQ_SalesforceDataProvider();
    }

    public static SIQ_Service_Policy__mdt servicePolicy(String priority) {
        for (SIQ_Service_Policy__mdt p : SIQ_Service_Policy__mdt.getAll().values()) {
            if (p.Priority__c == priority) {
                return p;
            }
        }
        // Unknown priority: fall back to the most conservative (Low) rule rather than guessing.
        return SIQ_Service_Policy__mdt.getInstance('Low');
    }

    public static SIQ_Product_Plan__mdt plan(String planName) {
        for (SIQ_Product_Plan__mdt p : SIQ_Product_Plan__mdt.getAll().values()) {
            if (p.Plan_Name__c != null && p.Plan_Name__c.equalsIgnoreCase(planName == null ? '' : planName.trim())) {
                return p;
            }
        }
        return null;
    }

    public static List<SIQ_Product_Plan__mdt> plans() {
        List<SIQ_Product_Plan__mdt> result = new List<SIQ_Product_Plan__mdt>();
        Map<Integer, SIQ_Product_Plan__mdt> bySort = new Map<Integer, SIQ_Product_Plan__mdt>();
        for (SIQ_Product_Plan__mdt p : SIQ_Product_Plan__mdt.getAll().values()) {
            bySort.put(p.Sort_Order__c == null ? 99 : p.Sort_Order__c.intValue(), p);
        }
        List<Integer> keys = new List<Integer>(bySort.keySet());
        keys.sort();
        for (Integer k : keys) {
            result.add(bySort.get(k));
        }
        return result;
    }

    /** All versions of a rule type, oldest first. */
    public static List<SIQ_Policy_Rule__mdt> policyVersions(String ruleType) {
        List<SIQ_Policy_Rule__mdt> result = new List<SIQ_Policy_Rule__mdt>();
        for (SIQ_Policy_Rule__mdt r : SIQ_Policy_Rule__mdt.getAll().values()) {
            if (r.Rule_Type__c == ruleType) {
                Integer i = 0;
                while (i < result.size() && result[i].Effective_From__c <= r.Effective_From__c) {
                    i++;
                }
                if (i == result.size()) {
                    result.add(r);
                } else {
                    result.add(i, r);
                }
            }
        }
        return result;
    }

    /** Version in effect on the given date, or null when no version applies (a policy gap). */
    public static SIQ_Policy_Rule__mdt policyInEffect(String ruleType, Date onDate) {
        for (SIQ_Policy_Rule__mdt r : policyVersions(ruleType)) {
            if (r.Effective_From__c <= onDate && (r.Effective_To__c == null || r.Effective_To__c >= onDate)) {
                return r;
            }
        }
        return null;
    }
}
