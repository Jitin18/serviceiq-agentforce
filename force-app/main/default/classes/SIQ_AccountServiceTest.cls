@IsTest
private class SIQ_AccountServiceTest {
    @TestSetup
    static void setup() {
        SIQ_TestFactory.settings();
        SIQ_TestFactory.demoCustomer(SIQ_TestFactory.EMAIL, 'T-1', 'NC-T1');
        SIQ_TestFactory.runtimeUser();
    }

    static User runtime() {
        return [SELECT Id FROM User WHERE Alias = 'siqrt' ORDER BY CreatedDate DESC LIMIT 1];
    }

    static String token() {
        return SIQ_TestFactory.token([SELECT Id FROM Contact WHERE Customer_Identifier__c = 'T-1']);
    }

    @IsTest
    static void explainsVarianceDeterministically() {
        String t = token();
        System.runAs(runtime()) {
            SIQ_ExplainBillingVarianceAction.Request req = new SIQ_ExplainBillingVarianceAction.Request();
            req.verificationToken = t;
            SIQ_ExplainBillingVarianceAction.Response res = SIQ_ExplainBillingVarianceAction.run(new List<SIQ_ExplainBillingVarianceAction.Request>{ req })[0];
            Assert.areEqual('EXPLAINED', res.statusCode, res.message);
            Assert.areEqual(150, res.totalChangeAmount);
            Assert.areEqual('+$150.00', res.totalChange);
            Assert.areEqual('$500.00', res.currentTotal);
            Assert.areEqual('$350.00', res.previousTotal);
            Assert.isTrue(res.reconciled);
            Assert.isTrue(res.drivers.contains('Additional license charges $0.00 -> $150.00 (+$150.00)'), res.drivers);
            Assert.isTrue(res.supportingActivity.contains('License Added'), res.supportingActivity);
        }
    }

    @IsTest
    static void checksLicenseChargeAgainstPlanPrice() {
        SIQ_Models.CustomerContext ctx = SIQ_IdentityService.resolve(token(), null);
        SIQ_AccountService.VarianceResult v = new SIQ_AccountService().explainVariance(ctx, null);
        Assert.isTrue(v.licenseChargeMatchesPlanPrice, '2 licenses x $75 should equal the $150 change');
        Assert.areEqual(5, v.previousLicenses);
        Assert.areEqual(7, v.currentLicenses);
    }

    @IsTest
    static void handlesMissingAndFirstInvoices() {
        SIQ_Models.CustomerContext ctx = SIQ_IdentityService.resolve(token(), null);
        SIQ_AccountService svc = new SIQ_AccountService();
        Assert.areEqual('NOT_FOUND', svc.explainVariance(ctx, 'INV-DOES-NOT-EXIST').statusCode);
        Assert.areEqual('INSUFFICIENT_HISTORY', svc.explainVariance(ctx, 'INV-T-1-1').statusCode);
        Assert.areEqual('EXPLAINED', svc.explainVariance(ctx, 'inv-t-1-2').statusCode);
    }

    @IsTest
    static void readActionsReturnOnlyTheVerifiedCustomersData() {
        String t = token();
        System.runAs(runtime()) {
            SIQ_GetCustomerProfileAction.Request p = new SIQ_GetCustomerProfileAction.Request();
            p.verificationToken = t;
            SIQ_GetCustomerProfileAction.Response pr = SIQ_GetCustomerProfileAction.run(new List<SIQ_GetCustomerProfileAction.Request>{ p })[0];
            Assert.areEqual('NC-T1', pr.accountNumber);
            Assert.areEqual('t***@example.com', pr.contactEmailMasked);

            SIQ_GetSubscriptionDetailsAction.Request s = new SIQ_GetSubscriptionDetailsAction.Request();
            s.verificationToken = t;
            SIQ_GetSubscriptionDetailsAction.Response sr = SIQ_GetSubscriptionDetailsAction.run(new List<SIQ_GetSubscriptionDetailsAction.Request>{ s })[0];
            Assert.areEqual('Enterprise Plus', sr.currentPlan);
            Assert.areEqual(7, sr.licenses);

            SIQ_GetBillingHistoryAction.Request b = new SIQ_GetBillingHistoryAction.Request();
            b.verificationToken = t;
            SIQ_GetBillingHistoryAction.Response br = SIQ_GetBillingHistoryAction.run(new List<SIQ_GetBillingHistoryAction.Request>{ b })[0];
            Assert.areEqual('INV-T-1-3', br.latestInvoiceNumber);
            Assert.areEqual(500, br.latestTotal);

            SIQ_GetAccountActivityAction.Request a = new SIQ_GetAccountActivityAction.Request();
            a.verificationToken = t;
            a.days = 60;
            Assert.areEqual(2, SIQ_GetAccountActivityAction.run(new List<SIQ_GetAccountActivityAction.Request>{ a })[0].activityCount);
        }
    }

    @IsTest
    static void unverifiedCallsAreRefusedAndAudited() {
        System.runAs(runtime()) {
            SIQ_GetBillingHistoryAction.Response r = SIQ_GetBillingHistoryAction.run(new List<SIQ_GetBillingHistoryAction.Request>{ new SIQ_GetBillingHistoryAction.Request() })[0];
            Assert.areEqual('NOT_VERIFIED', r.statusCode);
            Assert.isFalse(r.success);
        }
        Assert.areEqual(1, [SELECT COUNT() FROM Agent_Audit_Log__c WHERE Agent_Action__c = 'GetBillingHistory' AND Execution_Status__c = 'Denied']);
    }

    @IsTest
    static void formatsMoney() {
        Assert.areEqual('$1,234,567.50', SIQ_Format.money(1234567.5));
        Assert.areEqual('-$12.00', SIQ_Format.money(-12));
        Assert.areEqual('+$150.00', SIQ_Format.signedMoney(150));
        Assert.areEqual('$0.00', SIQ_Format.money(null));
    }
}
