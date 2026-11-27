/**
 * Agent action: RequestHumanFollowUp — hands an unresolved or ambiguous request to a human by creating a
 * Service Cloud case in the SIQ Customer Support queue with a factual conversation summary. Linked to the
 * verified customer when known. Idempotent: a repeat request within 30 minutes returns the same case.
 * (Live chat transfer on a Messaging channel is handled natively by @utils.escalate.)
 */
public with sharing class SIQ_RequestHumanFollowUpAction {
    public static final String SUBJECT_PREFIX = 'ServiceIQ handoff: ';

    public class Request {
        @InvocableVariable(label='Reason' description='Short reason a person is needed.' required=true) public String reason;
        @InvocableVariable(label='Conversation Summary' description='Factual 2-4 sentence summary for the representative. No passcodes.' required=true) public String conversationSummary;
        @InvocableVariable(label='Topic' description='Billing, Account or Product.') public String topic;
        @InvocableVariable(label='Customer Message' description='The customer\'s latest message, verbatim. When given, a case is created only if it asks for a person or accepts an offered follow-up.') public String customerMessage;
        @InvocableVariable(label='Verification Token') public String verificationToken;
        @InvocableVariable(label='Messaging Session Id') public String messagingSessionId;
    }

    public class Response {
        @InvocableVariable public Boolean success;
        @InvocableVariable public String statusCode;
        @InvocableVariable public String message;
        @InvocableVariable public String caseNumber;
    }

    @InvocableMethod(label='SIQ Request Human Follow-Up' description='Creates a support case so a human representative follows up, with the reason and a conversation summary.' category='ServiceIQ')
    public static List<Response> run(List<Request> requests) {
        List<Response> out = new List<Response>();
        for (Request req : requests) {
            Response res = new Response();
            res.success = false;
            SIQ_Models.CustomerContext ctx = null;
            try {
                if (String.isBlank(req.reason) || String.isBlank(req.conversationSummary)) {
                    throw SIQ_ServiceException.of('INVALID_INPUT', 'A reason and a conversation summary are required.');
                }
                // Consent guard. Blank is accepted for callers that predate the field (agent versions before v5).
                if (String.isNotBlank(req.customerMessage) && !SIQ_CaseService.isHumanRequest(req.customerMessage)) {
                    throw SIQ_ServiceException.of('NEEDS_CONSENT', 'The customer has not asked for a person. Nothing was created. ' +
                        'Offer a human follow-up and create it only after the customer agrees.');
                }
                try {
                    ctx = SIQ_ActionSupport.resolve(req.verificationToken, req.messagingSessionId);
                } catch (SIQ_ServiceException e) {
                    ctx = null; // unverified customers can still reach a person; the case is simply not linked
                }
                String subject = (SUBJECT_PREFIX + req.reason.trim()).left(255);
                Case existing = recentHandoff(ctx, subject);
                if (existing != null) {
                    res.success = true;
                    res.statusCode = 'EXISTING';
                    res.caseNumber = existing.CaseNumber;
                    res.message = 'A follow-up request already exists: case ' + existing.CaseNumber + '. A representative will contact the customer.';
                } else {
                    List<Group> queue = [SELECT Id FROM Group WHERE Type = 'Queue' AND DeveloperName = 'SIQ_Customer_Support' LIMIT 1];
                    Case c = new Case(
                        Subject = subject,
                        Description = ('Created by the ServiceIQ virtual agent. ' + (ctx == null ? 'Customer NOT verified. ' : '') +
                            'Summary: ' + req.conversationSummary.trim()).left(32000),
                        Status = 'New', Priority = 'Medium', Origin = 'Web',
                        Type = normalizeTopic(req.topic),
                        AccountId = ctx == null ? null : ctx.accountId,
                        ContactId = ctx == null ? null : ctx.contactId);
                    if (!queue.isEmpty()) {
                        c.OwnerId = queue[0].Id;
                    }
                    insert as user c;
                    res.caseNumber = [SELECT CaseNumber FROM Case WHERE Id = :c.Id WITH USER_MODE].CaseNumber;
                    res.success = true;
                    res.statusCode = 'CREATED';
                    res.message = 'Case ' + res.caseNumber + ' was created for the Customer Support team. A representative will follow up; no resolution date has been committed.';
                }
                SIQ_ActionSupport.audit('RequestHumanFollowUp', res.statusCode, ctx, null, req.messagingSessionId);
            } catch (Exception e) {
                SIQ_ActionSupport.Outcome o = SIQ_ActionSupport.fail('RequestHumanFollowUp', e, ctx, req.messagingSessionId);
                res.statusCode = o.statusCode;
                res.message = o.statusCode == 'ERROR' ? 'The follow-up request could not be created. Nothing was changed.' : o.message;
            }
            out.add(res);
        }
        return out;
    }

    private static String normalizeTopic(String topic) {
        String t = topic == null ? '' : topic.trim().toLowerCase();
        if (t.contains('bill') || t.contains('invoice') || t.contains('charge')) {
            return 'Billing';
        }
        if (t.contains('product') || t.contains('plan') || t.contains('license') || t.contains('policy')) {
            return 'Product';
        }
        return 'Account';
    }

    private static Case recentHandoff(SIQ_Models.CustomerContext ctx, String subject) {
        if (ctx == null) {
            return null;
        }
        Datetime since = System.now().addMinutes(-30);
        Id contactId = ctx.contactId;
        List<Case> rows = [
            SELECT CaseNumber FROM Case
            WHERE ContactId = :contactId AND Subject = :subject AND IsClosed = false AND CreatedDate >= :since
            WITH USER_MODE ORDER BY CreatedDate DESC LIMIT 1
        ];
        return rows.isEmpty() ? null : rows[0];
    }
}