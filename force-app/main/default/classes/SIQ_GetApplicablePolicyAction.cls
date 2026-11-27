/**
 * Agent action: RetrieveApplicablePolicy — authoritative policy versions with effective dates and status
 * (CURRENT / SUPERSEDED). Complements RAG: the Data Library returns the wording, this returns which
 * version governs. Public policy information only: no customer data, so no verification is needed.
 */
public with sharing class SIQ_GetApplicablePolicyAction {
    public class Request {
        @InvocableVariable(label='Policy Topic' description='LICENSE_REDUCTION (default) for removing licenses / cancellation fees.') public String policyTopic;
    }

    public class Response {
        @InvocableVariable public Boolean success;
        @InvocableVariable public String statusCode;
        @InvocableVariable public String message;
        @InvocableVariable public String policyVersions;
    }

    @InvocableMethod(label='SIQ Get Applicable Policy' description='Returns every version of a policy with effective dates and whether it is current or superseded, and which version governs.' category='ServiceIQ')
    public static List<Response> run(List<Request> requests) {
        List<Response> out = new List<Response>();
        for (Request req : requests) {
            Response res = new Response();
            String topic = String.isBlank(req.policyTopic) ? SIQ_PolicyService.LICENSE_REDUCTION : req.policyTopic.trim().toUpperCase();
            res.policyVersions = SIQ_PolicyService.applicablePolicy(topic);
            res.success = String.isNotBlank(res.policyVersions);
            res.statusCode = res.success ? 'FOUND' : 'NOT_FOUND';
            res.message = res.success ? res.policyVersions : 'No structured policy rules exist for ' + topic + '; use the policy library.';
            SIQ_ActionSupport.audit('GetApplicablePolicy', res.statusCode, null, null, null);
            out.add(res);
        }
        return out;
    }
}