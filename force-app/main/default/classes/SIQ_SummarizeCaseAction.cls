/**
 * Agent action: SummarizeCase — a deterministic case digest (status, age, latest customer-visible update,
 * SLA, escalation eligibility, next step). The agent turns this into a short customer summary; all facts
 * and dates come from here, so the model has nothing to invent.
 */
public with sharing class SIQ_SummarizeCaseAction {
    public class Request {
        @InvocableVariable(label='Case Number') public String caseNumber;
        @InvocableVariable(label='Topic' description='e.g. Billing, if no case number was given.') public String topic;
        @InvocableVariable(label='Verification Token') public String verificationToken;
        @InvocableVariable(label='Messaging Session Id') public String messagingSessionId;
    }

    public class Response {
        @InvocableVariable public Boolean success;
        @InvocableVariable public String statusCode;
        @InvocableVariable public String message;
        @InvocableVariable public String caseNumber;
        @InvocableVariable public String digest;
        @InvocableVariable public String latestUpdate;
        @InvocableVariable public String nextStep;
        @InvocableVariable public String escalationStatus;
    }

    @InvocableMethod(label='SIQ Summarize Case' description='Returns a factual digest of the customer case: status, age, latest update, SLA position, escalation eligibility and next step.' category='ServiceIQ')
    public static List<Response> run(List<Request> requests) {
        List<Response> out = new List<Response>();
        for (Request req : requests) {
            Response res = new Response();
            res.success = false;
            SIQ_Models.CustomerContext ctx;
            try {
                ctx = SIQ_ActionSupport.resolve(req.verificationToken, req.messagingSessionId);
                SIQ_CaseService.EscalationDecision d = SIQ_CaseService.evaluateEscalation(ctx, req.caseNumber, req.topic, false);
                Case c = d.caseRecord;
                List<CaseComment> updates = SIQ_CaseService.publicUpdates(c.Id);
                res.latestUpdate = updates.isEmpty() ? 'No customer-visible updates yet.'
                    : SIQ_Format.dayTime(updates[updates.size() - 1].CreatedDate) + ': ' + updates[updates.size() - 1].CommentBody.abbreviate(600);
                res.nextStep = SIQ_CaseService.nextStep(c);
                res.escalationStatus = d.statusCode + ' - ' + d.message;
                res.caseNumber = c.CaseNumber;
                res.digest = SIQ_CaseService.describeCase(c) + '. ' + updates.size() + ' customer-visible update(s); latest ' + res.latestUpdate +
                    ' SLA: ' + d.sla.summary + ' Escalation: ' + res.escalationStatus + ' Next step: ' + res.nextStep;
                res.success = true;
                res.statusCode = 'FOUND';
                res.message = res.digest;
                SIQ_ActionSupport.audit('SummarizeCase', res.statusCode, ctx, c.Id, req.messagingSessionId);
            } catch (Exception e) {
                SIQ_ActionSupport.Outcome o = SIQ_ActionSupport.fail('SummarizeCase', e, ctx, req.messagingSessionId);
                res.statusCode = o.statusCode;
                res.message = o.message;
            }
            out.add(res);
        }
        return out;
    }
}