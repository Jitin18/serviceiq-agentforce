/**
 * POC data provider: reads Salesforce custom objects that SIMULATE Snowflake customer records.
 * This is not a Snowflake integration. All queries run in USER_MODE so the agent user's object and
 * field permissions are enforced, and every query is filtered by the server-resolved account Id.
 */
public with sharing class SIQ_SalesforceDataProvider implements SIQ_CustomerDataProvider {

    public SIQ_Models.CustomerProfile getProfile(SIQ_Models.CustomerContext ctx) {
        List<Account> accounts = [
            SELECT Id, Name, AccountNumber, Customer_Segment__c, Account_Status__c, BillingCity, BillingCountry
            FROM Account WHERE Id = :ctx.accountId WITH USER_MODE LIMIT 1
        ];
        if (accounts.isEmpty()) {
            throw SIQ_ServiceException.of('NOT_FOUND', 'No account was found for the verified customer.');
        }
        List<Contact> contacts = [SELECT Name, Email FROM Contact WHERE Id = :ctx.contactId WITH USER_MODE LIMIT 1];
        Account a = accounts[0];
        SIQ_Models.CustomerProfile p = new SIQ_Models.CustomerProfile();
        p.accountId = a.Id;
        p.accountNumber = a.AccountNumber;
        p.accountName = a.Name;
        p.segment = a.Customer_Segment__c;
        p.status = a.Account_Status__c;
        p.billingCity = a.BillingCity;
        p.billingCountry = a.BillingCountry;
        if (!contacts.isEmpty()) {
            p.contactName = contacts[0].Name;
            p.contactEmailMasked = SIQ_Format.maskEmail(contacts[0].Email);
        }
        return p;
    }

    public List<SIQ_Models.Subscription> getSubscriptions(Id accountId) {
        List<SIQ_Models.Subscription> result = new List<SIQ_Models.Subscription>();
        for (Subscription__c s : [
            SELECT Id, Name, Product_Plan__c, Subscription_Status__c, Number_of_Licenses__c, Monthly_Price__c,
                   Contract_Start_Date__c, Contract_End_Date__c, Has_Custom_Terms__c
            FROM Subscription__c WHERE Account__c = :accountId WITH USER_MODE
            ORDER BY Contract_Start_Date__c DESC LIMIT 20
        ]) {
            SIQ_Models.Subscription m = new SIQ_Models.Subscription();
            m.id = s.Id;
            m.subscriptionNumber = s.Name;
            m.plan = s.Product_Plan__c;
            m.status = s.Subscription_Status__c;
            m.licenses = s.Number_of_Licenses__c == null ? 0 : s.Number_of_Licenses__c.intValue();
            m.monthlyPrice = s.Monthly_Price__c;
            m.contractStart = s.Contract_Start_Date__c;
            m.contractEnd = s.Contract_End_Date__c;
            m.customTerms = s.Has_Custom_Terms__c;
            result.add(m);
        }
        return result;
    }

    public List<SIQ_Models.Invoice> getInvoices(Id accountId, Integer maxRecords) {
        Integer lim = (maxRecords == null || maxRecords < 1 || maxRecords > 36) ? 12 : maxRecords;
        List<SIQ_Models.Invoice> result = new List<SIQ_Models.Invoice>();
        for (Billing_Record__c b : [
            SELECT Id, Name, Subscription__c, Billing_Period_Start__c, Billing_Period_End__c, Billing_Date__c,
                   Licenses_Billed__c, Base_Subscription_Amount__c, Additional_License_Charges__c, Discounts__c,
                   Taxes__c, Total_Amount__c, Payment_Status__c
            FROM Billing_Record__c WHERE Account__c = :accountId WITH USER_MODE
            ORDER BY Billing_Date__c DESC, Name DESC LIMIT :lim
        ]) {
            SIQ_Models.Invoice i = new SIQ_Models.Invoice();
            i.id = b.Id;
            i.invoiceNumber = b.Name;
            i.subscriptionId = b.Subscription__c;
            i.periodStart = b.Billing_Period_Start__c;
            i.periodEnd = b.Billing_Period_End__c;
            i.billingDate = b.Billing_Date__c;
            i.licensesBilled = b.Licenses_Billed__c == null ? null : b.Licenses_Billed__c.intValue();
            i.base = SIQ_Format.nz(b.Base_Subscription_Amount__c);
            i.additionalLicenses = SIQ_Format.nz(b.Additional_License_Charges__c);
            i.discounts = SIQ_Format.nz(b.Discounts__c);
            i.taxes = SIQ_Format.nz(b.Taxes__c);
            i.total = SIQ_Format.nz(b.Total_Amount__c);
            i.paymentStatus = b.Payment_Status__c;
            result.add(i);
        }
        return result;
    }

    public List<SIQ_Models.Activity> getActivities(Id accountId, Date fromDate, Date toDate) {
        List<SIQ_Models.Activity> result = new List<SIQ_Models.Activity>();
        for (Account_Activity__c a : [
            SELECT Subscription__c, Activity_Date__c, Activity_Type__c, Description__c, Previous_Value__c, New_Value__c
            FROM Account_Activity__c
            WHERE Account__c = :accountId AND Activity_Date__c >= :fromDate AND Activity_Date__c <= :toDate
            WITH USER_MODE ORDER BY Activity_Date__c DESC LIMIT 100
        ]) {
            SIQ_Models.Activity m = new SIQ_Models.Activity();
            m.subscriptionId = a.Subscription__c;
            m.activityDate = a.Activity_Date__c;
            m.activityType = a.Activity_Type__c;
            m.description = a.Description__c;
            m.previousValue = a.Previous_Value__c;
            m.newValue = a.New_Value__c;
            result.add(m);
        }
        return result;
    }
}
