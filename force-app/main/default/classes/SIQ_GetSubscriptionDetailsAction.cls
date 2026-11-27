/** Agent action: GetSubscriptionDetails — the verified customer's subscriptions with plan terms. */
public with sharing class SIQ_GetSubscriptionDetailsAction {
    public class Request {
        @InvocableVariable(label='Verification Token') public String verificationToken;
        @InvocableVariable(label='Messaging Session Id') public String messagingSessionId;
    }

    public class Response {
        @InvocableVariable public Boolean success;
        @InvocableVariable public String statusCode;
        @InvocableVariable public String message;
        @InvocableVariable public String subscriptions;
        @InvocableVariable public String currentPlan;
        @InvocableVariable public Integer licenses;
        @InvocableVariable public Decimal monthlyPrice;
    }

    @InvocableMethod(label='SIQ Get Subscription Details' description='Returns plan, licenses, monthly price, contract dates and status of the verified customer subscriptions.' category='ServiceIQ')
    public static List<Response> run(List<Request> requests) {
        List<Response> out = new List<Response>();
        for (Request req : requests) {
            Response res = new Response();
            res.success = false;
            SIQ_Models.CustomerContext ctx;
            try {
                ctx = SIQ_ActionSupport.resolve(req.verificationToken, req.messagingSessionId);
                List<SIQ_Models.Subscription> subs = new SIQ_AccountService().subscriptions(ctx);
                List<String> lines = new List<String>();
                for (SIQ_Models.Subscription s : subs) {
                    lines.add(SIQ_AccountService.describeSubscription(s));
                    if (s.status == 'Active' && res.currentPlan == null) {
                        res.currentPlan = s.plan;
                        res.licenses = s.licenses;
                        res.monthlyPrice = s.monthlyPrice;
                    }
                }
                res.success = !subs.isEmpty();
                res.statusCode = subs.isEmpty() ? 'NO_DATA' : 'FOUND';
                res.subscriptions = String.join(lines, ' | ');
                res.message = subs.isEmpty() ? 'No subscriptions were found on this account.' : res.subscriptions;
                SIQ_ActionSupport.audit('GetSubscriptionDetails', res.statusCode, ctx, null, req.messagingSessionId);
            } catch (Exception e) {
                SIQ_ActionSupport.Outcome o = SIQ_ActionSupport.fail('GetSubscriptionDetails', e, ctx, req.messagingSessionId);
                res.statusCode = o.statusCode;
                res.message = o.message;
            }
            out.add(res);
        }
        return out;
    }
}