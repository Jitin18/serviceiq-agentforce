/**
 * Resolves WHO the customer is. The model never supplies identity.
 *
 * Production path: Messaging for In-App & Web with authenticated (verified) users. The agent binds
 *   @MessagingSession.Id into every action; Apex reads MessagingSession -> MessagingEndUser.ContactId.
 * POC / Agent Preview path (SIMULATED AUTHENTICATION, clearly not production auth):
 *   email + fictional demo passcode -> HMAC-signed, expiring token. Every action re-validates the token
 *   and re-loads the customer server-side.
 */
public with sharing class SIQ_IdentityService {
    public static final String ACTION_VERIFY = 'VerifyCustomer';
    private static final Pattern EMAIL_PATTERN = Pattern.compile('^[A-Za-z0-9._%+\\-]+@[A-Za-z0-9.\\-]+\\.[A-Za-z]{2,}$');
    private static final Pattern PASSCODE_PATTERN = Pattern.compile('^[0-9]{6}$');

    public class VerificationResult {
        public Boolean verified = false;
        public String statusCode;
        public String message;
        public String token;
        public SIQ_Models.CustomerContext context;
    }

    public static VerificationResult verify(String email, String passcode) {
        VerificationResult r = new VerificationResult();
        String normalizedEmail = email == null ? '' : email.trim().toLowerCase();
        String code = passcode == null ? '' : passcode.trim();
        if (!EMAIL_PATTERN.matcher(normalizedEmail).matches() || !PASSCODE_PATTERN.matcher(code).matches()) {
            r.statusCode = 'INVALID_INPUT';
            r.message = 'Please provide the email address on the account and the 6-digit passcode.';
            return r;
        }
        String subjectKey = SIQ_Format.sha256(normalizedEmail);
        if (recentFailures(subjectKey) >= SIQ_Config.maxVerificationAttempts()) {
            r.statusCode = 'LOCKED';
            r.message = 'Too many failed attempts. Verification is locked for 15 minutes.';
            SIQ_AuditLogger.log(ACTION_VERIFY, 'Denied', 'LOCKED', null, null, null, null, subjectKey);
            return r;
        }
        // SYSTEM_MODE is deliberate and narrow: the agent user must not be able to read passcode hashes.
        List<Contact> matches = [
            SELECT Id, Customer_Identifier__c, Demo_Passcode_Hash__c
            FROM Contact
            WHERE Email = :normalizedEmail AND Customer_Identifier__c != null
            WITH SYSTEM_MODE LIMIT 2
        ];
        Boolean ok = matches.size() == 1 && matches[0].Demo_Passcode_Hash__c != null &&
            matches[0].Demo_Passcode_Hash__c == hashPasscode(matches[0].Customer_Identifier__c, code);
        if (!ok) {
            r.statusCode = 'NOT_VERIFIED';
            r.message = 'Those details could not be verified.';
            SIQ_AuditLogger.log(ACTION_VERIFY, 'Denied', 'NOT_VERIFIED', null, null, null, null, subjectKey);
            return r;
        }
        r.context = loadContext(matches[0].Id);
        r.token = issueToken(matches[0].Id);
        r.verified = true;
        r.statusCode = 'VERIFIED';
        r.message = 'Customer verified (simulated demo authentication).';
        SIQ_AuditLogger.log(ACTION_VERIFY, 'Success', 'VERIFIED', r.context.accountId, null, null, null, subjectKey);
        return r;
    }

    /** Resolves the verified customer or throws NOT_VERIFIED. */
    public static SIQ_Models.CustomerContext resolve(String token, String messagingSessionId) {
        Id contactId = null;
        if (String.isNotBlank(messagingSessionId)) {
            contactId = contactFromMessagingSession(messagingSessionId);
        }
        if (contactId == null && String.isNotBlank(token)) {
            contactId = contactFromToken(token);
        }
        if (contactId == null) {
            throw SIQ_ServiceException.of('NOT_VERIFIED', 'The customer has not been verified in this conversation.');
        }
        return loadContext(contactId);
    }

    public static String hashPasscode(String customerIdentifier, String passcode) {
        return SIQ_Format.sha256(customerIdentifier + ':' + passcode);
    }

    @TestVisible
    private static String issueToken(Id contactId) {
        Long expires = System.now().addMinutes(SIQ_Config.tokenTtlMinutes()).getTime();
        String payload = contactId + '|' + expires;
        return EncodingUtil.base64Encode(Blob.valueOf(payload)) + '.' + sign(payload);
    }

    @TestVisible
    private static Id contactFromToken(String token) {
        try {
            String encoded = token.substringBefore('.');
            String signature = token.substringAfter('.');
            String payload = EncodingUtil.base64Decode(encoded).toString();
            if (String.isBlank(signature) || sign(payload) != signature) {
                return null;
            }
            Long expires = Long.valueOf(payload.substringAfter('|'));
            if (System.now().getTime() > expires) {
                return null;
            }
            return Id.valueOf(payload.substringBefore('|'));
        } catch (Exception e) {
            return null; // malformed token is simply "not verified"
        }
    }

    private static String sign(String payload) {
        String secret = SIQ_Config.settings().Token_Secret__c;
        if (String.isBlank(secret)) {
            throw SIQ_ServiceException.of('CONFIG_ERROR', 'Customer verification is not configured.');
        }
        return EncodingUtil.convertToHex(Crypto.generateMac('HmacSHA256', Blob.valueOf(payload), Blob.valueOf(secret)));
    }

    private static Id contactFromMessagingSession(String sessionId) {
        if (!(sessionId instanceof Id)) {
            return null;
        }
        try {
            // Dynamic so the class deploys to orgs without Messaging. Production also requires the
            // Messaging end user to be authenticated (verified) by the channel before ContactId is trusted.
            List<SObject> rows = Database.query(
                'SELECT MessagingEndUser.ContactId FROM MessagingSession WHERE Id = :sessionId LIMIT 1');
            if (!rows.isEmpty()) {
                SObject endUser = rows[0].getSObject('MessagingEndUser');
                return endUser == null ? null : (Id) endUser.get('ContactId');
            }
        } catch (Exception e) {
            return null;
        }
        return null;
    }

    private static SIQ_Models.CustomerContext loadContext(Id contactId) {
        List<Contact> rows = [
            SELECT Id, FirstName, AccountId, Account.AccountNumber, Account.Name, Customer_Identifier__c
            FROM Contact WHERE Id = :contactId AND Customer_Identifier__c != null WITH SYSTEM_MODE LIMIT 1
        ];
        if (rows.isEmpty() || rows[0].AccountId == null) {
            throw SIQ_ServiceException.of('NOT_VERIFIED', 'The verified customer could not be found.');
        }
        SIQ_Models.CustomerContext ctx = new SIQ_Models.CustomerContext();
        ctx.contactId = rows[0].Id;
        ctx.firstName = rows[0].FirstName;
        ctx.accountId = rows[0].AccountId;
        ctx.accountNumber = rows[0].Account.AccountNumber;
        ctx.accountName = rows[0].Account.Name;
        ctx.customerIdentifier = rows[0].Customer_Identifier__c;
        return ctx;
    }

    private static Integer recentFailures(String subjectKey) {
        Datetime since = System.now().addMinutes(-15);
        return [
            SELECT COUNT() FROM Agent_Audit_Log__c
            WHERE Subject_Key__c = :subjectKey AND Agent_Action__c = :ACTION_VERIFY
              AND Execution_Status__c = 'Denied' AND CreatedDate >= :since
            WITH SYSTEM_MODE
        ];
    }
}
