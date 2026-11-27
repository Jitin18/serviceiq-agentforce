/**
 * Source-neutral data transfer objects for customer data.
 * Business services depend only on these shapes, never on the storage objects, so the POC provider
 * (Salesforce custom objects that simulate Snowflake) can be replaced by a Data 360 / API-backed provider
 * without changing billing, policy or agent logic.
 */
public inherited sharing class SIQ_Models {
    public class CustomerContext {
        public Id contactId;
        public Id accountId;
        public String accountNumber;
        public String accountName;
        public String firstName;
        public String customerIdentifier;
    }

    public class CustomerProfile {
        public Id accountId;
        public String accountNumber;
        public String accountName;
        public String segment;
        public String status;
        public String billingCity;
        public String billingCountry;
        public String contactName;
        public String contactEmailMasked;
    }

    public class Subscription {
        public Id id;
        public String subscriptionNumber;
        public String plan;
        public String status;
        public Integer licenses;
        public Decimal monthlyPrice;
        public Date contractStart;
        public Date contractEnd;
        public Boolean customTerms;
    }

    public class Invoice {
        public Id id;
        public String invoiceNumber;
        public Id subscriptionId;
        public Date periodStart;
        public Date periodEnd;
        public Date billingDate;
        public Integer licensesBilled;
        public Decimal base;
        public Decimal additionalLicenses;
        public Decimal discounts;
        public Decimal taxes;
        public Decimal total;
        public String paymentStatus;
    }

    public class Activity {
        public Id subscriptionId;
        public Date activityDate;
        public String activityType;
        public String description;
        public String previousValue;
        public String newValue;
    }
}
