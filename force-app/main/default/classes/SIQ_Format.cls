/**
 * Deterministic formatting helpers so amounts and dates reach the agent pre-formatted and exact.
 */
public inherited sharing class SIQ_Format {
    public static Decimal nz(Decimal v) {
        return v == null ? 0 : v;
    }

    public static String money(Decimal v) {
        Decimal value = nz(v);
        String s = String.valueOf(value.abs().setScale(2, RoundingMode.HALF_UP));
        String intPart = s.substringBefore('.');
        String grouped = '';
        Integer count = 0;
        for (Integer i = intPart.length() - 1; i >= 0; i--) {
            grouped = intPart.substring(i, i + 1) + grouped;
            count++;
            if (count == 3 && i > 0) {
                grouped = ',' + grouped;
                count = 0;
            }
        }
        return (value < 0 ? '-' : '') + '$' + grouped + '.' + s.substringAfter('.');
    }

    public static String signedMoney(Decimal v) {
        return (nz(v) > 0 ? '+' : '') + money(v);
    }

    public static String day(Date d) {
        return d == null ? '' : Datetime.newInstance(d.year(), d.month(), d.day()).format('MMM d, yyyy');
    }

    public static String dayTime(Datetime dt) {
        return dt == null ? '' : dt.format('MMM d, yyyy h:mm a z');
    }

    public static String month(Date d) {
        return d == null ? '' : Datetime.newInstance(d.year(), d.month(), d.day()).format('MMMM yyyy');
    }

    public static String maskEmail(String email) {
        if (String.isBlank(email) || !email.contains('@')) {
            return '';
        }
        String local = email.substringBefore('@');
        return local.left(1) + '***@' + email.substringAfter('@');
    }

    public static String sha256(String value) {
        return EncodingUtil.convertToHex(Crypto.generateDigest('SHA-256', Blob.valueOf(value == null ? '' : value)));
    }

    public static String newCorrelationId() {
        return EncodingUtil.convertToHex(Crypto.generateAesKey(128)).left(32);
    }
}
