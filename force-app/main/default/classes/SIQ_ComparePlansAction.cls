/** Agent action: ComparePlans — deterministic plan pricing and feature comparison from the plan catalog. */
public with sharing class SIQ_ComparePlansAction {
    public class Request {
        @InvocableVariable(label='Plan A' description='First plan name (Starter, Business, Enterprise, Enterprise Plus). Blank = all plans.') public String planA;
        @InvocableVariable(label='Plan B' description='Second plan name.') public String planB;
        @InvocableVariable(label='Licenses' description='License count to price. Blank = the customer current license count.') public Integer licenses;
        @InvocableVariable(label='Verification Token') public String verificationToken;
        @InvocableVariable(label='Messaging Session Id') public String messagingSessionId;
    }

    public class Response {
        @InvocableVariable public Boolean success;
        @InvocableVariable public String statusCode;
        @InvocableVariable public String message;
        @InvocableVariable public String comparison;
        @InvocableVariable public String currentPlan;
    }

    @InvocableMethod(label='SIQ Compare Plans' description='Compares plans: base price, included licenses, per-license price, support, SLA, features and the exact monthly cost for a license count.' category='ServiceIQ')
    public static List<Response> run(List<Request> requests) {
        List<Response> out = new List<Response>();
        for (Request req : requests) {
            Response res = new Response();
            res.success = false;
            SIQ_Models.CustomerContext ctx;
            try {
                Integer seats = req.licenses;
                if (String.isNotBlank(req.verificationToken) || String.isNotBlank(req.messagingSessionId)) {
                    ctx = SIQ_ActionSupport.resolve(req.verificationToken, req.messagingSessionId);
                    for (SIQ_Models.Subscription s : new SIQ_AccountService().subscriptions(ctx)) {
                        if (s.status == 'Active' && res.currentPlan == null) {
                            res.currentPlan = s.plan;
                            if (seats == null || seats < 1) {
                                seats = s.licenses;
                            }
                        }
                    }
                }
                SIQ_PolicyService.ComparisonResult r = SIQ_PolicyService.comparePlans(req.planA, req.planB, seats, res.currentPlan);
                res.statusCode = r.statusCode;
                res.success = r.statusCode == 'OK';
                res.comparison = r.comparison;
                res.message = r.message;
                SIQ_ActionSupport.audit('ComparePlans', r.statusCode, ctx, null, req.messagingSessionId);
            } catch (Exception e) {
                SIQ_ActionSupport.Outcome o = SIQ_ActionSupport.fail('ComparePlans', e, ctx, req.messagingSessionId);
                res.statusCode = o.statusCode;
                res.message = o.message;
            }
            out.add(res);
        }
        return out;
    }
}