/**
 * Data-access contract for enterprise customer data (profile, subscriptions, billing, activity).
 * POC:        SIQ_SalesforceDataProvider (custom objects that SIMULATE Snowflake).
 * Production: a provider backed by Data 360 (Snowflake zero-copy data streams) or an authorized enterprise API
 *             via Named Credential. Selected by SIQ_Settings__c.Data_Provider_Class__c.
 * Implementations must only return records for the account they are asked about; callers pass an account Id
 * that was resolved server-side from the verified customer, never from model input.
 */
public interface SIQ_CustomerDataProvider {
    SIQ_Models.CustomerProfile getProfile(SIQ_Models.CustomerContext ctx);
    List<SIQ_Models.Subscription> getSubscriptions(Id accountId);
    /** Newest first. */
    List<SIQ_Models.Invoice> getInvoices(Id accountId, Integer maxRecords);
    /** Newest first, inclusive date range. */
    List<SIQ_Models.Activity> getActivities(Id accountId, Date fromDate, Date toDate);
}
