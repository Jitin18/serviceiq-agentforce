/**
 * Test data for ServiceIQ unit tests. Builds two customers (the demo customer and an "other" customer)
 * and a runtime user that holds only the SIQ_Agent_Runtime permission set, mirroring the agent user.
 */
@IsTest
public class SIQ_TestFactory {
    public static final String EMAIL = 'test.customer@example.com';
    public static final String OTHER_EMAIL = 'other.customer@example.com';
    public static final String PASSCODE = '123456';

    public class Customer {
        public Account account;
        public Contact contact;
        public Subscription__c subscription;
        public Case openBillingCase;
    }

    public static void settings() {
        insert new SIQ_Settings__c(SetupOwnerId = UserInfo.getOrganizationId(), Token_Secret__c = 'unit-test-secret-not-for-production',
            Token_TTL_Minutes__c = 60, Max_Verification_Attempts__c = 5);
    }

    public static User runtimeUser() {
        Profile p = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
        User u = new User(Username = 'siq.runtime.' + System.currentTimeMillis() + '@example.com', LastName = 'Runtime', Alias = 'siqrt',
            Email = 'siq.runtime@example.com', ProfileId = p.Id, TimeZoneSidKey = 'America/Los_Angeles', LocaleSidKey = 'en_US',
            LanguageLocaleKey = 'en_US', EmailEncodingKey = 'UTF-8');
        // Setup-object DML runs in its own runAs context to avoid MIXED_DML_OPERATION with test data.
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert u;
            insert new PermissionSetAssignment(AssigneeId = u.Id,
                PermissionSetId = [SELECT Id FROM PermissionSet WHERE Name = 'SIQ_Agent_Runtime' LIMIT 1].Id);
        }
        return u;
    }

    /** Enterprise Plus customer whose bill rose from 350 to 500 after 2 licenses were added 29 days ago. */
    public static Customer demoCustomer(String email, String identifier, String accountNumber) {
        Customer c = new Customer();
        c.account = new Account(Name = 'Test Co ' + identifier, AccountNumber = accountNumber, Customer_Segment__c = 'Enterprise', Account_Status__c = 'Active');
        insert c.account;
        c.contact = new Contact(FirstName = 'Test', LastName = identifier, Email = email, AccountId = c.account.Id,
            Customer_Identifier__c = identifier, Demo_Passcode_Hash__c = SIQ_IdentityService.hashPasscode(identifier, PASSCODE));
        insert c.contact;
        Date today = Date.today();
        c.subscription = new Subscription__c(Name = 'SUB-' + identifier, Account__c = c.account.Id, Product_Plan__c = 'Enterprise Plus',
            Number_of_Licenses__c = 7, Monthly_Price__c = 500, Contract_Start_Date__c = today.addMonths(-10),
            Contract_End_Date__c = today.addMonths(14), Subscription_Status__c = 'Active');
        insert c.subscription;
        Date currentBill = today.addDays(-12);
        Date previousBill = currentBill.addMonths(-1);
        insert new List<Billing_Record__c>{
            invoice(c, 'INV-' + identifier + '-1', previousBill.addMonths(-1), 5, 0),
            invoice(c, 'INV-' + identifier + '-2', previousBill, 5, 0),
            invoice(c, 'INV-' + identifier + '-3', currentBill, 7, 150)
        };
        insert new List<Account_Activity__c>{
            new Account_Activity__c(Account__c = c.account.Id, Subscription__c = c.subscription.Id, Activity_Type__c = 'License Added',
                Activity_Date__c = today.addDays(-29), Description__c = 'Two additional licenses activated', Previous_Value__c = '5', New_Value__c = '7'),
            new Account_Activity__c(Account__c = c.account.Id, Activity_Type__c = 'Payment Received',
                Activity_Date__c = previousBill.addDays(3), Description__c = 'Payment received')
        };
        c.openBillingCase = new Case(Subject = 'Billing dispute: additional license charges', Type = 'Billing', Status = 'Working',
            Priority = 'Medium', AccountId = c.account.Id, ContactId = c.contact.Id, Origin = 'Web');
        insert c.openBillingCase;
        Test.setCreatedDate(c.openBillingCase.Id, System.now().addDays(-5));
        CaseComment visible = new CaseComment(ParentId = c.openBillingCase.Id, IsPublished = true, CommentBody = 'We are reviewing the license charges.');
        CaseComment internal = new CaseComment(ParentId = c.openBillingCase.Id, IsPublished = false, CommentBody = 'INTERNAL: check discount authority.');
        insert new List<CaseComment>{ visible, internal };
        return c;
    }

    public static Billing_Record__c invoice(Customer c, String name, Date billDate, Integer licenses, Decimal additional) {
        return new Billing_Record__c(Name = name, Account__c = c.account.Id, Subscription__c = c.subscription.Id,
            Billing_Period_Start__c = billDate, Billing_Period_End__c = billDate.addMonths(1).addDays(-1), Billing_Date__c = billDate,
            Licenses_Billed__c = licenses, Base_Subscription_Amount__c = 350, Additional_License_Charges__c = additional,
            Discounts__c = 0, Taxes__c = 0, Payment_Status__c = 'Paid');
    }

    public static String token(Contact c) {
        return SIQ_IdentityService.issueToken(c.Id);
    }
}
