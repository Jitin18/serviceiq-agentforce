/** Agent action: GetCaseHistory — customer-visible updates of a case in date order. Internal notes are withheld. */
public with sharing class SIQ_GetCaseHistoryAction {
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
        @InvocableVariable public String history;
        @InvocableVariable public Integer updateCount;
        @InvocableVariable public Integer internalNotesWithheld;
    }

    @InvocableMethod(label='SIQ Get Case History' description='Returns the dated, customer-visible updates on the customer case. Internal notes are never returned.' category='ServiceIQ')
    public static List<Response> run(List<Request> requests) {
        List<Response> out = new List<Response>();
        for (Request req : requests) {
            Response res = new Response();
            res.success = false;
            SIQ_Models.CustomerContext ctx;
            try {
                ctx = SIQ_ActionSupport.resolve(req.verificationToken, req.messagingSessionId);
                Case c = SIQ_CaseService.findCase(ctx, req.caseNumber, req.topic, false);
                List<String> lines = new List<String>{ SIQ_Format.dayTime(c.CreatedDate) + ' Case opened: ' + c.Subject };
                List<CaseComment> updates = SIQ_CaseService.publicUpdates(c.Id);
                for (CaseComment cc : updates) {
                    lines.add(SIQ_Format.dayTime(cc.CreatedDate) + ' ' + cc.CommentBody.abbreviate(600));
                }
                res.success = true;
                res.statusCode = 'FOUND';
                res.caseNumber = c.CaseNumber;
                res.updateCount = updates.size();
                res.internalNotesWithheld = SIQ_CaseService.internalNoteCount(c.Id);
                res.history = String.join(lines, ' | ');
                res.message = 'Case ' + c.CaseNumber + ' (' + c.Status + ') history, oldest first: ' + res.history;
                SIQ_ActionSupport.audit('GetCaseHistory', res.statusCode, ctx, c.Id, req.messagingSessionId);
            } catch (Exception e) {
                SIQ_ActionSupport.Outcome o = SIQ_ActionSupport.fail('GetCaseHistory', e, ctx, req.messagingSessionId);
                res.statusCode = o.statusCode;
                res.message = o.message;
            }
            out.add(res);
        }
        return out;
    }
}