/**
 * Agent action: CheckPolicyEligibility — can the verified customer remove additional licenses without a
 * penalty? Applies the policy version in effect on the activation date. Changes nothing.
 */
public with sharing class SIQ_CheckPolicyEligibilityAction {
    public class Request {
        @InvocableVariable(label='Licenses To Remove' description='Number of additional licenses the customer wants to remove. Blank = all additional licenses.') public Integer licensesToRemove;
        @InvocableVariable(label='Verification Token') public String verificationToken;
        @InvocableVariable(label='Messaging Session Id') public String messagingSessionId;
    }

    public class Response {
        @InvocableVariable public Boolean success;
        @InvocableVariable public String statusCode;
        @InvocableVariable public String message;
        @InvocableVariable public Boolean penaltyFree;
        @InvocableVariable public String fee;
        @InvocableVariable public String monthlySavings;
        @InvocableVariable public String activationDate;
        @InvocableVariable public Integer daysSinceActivation;
        @InvocableVariable public String penaltyFreeUntil;
        @InvocableVariable public String policyReference;
        @InvocableVariable public String policyNote;
        @InvocableVariable public Boolean needsHumanReview;
    }

    @InvocableMethod(label='SIQ Check Policy Eligibility' description='Deterministically decides whether additional licenses can be removed without a penalty, using the effective-dated cancellation policy. Changes nothing.' category='ServiceIQ')
    public static List<Response> run(List<Request> requests) {
        List<Response> out = new List<Response>();
        for (Request req : requests) {
            Response res = new Response();
            res.success = false;
            SIQ_Models.CustomerContext ctx;
            try {
                ctx = SIQ_ActionSupport.resolve(req.verificationToken, req.messagingSessionId);
                SIQ_PolicyService.EligibilityResult r = new SIQ_PolicyService().checkLicenseReduction(ctx, req.licensesToRemove);
                res.statusCode = r.statusCode;
                res.message = r.message;
                res.success = r.statusCode == 'ELIGIBLE_NO_PENALTY' || r.statusCode == 'PENALTY_APPLIES';
                res.penaltyFree = r.statusCode == 'ELIGIBLE_NO_PENALTY';
                res.needsHumanReview = r.statusCode == 'NEEDS_REVIEW';
                res.fee = r.fee == null ? null : SIQ_Format.money(r.fee);
                res.monthlySavings = r.monthlySavings == null ? null : SIQ_Format.money(r.monthlySavings);
                res.activationDate = SIQ_Format.day(r.activationDate);
                res.daysSinceActivation = r.daysSinceActivation;
                res.penaltyFreeUntil = SIQ_Format.day(r.penaltyFreeUntil);
                res.policyReference = r.policyReference;
                res.policyNote = r.policyNote;
                SIQ_ActionSupport.audit('CheckPolicyEligibility', r.statusCode, ctx, null, req.messagingSessionId);
            } catch (Exception e) {
                SIQ_ActionSupport.Outcome o = SIQ_ActionSupport.fail('CheckPolicyEligibility', e, ctx, req.messagingSessionId);
                res.statusCode = o.statusCode;
                res.message = o.message;
            }
            out.add(res);
        }
        return out;
    }
}