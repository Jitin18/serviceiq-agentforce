/**
 * Business exception carrying a stable status code (NOT_VERIFIED, NOT_FOUND, INVALID_INPUT, ...) that
 * actions return to the agent. Messages are customer-safe; technical detail goes to the audit log only.
 */
public inherited sharing class SIQ_ServiceException extends Exception {
    public String code = 'ERROR';

    public static SIQ_ServiceException of(String code, String message) {
        SIQ_ServiceException e = new SIQ_ServiceException(message);
        e.code = code;
        return e;
    }
}
