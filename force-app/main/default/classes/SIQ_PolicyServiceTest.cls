@IsTest
private class SIQ_PolicyServiceTest {
    @TestSetup
    static void setup() {
        SIQ_TestFactory.settings();
        SIQ_TestFactory.demoCustomer(SIQ_TestFactory.EMAIL, 'T-1', 'NC-T1');
        SIQ_TestFactory.runtimeUser();
    }

    static SIQ_Models.CustomerContext ctx() {
        return SIQ_IdentityService.resolve(SIQ_TestFactory.token([SELECT Id FROM Contact WHERE Customer_Identifier__c = 'T-1']), null);
    }

    static User runtime() {
        return [SELECT Id FROM User WHERE Alias = 'siqrt' ORDER BY CreatedDate DESC LIMIT 1];
    }

    static void moveActivation(Date d) {
        Account_Activity__c a = [SELECT Id FROM Account_Activity__c WHERE Activity_Type__c = 'License Added' LIMIT 1];
        a.Activity_Date__c = d;
        update a;
    }

    @IsTest
    static void withinWindowIsPenaltyFree() {
        String t = SIQ_TestFactory.token([SELECT Id FROM Contact WHERE Customer_Identifier__c = 'T-1']);
        System.runAs(runtime()) {
            SIQ_CheckPolicyEligibilityAction.Request req = new SIQ_CheckPolicyEligibilityAction.Request();
            req.verificationToken = t;
            SIQ_CheckPolicyEligibilityAction.Response res = SIQ_CheckPolicyEligibilityAction.run(new List<SIQ_CheckPolicyEligibilityAction.Request>{ req })[0];
            Assert.areEqual('ELIGIBLE_NO_PENALTY', res.statusCode, res.message);
            Assert.isTrue(res.penaltyFree);
            Assert.areEqual('$0.00', res.fee);
            Assert.areEqual('$150.00', res.monthlySavings);
            Assert.areEqual(29, res.daysSinceActivation);
            Assert.isTrue(res.policyReference.contains('v2.0'), res.policyReference);
        }
    }

    @IsTest
    static void afterWindowChargesTheCalculatedFee() {
        moveActivation(Date.today().addDays(-45));
        SIQ_PolicyService.EligibilityResult r = new SIQ_PolicyService().checkLicenseReduction(ctx(), 2);
        Assert.areEqual('PENALTY_APPLIES', r.statusCode, r.message);
        Integer months = Date.today().monthsBetween(Date.today().addMonths(14));
        Assert.areEqual((150 * months * 0.25).setScale(2), r.fee);
    }

    @IsTest
    static void licensesActivatedUnderTheOldPolicyUseTheOldVersion() {
        moveActivation(Date.newInstance(2026, 5, 1));
        SIQ_PolicyService.EligibilityResult r = new SIQ_PolicyService().checkLicenseReduction(ctx(), 1);
        Assert.isTrue(r.policyReference.contains('v1.0'), r.policyReference);
        Assert.isTrue(r.policyNote.contains('differs from the current version'), r.policyNote);
        Assert.areEqual(14, Integer.valueOf(SIQ_Config.policyInEffect(SIQ_PolicyService.LICENSE_REDUCTION, r.activationDate).Penalty_Free_Window_Days__c));
    }

    @IsTest
    static void customTermsAndBadInputNeedReview() {
        Subscription__c s = [SELECT Id FROM Subscription__c LIMIT 1];
        SIQ_PolicyService svc = new SIQ_PolicyService();
        Assert.areEqual('INVALID_INPUT', svc.checkLicenseReduction(ctx(), 5).statusCode);
        s.Has_Custom_Terms__c = true;
        update s;
        Assert.areEqual('NEEDS_REVIEW', svc.checkLicenseReduction(ctx(), null).statusCode);
        s.Has_Custom_Terms__c = false;
        s.Number_of_Licenses__c = 5;
        update s;
        Assert.areEqual('NO_ADDITIONAL_LICENSES', svc.checkLicenseReduction(ctx(), null).statusCode);
    }

    @IsTest
    static void policyVersionsAndPlanComparison() {
        SIQ_GetApplicablePolicyAction.Response p = SIQ_GetApplicablePolicyAction.run(new List<SIQ_GetApplicablePolicyAction.Request>{ new SIQ_GetApplicablePolicyAction.Request() })[0];
        Assert.isTrue(p.policyVersions.contains('[SUPERSEDED]') && p.policyVersions.contains('[CURRENT]'), p.policyVersions);

        SIQ_PolicyService.ComparisonResult c = SIQ_PolicyService.comparePlans('Enterprise', 'enterprise plus', 7, 'Enterprise Plus');
        Assert.areEqual('OK', c.statusCode);
        Assert.isTrue(c.comparison.contains('for 7 licenses: $400.00/month'), c.comparison); // 280 + 2 x 60
        Assert.isTrue(c.comparison.contains('for 7 licenses: $500.00/month'), c.comparison); // 350 + 2 x 75
        Assert.areEqual('NOT_FOUND', SIQ_PolicyService.comparePlans('Platinum', 'Starter', null, null).statusCode);

        String t = SIQ_TestFactory.token([SELECT Id FROM Contact WHERE Customer_Identifier__c = 'T-1']);
        System.runAs(runtime()) {
            SIQ_ComparePlansAction.Request req = new SIQ_ComparePlansAction.Request();
            req.verificationToken = t;
            SIQ_ComparePlansAction.Response res = SIQ_ComparePlansAction.run(new List<SIQ_ComparePlansAction.Request>{ req })[0];
            Assert.areEqual('Enterprise Plus', res.currentPlan);
            Assert.isTrue(res.comparison.contains('Starter'));
        }
    }
}
