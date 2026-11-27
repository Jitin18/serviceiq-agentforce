/** Agent action: CheckSLA — SLA position and escalation eligibility of a case. Changes nothing. */
public with sharing class SIQ_CheckSLAAction {
    public class Request {
        @InvocableVariable(label='Case Number') public String caseNumber;
        @InvocableVariable(label='Topic' description='e.g. Billing, if no case number was given.') public String topic;
        @InvocableVariable(label='Customer Description' description='The customer\'s own words describing which case they mean, e.g. "tax on my invoice".') public String customerDescription;
        @InvocableVariable(label='Customer Message' description='The customer\'s latest message, verbatim.') public String customerMessage;
        @InvocableVariable(label='Verification Token') public String verificationToken;
        @InvocableVariable(label='Messaging Session Id') public String messagingSessionId;
    }

    public class Response {
        @InvocableVariable public Boolean success;
        @InvocableVariable public String statusCode;
        @InvocableVariable public String message;
        @InvocableVariable public String caseNumber;
        @InvocableVariable public String caseSubject;
        @InvocableVariable public Boolean descriptionMatches;
        @InvocableVariable public Boolean escalationRequested;
        @InvocableVariable public Boolean slaBreached;
        @InvocableVariable public String slaSummary;
        @InvocableVariable public Integer caseAgeDays;
        @InvocableVariable public Boolean escalationEligible;
        @InvocableVariable public String escalationDecision;
        @InvocableVariable public String escalationReason;
    }

    @InvocableMethod(label='SIQ Check SLA' description='Calculates the case age, resolution target and whether it is breached, and whether the case qualifies for customer-requested escalation. Changes nothing.' category='ServiceIQ')
    public static List<Response> run(List<Request> requests) {
        List<Response> out = new List<Response>();
        for (Request req : requests) {
            Response res = new Response();
            res.success = false;
            SIQ_Models.CustomerContext ctx;
            try {
                ctx = SIQ_ActionSupport.resolve(req.verificationToken, req.messagingSessionId);
                SIQ_CaseService.EscalationDecision d = SIQ_CaseService.evaluateEscalation(ctx, req.caseNumber, req.topic, false);
                res.success = true;
                res.statusCode = 'FOUND';
                res.caseNumber = d.caseRecord.CaseNumber;
                res.caseSubject = d.caseRecord.Subject;
                res.descriptionMatches = SIQ_CaseService.matchesDescription(d.caseRecord, req.customerDescription);
                res.escalationRequested = SIQ_CaseService.isEscalationRequest(req.customerMessage);
                res.slaBreached = d.sla.breached;
                res.slaSummary = d.sla.summary;
                res.caseAgeDays = d.sla.ageDays;
                res.escalationEligible = d.eligible;
                res.escalationDecision = d.statusCode;
                res.escalationReason = d.message;
                res.message = d.sla.summary + ' ' + d.message;
                SIQ_ActionSupport.audit('CheckSLA', res.statusCode, ctx, d.caseRecord.Id, req.messagingSessionId);
            } catch (Exception e) {
                SIQ_ActionSupport.Outcome o = SIQ_ActionSupport.fail('CheckSLA', e, ctx, req.messagingSessionId);
                res.statusCode = o.statusCode;
                res.message = o.message;
            }
            out.add(res);
        }
        return out;
    }
}