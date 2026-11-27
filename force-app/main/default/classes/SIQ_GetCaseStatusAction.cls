/** Agent action: GetCaseStatus — status of a case on the verified customer's account (or a list of open cases). */
public with sharing class SIQ_GetCaseStatusAction {
    public class Request {
        @InvocableVariable(label='Case Number' description='Case number if the customer gave one, e.g. 00001234.') public String caseNumber;
        @InvocableVariable(label='Topic' description='What the case is about if no number was given, e.g. Billing, Account, Product.') public String topic;
        @InvocableVariable(label='Verification Token') public String verificationToken;
        @InvocableVariable(label='Messaging Session Id') public String messagingSessionId;
    }

    public class Response {
        @InvocableVariable public Boolean success;
        @InvocableVariable public String statusCode;
        @InvocableVariable public String message;
        @InvocableVariable public String caseNumber;
        @InvocableVariable public String subject;
        @InvocableVariable public String caseStatus;
        @InvocableVariable public String priority;
        @InvocableVariable public String openedOn;
        @InvocableVariable public Boolean isEscalated;
        @InvocableVariable public String nextStep;
        @InvocableVariable public String openCases;
    }

    @InvocableMethod(label='SIQ Get Case Status' description='Finds the customer case by number or topic and returns its status, priority, owner team and next step. Lists open cases when several match.' category='ServiceIQ')
    public static List<Response> run(List<Request> requests) {
        List<Response> out = new List<Response>();
        for (Request req : requests) {
            Response res = new Response();
            res.success = false;
            SIQ_Models.CustomerContext ctx;
            try {
                ctx = SIQ_ActionSupport.resolve(req.verificationToken, req.messagingSessionId);
                List<String> open = new List<String>();
                for (Case c : SIQ_CaseService.casesFor(ctx, false)) {
                    open.add(c.CaseNumber + ' "' + c.Subject + '" (' + c.Status + ')');
                }
                res.openCases = String.join(open, '; ');
                Case c = SIQ_CaseService.findCase(ctx, req.caseNumber, req.topic, false);
                res.success = true;
                res.statusCode = 'FOUND';
                res.caseNumber = c.CaseNumber;
                res.subject = c.Subject;
                res.caseStatus = c.Status;
                res.priority = c.Priority;
                res.openedOn = SIQ_Format.dayTime(c.CreatedDate);
                res.isEscalated = c.IsEscalated;
                res.nextStep = SIQ_CaseService.nextStep(c);
                res.message = SIQ_CaseService.describeCase(c) + '. ' + res.nextStep;
                SIQ_ActionSupport.audit('GetCaseStatus', res.statusCode, ctx, c.Id, req.messagingSessionId);
            } catch (Exception e) {
                SIQ_ActionSupport.Outcome o = SIQ_ActionSupport.fail('GetCaseStatus', e, ctx, req.messagingSessionId);
                res.statusCode = o.statusCode;
                res.message = o.message;
            }
            out.add(res);
        }
        return out;
    }
}