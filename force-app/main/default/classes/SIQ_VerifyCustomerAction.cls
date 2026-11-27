/**
 * Agent action: Verify Customer (SIMULATED authentication for Agent Preview; production uses the
 * authenticated Messaging session). Returns an opaque, signed, expiring token stored in an agent variable.
 */
public with sharing class SIQ_VerifyCustomerAction {
    public class Request {
        @InvocableVariable(label='Email' description='Email address on the customer account.')
        public String email;
        @InvocableVariable(label='Passcode' description='6-digit demo passcode.')
        public String passcode;
        @InvocableVariable(label='Messaging Session Id' description='Bound from the channel; when it resolves to a verified contact no passcode is needed.')
        public String messagingSessionId;
    }

    public class Response {
        @InvocableVariable public Boolean verified;
        @InvocableVariable public String statusCode;
        @InvocableVariable public String message;
        @InvocableVariable public String verificationToken;
        @InvocableVariable public String firstName;
        @InvocableVariable public String accountNumber;
    }

    @InvocableMethod(label='SIQ Verify Customer' description='Verifies the customer (demo email + passcode, or authenticated messaging session) and returns a verification token.' category='ServiceIQ')
    public static List<Response> run(List<Request> requests) {
        List<Response> out = new List<Response>();
        for (Request req : requests) {
            Response res = new Response();
            res.verified = false;
            try {
                if (String.isNotBlank(req.messagingSessionId) && String.isBlank(req.email)) {
                    SIQ_Models.CustomerContext ctx = SIQ_IdentityService.resolve(null, req.messagingSessionId);
                    res.verified = true;
                    res.statusCode = 'VERIFIED';
                    res.message = 'Customer identified from the authenticated messaging session.';
                    res.firstName = ctx.firstName;
                    res.accountNumber = ctx.accountNumber;
                } else {
                    SIQ_IdentityService.VerificationResult v = SIQ_IdentityService.verify(req.email, req.passcode);
                    res.verified = v.verified;
                    res.statusCode = v.statusCode;
                    res.message = v.message;
                    res.verificationToken = v.token;
                    if (v.context != null) {
                        res.firstName = v.context.firstName;
                        res.accountNumber = v.context.accountNumber;
                    }
                }
            } catch (Exception e) {
                SIQ_ActionSupport.Outcome o = SIQ_ActionSupport.fail(SIQ_IdentityService.ACTION_VERIFY, e, null, req.messagingSessionId);
                res.statusCode = o.statusCode;
                res.message = o.statusCode == 'NOT_VERIFIED' ? 'Those details could not be verified.' : o.message;
            }
            out.add(res);
        }
        return out;
    }
}