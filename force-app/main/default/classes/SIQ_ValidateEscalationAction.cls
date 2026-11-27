/**
 * Flow action used by the "SIQ Escalate Case" flow (not exposed to the agent directly).
 * Re-verifies the customer, ownership and escalation policy, and LOCKS the case row (FOR UPDATE) so a
 * concurrent duplicate request in the same moment waits and then sees ALREADY_ESCALATED. The lock is held
 * until the flow's update commits in the same transaction.
 */
public with sharing class SIQ_ValidateEscalationAction {
    public class Request {
        @InvocableVariable(label='Case Number') public String caseNumber;
        @InvocableVariable(label='Topic') public String topic;
        @InvocableVariable(label='Verification Token') public String verificationToken;
        @InvocableVariable(label='Messaging Session Id') public String messagingSessionId;
    }

    public class Response {
        @InvocableVariable public Boolean eligible;
        @InvocableVariable public String statusCode;
        @InvocableVariable public String message;
        @InvocableVariable public String caseId;
        @InvocableVariable public String caseNumber;
        @InvocableVariable public String accountId;
        @InvocableVariable public String queueId;
    }

    @InvocableMethod(label='SIQ Validate Escalation' description='Validates customer authorization and escalation policy for a case and locks it for update.' category='ServiceIQ')
    public static List<Response> run(List<Request> requests) {
        List<Response> out = new List<Response>();
        for (Request req : requests) {
            Response res = new Response();
            res.eligible = false;
            SIQ_Models.CustomerContext ctx;
            try {
                ctx = SIQ_ActionSupport.resolve(req.verificationToken, req.messagingSessionId);
                res.accountId = ctx.accountId;
                SIQ_CaseService.EscalationDecision d = SIQ_CaseService.evaluateEscalation(ctx, req.caseNumber, req.topic, true);
                res.eligible = d.eligible;
                res.statusCode = d.statusCode;
                res.message = d.message;
                res.caseId = d.caseRecord.Id;
                res.caseNumber = d.caseRecord.CaseNumber;
                res.queueId = d.queueId;
                if (!d.eligible) {
                    SIQ_ActionSupport.audit('EscalateCase', d.statusCode, ctx, d.caseRecord.Id, req.messagingSessionId);
                }
            } catch (Exception e) {
                SIQ_ActionSupport.Outcome o = SIQ_ActionSupport.fail('EscalateCase', e, ctx, req.messagingSessionId);
                res.statusCode = o.statusCode;
                res.message = o.message;
            }
            out.add(res);
        }
        return out;
    }
}
