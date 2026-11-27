/**
 * Writes one Agent_Audit_Log__c row per agent action. Never stores message text, emails, passcodes or
 * tokens: only action, outcome, status code, record links and a hashed subject key for lockout.
 * Logging failures never break the customer-facing action (partial-success insert).
 */
public without sharing class SIQ_AuditLogger {
    public static String log(String action, String status, String code, Id accountId, Id caseId,
                             String interactionId, String errorMessage, String subjectKey) {
        String correlationId = SIQ_Format.newCorrelationId();
        Agent_Audit_Log__c row = new Agent_Audit_Log__c(
            Agent_Action__c = action == null ? null : action.left(80),
            Execution_Status__c = status,
            Status_Code__c = code == null ? null : code.left(60),
            Related_Account__c = accountId,
            Related_Case__c = caseId,
            Interaction_Id__c = interactionId == null ? null : interactionId.left(80),
            Error_Message__c = errorMessage == null ? null : errorMessage.left(255),
            Subject_Key__c = subjectKey,
            Correlation_Id__c = correlationId
        );
        Database.insert(row, false);
        return correlationId;
    }

    /** Maps a service status code to the audit Execution Status picklist. */
    public static String statusFor(String code) {
        switch on code {
            when 'NOT_FOUND', 'NO_DATA', 'INSUFFICIENT_HISTORY' {
                return 'Not Found';
            }
            when 'NOT_VERIFIED', 'LOCKED' {
                return 'Denied';
            }
            when 'INVALID_INPUT', 'AMBIGUOUS' {
                return 'Invalid Input';
            }
            when 'ERROR', 'CONFIG_ERROR', 'FAILED' {
                return 'Failed';
            }
            when 'NOT_YET_ELIGIBLE', 'CASE_CLOSED', 'ALREADY_ESCALATED', 'NEEDS_REVIEW' {
                return 'Not Eligible';
            }
            when else {
                return 'Success';
            }
        }
    }
}
