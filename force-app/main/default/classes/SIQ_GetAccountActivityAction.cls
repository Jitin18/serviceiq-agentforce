/** Agent action: GetAccountActivity — recent account events (license, plan, price, payment changes). */
public with sharing class SIQ_GetAccountActivityAction {
    public class Request {
        @InvocableVariable(label='Days' description='Look-back window in days (default 90, max 365).') public Integer days;
        @InvocableVariable(label='Verification Token') public String verificationToken;
        @InvocableVariable(label='Messaging Session Id') public String messagingSessionId;
    }

    public class Response {
        @InvocableVariable public Boolean success;
        @InvocableVariable public String statusCode;
        @InvocableVariable public String message;
        @InvocableVariable public String activities;
        @InvocableVariable public Integer activityCount;
    }

    @InvocableMethod(label='SIQ Get Account Activity' description='Returns the verified customer account activity (license additions/removals, plan and price changes, payments) for a look-back window.' category='ServiceIQ')
    public static List<Response> run(List<Request> requests) {
        List<Response> out = new List<Response>();
        for (Request req : requests) {
            Response res = new Response();
            res.success = false;
            SIQ_Models.CustomerContext ctx;
            try {
                ctx = SIQ_ActionSupport.resolve(req.verificationToken, req.messagingSessionId);
                List<SIQ_Models.Activity> acts = new SIQ_AccountService().activities(ctx, req.days);
                List<String> lines = new List<String>();
                for (SIQ_Models.Activity a : acts) {
                    lines.add(SIQ_AccountService.describeActivity(a));
                }
                res.activityCount = acts.size();
                res.success = true;
                res.statusCode = acts.isEmpty() ? 'NO_DATA' : 'FOUND';
                res.activities = String.join(lines, ' | ');
                res.message = acts.isEmpty() ? 'No account activity was recorded in that period.' : 'Newest first: ' + res.activities;
                SIQ_ActionSupport.audit('GetAccountActivity', res.statusCode, ctx, null, req.messagingSessionId);
            } catch (Exception e) {
                SIQ_ActionSupport.Outcome o = SIQ_ActionSupport.fail('GetAccountActivity', e, ctx, req.messagingSessionId);
                res.statusCode = o.statusCode;
                res.message = o.message;
            }
            out.add(res);
        }
        return out;
    }
}