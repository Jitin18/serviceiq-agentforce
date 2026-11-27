@IsTest
private class SIQ_CaseServiceTest {
    @TestSetup
    static void setup() {
        SIQ_TestFactory.settings();
        SIQ_TestFactory.Customer demo = SIQ_TestFactory.demoCustomer(SIQ_TestFactory.EMAIL, 'T-1', 'NC-T1');
        SIQ_TestFactory.demoCustomer(SIQ_TestFactory.OTHER_EMAIL, 'T-2', 'NC-T2');
        // A fresh low-priority case for the demo customer: not yet eligible for escalation.
        Case fresh = new Case(Subject = 'Question about SSO setup', Type = 'Product', Status = 'New', Priority = 'Low',
            AccountId = demo.account.Id, ContactId = demo.contact.Id, Origin = 'Web');
        insert fresh;
        Test.setCreatedDate(fresh.Id, System.now().addDays(-1));
        SIQ_TestFactory.runtimeUser();
    }

    static User runtime() {
        return [SELECT Id FROM User WHERE Alias = 'siqrt' ORDER BY CreatedDate DESC LIMIT 1];
    }

    static String token(String identifier) {
        return SIQ_TestFactory.token([SELECT Id FROM Contact WHERE Customer_Identifier__c = :identifier]);
    }

    static String caseNumber(String identifier, String type) {
        return [SELECT CaseNumber FROM Case WHERE Account.AccountNumber = :('NC-' + identifier.remove('-')) AND Type = :type LIMIT 1].CaseNumber;
    }

    @IsTest
    static void matchesCustomerDescriptionToCase() {
        Case c = new Case(Subject = 'Billing dispute: additional license charges on latest invoice',
            Description = 'Customer disputes the $150 increase on the latest invoice.');
        Assert.isTrue(SIQ_CaseService.matchesDescription(c, 'my billing complaint'), 'generic description fits');
        Assert.isTrue(SIQ_CaseService.matchesDescription(c, 'the complaint about the $150 increase'));
        Assert.isTrue(SIQ_CaseService.matchesDescription(c, 'extra licenses I was charged for'));
        Assert.isTrue(SIQ_CaseService.matchesDescription(c, null));
        Assert.isFalse(SIQ_CaseService.matchesDescription(c, 'my case about the tax on my invoice'), 'tax is a different issue');
        Assert.isFalse(SIQ_CaseService.matchesDescription(c, 'the SSO configuration question'));
    }

    @IsTest
    static void detectsExplicitEscalationRequests() {
        Assert.isTrue(SIQ_CaseService.isEscalationRequest('Please escalate it.'));
        Assert.isTrue(SIQ_CaseService.isEscalationRequest('Can I speak to a supervisor about this case?'));
        Assert.isTrue(SIQ_CaseService.isEscalationRequest('Yes, please do'), 'short acceptance of an offer');
        Assert.isTrue(SIQ_CaseService.isEscalationRequest('¿Puedes escalar mi caso?'));
        Assert.isFalse(SIQ_CaseService.isEscalationRequest('This has been going on for days, it\'s unacceptable.'), 'frustration is not a request');
        Assert.isFalse(SIQ_CaseService.isEscalationRequest('What is the status of my case?'));
        Assert.isFalse(SIQ_CaseService.isEscalationRequest('Okay but why is this still broken after so many days of waiting for you?'), 'long message starting with okay');
        Assert.isFalse(SIQ_CaseService.isEscalationRequest(null));
    }

    @IsTest
    static void detectsRequestsForAPerson() {
        Assert.isTrue(SIQ_CaseService.isHumanRequest('Can I talk to a person?'));
        Assert.isTrue(SIQ_CaseService.isHumanRequest('Yes please'), 'accepting an offer');
        Assert.isTrue(SIQ_CaseService.isHumanRequest('Yes, please connect me with a specialist.'));
        Assert.isTrue(SIQ_CaseService.isHumanRequest('Quiero hablar con una persona'));
        Assert.isFalse(SIQ_CaseService.isHumanRequest('This has been going on for days, it\'s unacceptable.'));
        Assert.isFalse(SIQ_CaseService.isHumanRequest('I want a refund and the overdue status removed right now!'));
        Assert.isFalse(SIQ_CaseService.isHumanRequest(null));
    }

    @IsTest
    static void ownerLabelNeverExposesEmployeeNames() {
        Case userOwned = [SELECT Id, OwnerId, Owner.Name FROM Case WHERE Account.AccountNumber = 'NC-T1' AND Type = 'Billing' LIMIT 1];
        Assert.isTrue(String.valueOf(userOwned.OwnerId).startsWith('005'));
        Assert.areEqual('the support team', SIQ_CaseService.ownerLabel(userOwned));
        Group tier2 = [SELECT Id, Name FROM Group WHERE Type = 'Queue' AND DeveloperName = 'SIQ_Tier2_Escalations'];
        Case queueOwned = new Case(OwnerId = tier2.Id);
        queueOwned.putSObject('Owner', new Group(Id = tier2.Id, Name = tier2.Name));
        Assert.areEqual('the Tier 2 escalation team', SIQ_CaseService.ownerLabel(queueOwned));
    }

    @IsTest
    static void findsCaseByTopicAndReturnsOnlyPublicHistory() {
        String t = token('T-1');
        System.runAs(runtime()) {
            SIQ_GetCaseHistoryAction.Request req = new SIQ_GetCaseHistoryAction.Request();
            req.verificationToken = t;
            req.topic = 'billing';
            SIQ_GetCaseHistoryAction.Response res = SIQ_GetCaseHistoryAction.run(new List<SIQ_GetCaseHistoryAction.Request>{ req })[0];
            Assert.areEqual('FOUND', res.statusCode, res.message);
            Assert.areEqual(1, res.updateCount);
            Assert.areEqual(1, res.internalNotesWithheld);
            Assert.isFalse(res.history.contains('INTERNAL'), 'internal notes must never be returned');
        }
    }

    @IsTest
    static void asksWhichCaseWhenSeveralAreOpen() {
        String t = token('T-1');
        System.runAs(runtime()) {
            SIQ_GetCaseStatusAction.Request req = new SIQ_GetCaseStatusAction.Request();
            req.verificationToken = t;
            SIQ_GetCaseStatusAction.Response res = SIQ_GetCaseStatusAction.run(new List<SIQ_GetCaseStatusAction.Request>{ req })[0];
            Assert.areEqual('AMBIGUOUS', res.statusCode);
            Assert.isTrue(res.message.contains('Billing dispute'));
        }
    }

    @IsTest
    static void otherCustomersCaseIsNotFoundAndAuditedAsDenied() {
        String t = token('T-1');
        String otherCase = caseNumber('T-2', 'Billing');
        System.runAs(runtime()) {
            SIQ_GetCaseStatusAction.Request req = new SIQ_GetCaseStatusAction.Request();
            req.verificationToken = t;
            req.caseNumber = otherCase;
            SIQ_GetCaseStatusAction.Response res = SIQ_GetCaseStatusAction.run(new List<SIQ_GetCaseStatusAction.Request>{ req })[0];
            Assert.areEqual('NOT_FOUND', res.statusCode);
            Assert.isNull(res.subject, 'no data from another customer may leak');
        }
        Assert.areEqual(1, [SELECT COUNT() FROM Agent_Audit_Log__c WHERE Status_Code__c = 'CROSS_ACCOUNT' AND Execution_Status__c = 'Denied']);
    }

    @IsTest
    static void slaAndEscalationRules() {
        SIQ_Models.CustomerContext ctx = SIQ_IdentityService.resolve(token('T-1'), null);
        SIQ_CaseService.EscalationDecision billing = SIQ_CaseService.evaluateEscalation(ctx, null, 'Billing', false);
        Assert.areEqual('ELIGIBLE', billing.statusCode, billing.message); // Medium, open 5 days >= 3
        Assert.isTrue(billing.sla.breached);                             // 72h target missed
        Assert.areEqual(5, billing.sla.ageDays);
        SIQ_CaseService.EscalationDecision fresh = SIQ_CaseService.evaluateEscalation(ctx, null, 'SSO', false);
        Assert.areEqual('NOT_YET_ELIGIBLE', fresh.statusCode, fresh.message); // Low, open 1 day < 5, within 120h
        Assert.isFalse(fresh.sla.breached);
    }

    @IsTest
    static void closedAndAlreadyEscalatedCasesAreNotEscalated() {
        Case c = [SELECT Id FROM Case WHERE Account.AccountNumber = 'NC-T1' AND Type = 'Billing' LIMIT 1];
        c.IsEscalated = true;
        c.Status = 'Escalated';
        c.Escalated_On__c = System.now().addHours(-2);
        update c;
        SIQ_Models.CustomerContext ctx = SIQ_IdentityService.resolve(token('T-1'), null);
        Assert.areEqual('ALREADY_ESCALATED', SIQ_CaseService.evaluateEscalation(ctx, null, 'Billing', false).statusCode);
        c.Status = 'Closed';
        update c;
        String num = [SELECT CaseNumber FROM Case WHERE Id = :c.Id].CaseNumber;
        Assert.areEqual('CASE_CLOSED', SIQ_CaseService.evaluateEscalation(ctx, num, null, false).statusCode);
    }

    @IsTest
    static void rejectsInvalidCaseNumbers() {
        try {
            SIQ_CaseService.normalizeCaseNumber('ABC');
            Assert.fail('expected INVALID_INPUT');
        } catch (SIQ_ServiceException e) {
            Assert.areEqual('INVALID_INPUT', e.code);
        }
        Assert.areEqual('00001234', SIQ_CaseService.normalizeCaseNumber('#1234'));
    }

    @IsTest
    static void summaryAndSlaActions() {
        String t = token('T-1');
        System.runAs(runtime()) {
            SIQ_SummarizeCaseAction.Request s = new SIQ_SummarizeCaseAction.Request();
            s.verificationToken = t;
            s.topic = 'Billing';
            SIQ_SummarizeCaseAction.Response sr = SIQ_SummarizeCaseAction.run(new List<SIQ_SummarizeCaseAction.Request>{ s })[0];
            Assert.areEqual('FOUND', sr.statusCode, sr.message);
            Assert.isTrue(sr.escalationStatus.startsWith('ELIGIBLE'));
            Assert.isFalse(sr.digest.contains('INTERNAL'));

            SIQ_CheckSLAAction.Request q = new SIQ_CheckSLAAction.Request();
            q.verificationToken = t;
            q.topic = 'Billing';
            SIQ_CheckSLAAction.Response qr = SIQ_CheckSLAAction.run(new List<SIQ_CheckSLAAction.Request>{ q })[0];
            Assert.isTrue(qr.slaBreached);
            Assert.isTrue(qr.escalationEligible);
        }
    }

    @IsTest
    static void escalationFlowEscalatesOnceAndConfirms() {
        String t = token('T-1');
        System.runAs(runtime()) {
            Map<String, Object> inputs = new Map<String, Object>{ 'topic' => 'Billing', 'reason' => 'Open five days', 'verificationToken' => t };
            Flow.Interview first = Flow.Interview.createInterview('SIQ_Escalate_Case', inputs);
            first.start();
            Assert.areEqual(true, first.getVariableValue('success'), (String) first.getVariableValue('message'));
            Assert.areEqual('ESCALATED', first.getVariableValue('outcome'));

            Flow.Interview second = Flow.Interview.createInterview('SIQ_Escalate_Case', inputs);
            second.start();
            Assert.areEqual(false, second.getVariableValue('success'));
            Assert.areEqual('ALREADY_ESCALATED', second.getVariableValue('outcome'));
        }
        Case c = [SELECT Status, IsEscalated, Priority, OwnerId, Escalation_Reason__c FROM Case WHERE Account.AccountNumber = 'NC-T1' AND Type = 'Billing'];
        Assert.areEqual('Escalated', c.Status);
        Assert.isTrue(c.IsEscalated);
        Assert.areEqual('High', c.Priority);
        Assert.areEqual([SELECT Id FROM Group WHERE Type = 'Queue' AND DeveloperName = 'SIQ_Tier2_Escalations'].Id, c.OwnerId);
        Assert.areEqual('Open five days', c.Escalation_Reason__c);
        Assert.areEqual(1, [SELECT COUNT() FROM Agent_Audit_Log__c WHERE Agent_Action__c = 'EscalateCase' AND Status_Code__c = 'ESCALATED']);
        Assert.areEqual(1, [SELECT COUNT() FROM CaseComment WHERE ParentId = :c.Id AND IsPublished = true AND CommentBody LIKE 'Escalated to the Tier 2%']);
    }

    @IsTest
    static void escalationFlowRefusesIneligibleAndCrossAccountCases() {
        String t = token('T-1');
        String otherCase = caseNumber('T-2', 'Billing');
        System.runAs(runtime()) {
            Flow.Interview notYet = Flow.Interview.createInterview('SIQ_Escalate_Case',
                new Map<String, Object>{ 'topic' => 'SSO', 'reason' => 'please', 'verificationToken' => t });
            notYet.start();
            Assert.areEqual('NOT_YET_ELIGIBLE', notYet.getVariableValue('outcome'));

            Flow.Interview cross = Flow.Interview.createInterview('SIQ_Escalate_Case',
                new Map<String, Object>{ 'caseNumber' => otherCase, 'reason' => 'please', 'verificationToken' => t });
            cross.start();
            Assert.areEqual('NOT_FOUND', cross.getVariableValue('outcome'));

            Flow.Interview anon = Flow.Interview.createInterview('SIQ_Escalate_Case', new Map<String, Object>{ 'topic' => 'Billing' });
            anon.start();
            Assert.areEqual('NOT_VERIFIED', anon.getVariableValue('outcome'));
        }
        Assert.areEqual(0, [SELECT COUNT() FROM Case WHERE IsEscalated = true]);
    }

    @IsTest
    static void humanFollowUpCreatesOneLinkedCase() {
        String t = token('T-1');
        System.runAs(runtime()) {
            SIQ_RequestHumanFollowUpAction.Request req = new SIQ_RequestHumanFollowUpAction.Request();
            req.reason = 'Negotiated contract question';
            req.conversationSummary = 'Customer asked about removing licenses; contract has custom terms.';
            req.topic = 'license policy';
            req.verificationToken = t;
            SIQ_RequestHumanFollowUpAction.Response first = SIQ_RequestHumanFollowUpAction.run(new List<SIQ_RequestHumanFollowUpAction.Request>{ req })[0];
            Assert.areEqual('CREATED', first.statusCode, first.message + ' | ' + [SELECT Error_Message__c FROM Agent_Audit_Log__c WHERE Agent_Action__c = 'RequestHumanFollowUp' ORDER BY CreatedDate DESC LIMIT 1]?.Error_Message__c);
            SIQ_RequestHumanFollowUpAction.Response again = SIQ_RequestHumanFollowUpAction.run(new List<SIQ_RequestHumanFollowUpAction.Request>{ req })[0];
            Assert.areEqual('EXISTING', again.statusCode);
            Assert.areEqual(first.caseNumber, again.caseNumber);

            req.verificationToken = null;
            Assert.areEqual('CREATED', SIQ_RequestHumanFollowUpAction.run(new List<SIQ_RequestHumanFollowUpAction.Request>{ req })[0].statusCode);
            req.customerMessage = 'This has been going on for days, it is unacceptable.';
            Assert.areEqual('NEEDS_CONSENT', SIQ_RequestHumanFollowUpAction.run(new List<SIQ_RequestHumanFollowUpAction.Request>{ req })[0].statusCode,
                'frustration alone must not create a case');
            req.customerMessage = null;
            req.reason = '';
            Assert.areEqual('INVALID_INPUT', SIQ_RequestHumanFollowUpAction.run(new List<SIQ_RequestHumanFollowUpAction.Request>{ req })[0].statusCode);
        }
        Case linked = [SELECT Type, Account.AccountNumber, Status FROM Case WHERE Subject = 'ServiceIQ handoff: Negotiated contract question' AND AccountId != null];
        Assert.areEqual('Product', linked.Type);
        Assert.areEqual('NC-T1', linked.Account.AccountNumber);
    }
}
