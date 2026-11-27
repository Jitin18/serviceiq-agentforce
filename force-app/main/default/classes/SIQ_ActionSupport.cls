/**
 * Shared plumbing for agent actions: resolve the verified customer, map exceptions to customer-safe
 * status codes, and audit every invocation. Agentforce invokes actions with one request at a time;
 * each service performs a constant number of queries per request.
 */
public inherited sharing class SIQ_ActionSupport {
    public static final String GENERIC_ERROR = 'Something went wrong while retrieving that information. Nothing was changed.';

    public class Outcome {
        public String statusCode;
        public String message;
    }

    public static SIQ_Models.CustomerContext resolve(String token, String messagingSessionId) {
        return SIQ_IdentityService.resolve(token, messagingSessionId);
    }

    /** Converts any exception into a status code + safe message, and audits it. */
    public static Outcome fail(String action, Exception e, SIQ_Models.CustomerContext ctx, String interactionId) {
        Outcome o = new Outcome();
        if (e instanceof SIQ_ServiceException) {
            o.statusCode = ((SIQ_ServiceException) e).code;
            o.message = e.getMessage();
        } else {
            o.statusCode = 'ERROR';
            o.message = GENERIC_ERROR;
        }
        SIQ_AuditLogger.log(action, SIQ_AuditLogger.statusFor(o.statusCode), o.statusCode, ctx == null ? null : ctx.accountId, null,
            interactionId, e instanceof SIQ_ServiceException ? null : e.getTypeName() + ': ' + e.getMessage(), null);
        return o;
    }

    public static void audit(String action, String code, SIQ_Models.CustomerContext ctx, Id caseId, String interactionId) {
        SIQ_AuditLogger.log(action, SIQ_AuditLogger.statusFor(code), code, ctx == null ? null : ctx.accountId, caseId, interactionId, null, null);
    }
}
