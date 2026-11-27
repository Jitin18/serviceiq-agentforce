/** Agent action: GetCustomerProfile — the verified customer's account profile (no sensitive fields). */
public with sharing class SIQ_GetCustomerProfileAction {
    public class Request {
        @InvocableVariable(label='Verification Token') public String verificationToken;
        @InvocableVariable(label='Messaging Session Id') public String messagingSessionId;
    }

    public class Response {
        @InvocableVariable public Boolean success;
        @InvocableVariable public String statusCode;
        @InvocableVariable public String message;
        @InvocableVariable public String accountNumber;
        @InvocableVariable public String accountName;
        @InvocableVariable public String segment;
        @InvocableVariable public String accountStatus;
        @InvocableVariable public String contactName;
        @InvocableVariable public String contactEmailMasked;
        @InvocableVariable public String dataSource;
    }

    @InvocableMethod(label='SIQ Get Customer Profile' description='Returns the verified customer account profile.' category='ServiceIQ')
    public static List<Response> run(List<Request> requests) {
        List<Response> out = new List<Response>();
        for (Request req : requests) {
            Response res = new Response();
            res.success = false;
            SIQ_Models.CustomerContext ctx;
            try {
                ctx = SIQ_ActionSupport.resolve(req.verificationToken, req.messagingSessionId);
                SIQ_Models.CustomerProfile p = new SIQ_AccountService().profile(ctx);
                res.success = true;
                res.statusCode = 'FOUND';
                res.accountNumber = p.accountNumber;
                res.accountName = p.accountName;
                res.segment = p.segment;
                res.accountStatus = p.status;
                res.contactName = p.contactName;
                res.contactEmailMasked = p.contactEmailMasked;
                res.dataSource = 'SIMULATED_SNOWFLAKE';
                res.message = 'Account ' + p.accountNumber + ' (' + p.accountName + '), ' + p.segment + ' segment, status ' + p.status + '.';
                SIQ_ActionSupport.audit('GetCustomerProfile', res.statusCode, ctx, null, req.messagingSessionId);
            } catch (Exception e) {
                SIQ_ActionSupport.Outcome o = SIQ_ActionSupport.fail('GetCustomerProfile', e, ctx, req.messagingSessionId);
                res.statusCode = o.statusCode;
                res.message = o.message;
            }
            out.add(res);
        }
        return out;
    }
}