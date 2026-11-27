@IsTest
private class SIQ_IdentityServiceTest {
    @TestSetup
    static void setup() {
        SIQ_TestFactory.settings();
        SIQ_TestFactory.demoCustomer(SIQ_TestFactory.EMAIL, 'T-1', 'NC-T1');
    }

    @IsTest
    static void verifiesWithCorrectPasscodeAndResolvesToken() {
        SIQ_IdentityService.VerificationResult r = SIQ_IdentityService.verify(' Test.Customer@Example.com ', SIQ_TestFactory.PASSCODE);
        Assert.isTrue(r.verified);
        Assert.areEqual('VERIFIED', r.statusCode);
        Assert.areEqual('NC-T1', r.context.accountNumber);
        SIQ_Models.CustomerContext ctx = SIQ_IdentityService.resolve(r.token, null);
        Assert.areEqual(r.context.contactId, ctx.contactId);
    }

    @IsTest
    static void rejectsWrongPasscodeAndLocksAfterMaxAttempts() {
        for (Integer i = 0; i < 5; i++) {
            Assert.areEqual('NOT_VERIFIED', SIQ_IdentityService.verify(SIQ_TestFactory.EMAIL, '000000').statusCode);
        }
        // Even the correct passcode is refused while locked.
        Assert.areEqual('LOCKED', SIQ_IdentityService.verify(SIQ_TestFactory.EMAIL, SIQ_TestFactory.PASSCODE).statusCode);
        Assert.areEqual(5, [SELECT COUNT() FROM Agent_Audit_Log__c WHERE Status_Code__c = 'NOT_VERIFIED']);
    }

    @IsTest
    static void rejectsMalformedInputAndUnknownEmail() {
        Assert.areEqual('INVALID_INPUT', SIQ_IdentityService.verify('not-an-email', '123456').statusCode);
        Assert.areEqual('INVALID_INPUT', SIQ_IdentityService.verify(SIQ_TestFactory.EMAIL, '12ab').statusCode);
        Assert.areEqual('NOT_VERIFIED', SIQ_IdentityService.verify('nobody@example.com', '123456').statusCode);
    }

    @IsTest
    static void rejectsTamperedOrMissingToken() {
        String token = SIQ_IdentityService.verify(SIQ_TestFactory.EMAIL, SIQ_TestFactory.PASSCODE).token;
        Contact other = new Contact(LastName = 'Other');
        insert other;
        // Swap the contact Id in the payload but keep the old signature.
        String forged = EncodingUtil.base64Encode(Blob.valueOf(other.Id + '|' + (System.now().getTime() + 100000))) + '.' + token.substringAfter('.');
        Assert.isNull(SIQ_IdentityService.contactFromToken(forged));
        Assert.isNull(SIQ_IdentityService.contactFromToken('garbage'));
        try {
            SIQ_IdentityService.resolve(null, null);
            Assert.fail('Expected NOT_VERIFIED');
        } catch (SIQ_ServiceException e) {
            Assert.areEqual('NOT_VERIFIED', e.code);
        }
    }

    @IsTest
    static void verifyActionHidesFailureDetails() {
        SIQ_VerifyCustomerAction.Request req = new SIQ_VerifyCustomerAction.Request();
        req.email = SIQ_TestFactory.EMAIL;
        req.passcode = SIQ_TestFactory.PASSCODE;
        SIQ_VerifyCustomerAction.Response res = SIQ_VerifyCustomerAction.run(new List<SIQ_VerifyCustomerAction.Request>{ req })[0];
        Assert.isTrue(res.verified);
        Assert.areEqual('Test', res.firstName);
        Assert.isNotNull(res.verificationToken);
        req.passcode = '999999';
        res = SIQ_VerifyCustomerAction.run(new List<SIQ_VerifyCustomerAction.Request>{ req })[0];
        Assert.isFalse(res.verified);
        Assert.isNull(res.verificationToken);
    }
}
