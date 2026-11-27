/**
 * Case Intelligence business logic over Service Cloud Case. Enforces that a customer can only see or act on
 * cases of their own account; another customer's case is reported as "not found on your account" (no
 * existence disclosure) and audited as a denied cross-account attempt. Only customer-visible (published)
 * case comments are ever returned; internal notes are counted, never exposed.
 */
public with sharing class SIQ_CaseService {

    public class SlaStatus {
        public Decimal targetHours;
        public Datetime dueAt;
        public Decimal ageHours;
        public Integer ageDays;
        public Boolean breached;
        public Decimal hoursOverdue;
        public Decimal hoursRemaining;
        public String policyReference;
        public String summary;
    }

    public class EscalationDecision {
        public Boolean eligible = false;
        public String statusCode;
        public String message;
        public Case caseRecord;
        public Id queueId;
        public SlaStatus sla;
    }

    private static final String CASE_FIELDS =
        'Id, CaseNumber, Subject, Status, Priority, Type, IsClosed, IsEscalated, CreatedDate, ClosedDate, ' +
        'Escalated_On__c, Escalation_Reason__c, AccountId, ContactId, OwnerId, Owner.Name, Description';

    public static String normalizeCaseNumber(String raw) {
        if (String.isBlank(raw)) {
            return null;
        }
        String digits = raw.replaceAll('[^0-9]', '');
        if (String.isBlank(digits) || digits.length() > 10) {
            throw SIQ_ServiceException.of('INVALID_INPUT', 'Case numbers contain only digits, for example 00001234.');
        }
        return digits.leftPad(8, '0');
    }

    /** Open (or all) cases of the customer's account, newest first. */
    public static List<Case> casesFor(SIQ_Models.CustomerContext ctx, Boolean includeClosed) {
        Id accountId = ctx.accountId;
        String soql = 'SELECT ' + CASE_FIELDS + ' FROM Case WHERE AccountId = :accountId' +
            (includeClosed == true ? '' : ' AND IsClosed = false') + ' ORDER BY CreatedDate DESC LIMIT 20';
        return Database.queryWithBinds(soql, new Map<String, Object>{ 'accountId' => accountId }, AccessLevel.USER_MODE);
    }

    /**
     * Finds the case the customer means: an explicit case number, else the single open case matching the
     * topic (e.g. Billing), else the single open case. Throws NOT_FOUND / AMBIGUOUS otherwise.
     */
    public static Case findCase(SIQ_Models.CustomerContext ctx, String caseNumber, String topicHint, Boolean forUpdate) {
        String num = normalizeCaseNumber(caseNumber);
        if (num != null) {
            String soql = 'SELECT ' + CASE_FIELDS + ' FROM Case WHERE CaseNumber = :num LIMIT 1' + (forUpdate == true ? ' FOR UPDATE' : '');
            List<Case> rows = Database.queryWithBinds(soql, new Map<String, Object>{ 'num' => num }, AccessLevel.USER_MODE);
            if (rows.isEmpty() || rows[0].AccountId != ctx.accountId) {
                SIQ_ServiceException e = SIQ_ServiceException.of('NOT_FOUND', 'Case ' + num + ' was not found on your account.');
                if (!rows.isEmpty()) {
                    // Exists but belongs to another customer: audit as denied, answer exactly like "not found".
                    SIQ_AuditLogger.log('CaseAccess', 'Denied', 'CROSS_ACCOUNT', ctx.accountId, null, null,
                        'Customer referenced a case of another account', null);
                }
                throw e;
            }
            return rows[0];
        }
        List<Case> open = casesFor(ctx, false);
        if (open.isEmpty()) {
            throw SIQ_ServiceException.of('NOT_FOUND', 'There are no open cases on your account.');
        }
        List<Case> matches = new List<Case>();
        if (String.isNotBlank(topicHint)) {
            String topicKey = topicHint.trim().toLowerCase();
            for (Case c : open) {
                if ((c.Type != null && c.Type.toLowerCase() == topicKey) || (c.Subject != null && c.Subject.toLowerCase().contains(topicKey))) {
                    matches.add(c);
                }
            }
        }
        if (matches.isEmpty()) {
            matches = open;
        }
        if (matches.size() > 1) {
            List<String> options = new List<String>();
            for (Case c : matches) {
                options.add(c.CaseNumber + ' "' + c.Subject + '" (' + c.Status + ')');
            }
            throw SIQ_ServiceException.of('AMBIGUOUS', 'Several open cases match; ask which one: ' + String.join(options, '; '));
        }
        if (forUpdate == true) {
            Id caseId = matches[0].Id;
            return (Case) Database.queryWithBinds('SELECT ' + CASE_FIELDS + ' FROM Case WHERE Id = :caseId FOR UPDATE',
                new Map<String, Object>{ 'caseId' => caseId }, AccessLevel.USER_MODE)[0];
        }
        return matches[0];
    }

    public static String describeCase(Case c) {
        return 'Case ' + c.CaseNumber + ' "' + c.Subject + '": status ' + c.Status + ', priority ' + c.Priority +
            (c.Type == null ? '' : ', type ' + c.Type) + ', opened ' + SIQ_Format.dayTime(c.CreatedDate) +
            ', handled by ' + ownerLabel(c) + (c.IsEscalated ? ', escalated on ' + SIQ_Format.dayTime(c.Escalated_On__c) : '') +
            (c.IsClosed ? ', closed ' + SIQ_Format.dayTime(c.ClosedDate) : '');
    }

    // Words that describe nearly any case; ignored when matching the customer's description to a case.
    private static final Set<String> GENERIC_WORDS = new Set<String>{
        'the','and','for','with','about','that','this','these','those','from','into','please','can','you','your','yours',
        'our','ours','mine','its','has','have','had','been','was','were','are','not','still','now','again','just','also',
        'case','cases','ticket','complaint','complaints','issue','issues','problem','problems','request','question',
        'escalate','escalation','escalated','status','open','opened','raised','urgent','help','need','want','some','one',
        'bill','bills','billing','invoice','invoices','charge','charges','charged','account','support','team','latest',
        'recent','last','month','week','days','day','five','four','three','two','what','whats','why','how','when','which'
    };

    /**
     * Deterministic guard used before escalation: does the customer's own description of the case fit this case?
     * True when the description has no distinctive words (e.g. "my billing complaint"), mentions the case number, or
     * shares a distinctive word (or a 5-letter stem of one) with the case subject/description. False flags a mismatch
     * such as "tax" against a license-charges case, so the agent must ask the customer to confirm instead of escalating.
     */
    public static Boolean matchesDescription(Case c, String customerDescription) {
        if (String.isBlank(customerDescription)) {
            return true;
        }
        String text = (customerDescription).toLowerCase();
        if (c.CaseNumber != null && text.contains(c.CaseNumber.replaceFirst('^0+', ''))) {
            return true;
        }
        String caseText = ((c.Subject == null ? '' : c.Subject) + ' ' + (c.Description == null ? '' : c.Description)).toLowerCase();
        Boolean anyDistinctive = false;
        for (String w : text.split('[^a-z0-9]+')) {
            if (w.length() < 3 || GENERIC_WORDS.contains(w)) {
                continue;
            }
            anyDistinctive = true;
            if (caseText.contains(w) || (w.length() >= 6 && caseText.contains(w.substring(0, 5)))) {
                return true;
            }
        }
        return !anyDistinctive;
    }

    // Phrases that explicitly ask for escalation (English and Spanish "escalar").
    private static final List<String> ESCALATION_PHRASES = new List<String>{
        'escalat', 'escalar', 'escale', 'supervisor', 'manager', 'tier 2', 'higher priority', 'prioritize', 'prioritise',
        'expedite', 'speed up', 'speed it up'
    };
    // Short replies that accept an escalation the agent has just offered.
    private static final Pattern ACCEPTANCE = Pattern.compile(
        '^(yes|yeah|yep|yup|sure|ok|okay|please do|go ahead|do it|do that|si)\\b.*');

    /**
     * Deterministic guard used before escalation: does the customer's latest message explicitly ask for an escalation
     * (or briefly accept an offered one)? Frustration alone ("this is unacceptable") is not a request, so the agent must
     * offer escalation instead of performing it.
     */
    public static Boolean isEscalationRequest(String customerMessage) {
        if (String.isBlank(customerMessage)) {
            return false;
        }
        String text = customerMessage.toLowerCase().trim();
        for (String p : ESCALATION_PHRASES) {
            if (text.contains(p)) {
                return true;
            }
        }
        return text.split('\\s+').size() <= 8 && ACCEPTANCE.matcher(text).matches();
    }

    // Phrases that ask for a human (English and Spanish).
    private static final List<String> HUMAN_PHRASES = new List<String>{
        'person', 'human', 'someone', 'somebody', 'representative', 'specialist', 'real agent', 'live agent',
        'speak to', 'speak with', 'talk to', 'talk with', 'call me', 'contact me', 'reach out', 'connect me',
        'follow up', 'follow-up', 'manager', 'supervisor', 'escalat', 'persona', 'humano', 'representante'
    };

    /**
     * Deterministic consent guard for creating a human follow-up case: true when the customer's latest message asks for
     * a person or briefly accepts an offered follow-up. Frustration alone is not consent.
     */
    public static Boolean isHumanRequest(String customerMessage) {
        if (String.isBlank(customerMessage)) {
            return false;
        }
        String text = customerMessage.toLowerCase().trim();
        for (String p : HUMAN_PHRASES) {
            if (text.contains(p)) {
                return true;
            }
        }
        return text.split('\\s+').size() <= 8 && ACCEPTANCE.matcher(text).matches();
    }

    /**
     * Customer-facing owner description. Never exposes an individual employee's name: users map to "the support team",
     * the escalation queue to "the Tier 2 escalation team".
     */
    public static String ownerLabel(Case c) {
        Boolean isQueue = c.OwnerId != null && String.valueOf(c.OwnerId).startsWith('00G');
        if (isQueue && c.Owner != null && c.Owner.Name != null && c.Owner.Name.containsIgnoreCase('Tier 2')) {
            return 'the Tier 2 escalation team';
        }
        return 'the support team';
    }

    /** Customer-visible updates only (IsPublished = true), oldest first. */
    public static List<CaseComment> publicUpdates(Id caseId) {
        return [
            SELECT CommentBody, CreatedDate FROM CaseComment
            WHERE ParentId = :caseId AND IsPublished = true WITH USER_MODE ORDER BY CreatedDate ASC LIMIT 50
        ];
    }

    public static Integer internalNoteCount(Id caseId) {
        return [SELECT COUNT() FROM CaseComment WHERE ParentId = :caseId AND IsPublished = false WITH USER_MODE];
    }

    public static SlaStatus sla(Case c) {
        SIQ_Service_Policy__mdt policy = SIQ_Config.servicePolicy(c.Priority);
        SlaStatus s = new SlaStatus();
        s.targetHours = policy.Resolution_Target_Hours__c;
        s.policyReference = policy.Policy_Reference__c;
        s.dueAt = c.CreatedDate.addHours(s.targetHours.intValue());
        Datetime endPoint = c.IsClosed && c.ClosedDate != null ? c.ClosedDate : System.now();
        s.ageHours = Decimal.valueOf(endPoint.getTime() - c.CreatedDate.getTime()).divide(3600000, 1);
        s.ageDays = (s.ageHours / 24).intValue();
        s.breached = endPoint > s.dueAt;
        Decimal diff = Decimal.valueOf(endPoint.getTime() - s.dueAt.getTime()).divide(3600000, 1);
        s.hoursOverdue = s.breached ? diff : 0;
        s.hoursRemaining = s.breached ? 0 : -diff;
        String verb = c.IsClosed ? (s.breached ? 'was resolved after' : 'was resolved within') : (s.breached ? 'has missed' : 'is within');
        s.summary = 'Priority ' + c.Priority + ' resolution target is ' + s.targetHours.intValue() + ' hours (policy ' +
            s.policyReference + '), due ' + SIQ_Format.dayTime(s.dueAt) + '. The case ' + verb + ' its target' +
            (s.breached ? ' (' + s.hoursOverdue + ' hours over)' : (c.IsClosed ? '' : ' (' + s.hoursRemaining + ' hours remaining)')) +
            '. Case age: ' + s.ageDays + ' days (' + s.ageHours + ' hours).';
        return s;
    }

    /** Deterministic customer-requested escalation rules (policy EP-2). */
    public static EscalationDecision evaluateEscalation(SIQ_Models.CustomerContext ctx, String caseNumber, String topicHint, Boolean forUpdate) {
        EscalationDecision d = new EscalationDecision();
        Case c = findCase(ctx, caseNumber, topicHint, forUpdate);
        d.caseRecord = c;
        d.sla = sla(c);
        SIQ_Service_Policy__mdt policy = SIQ_Config.servicePolicy(c.Priority);
        Integer minDays = policy.Escalation_Min_Open_Days__c.intValue();
        Datetime eligibleFrom = c.CreatedDate.addDays(minDays);
        if (c.IsClosed) {
            d.statusCode = 'CASE_CLOSED';
            d.message = 'Case ' + c.CaseNumber + ' is closed, so it cannot be escalated. A new case can be opened if the issue continues.';
        } else if (c.IsEscalated || c.Status == 'Escalated') {
            d.statusCode = 'ALREADY_ESCALATED';
            d.message = 'Case ' + c.CaseNumber + ' was already escalated on ' + SIQ_Format.dayTime(c.Escalated_On__c) +
                ' and is with ' + ownerLabel(c) + '. No second escalation was made.';
        } else if (System.now() >= eligibleFrom || d.sla.breached) {
            List<Group> queues = [SELECT Id FROM Group WHERE Type = 'Queue' AND DeveloperName = :policy.Escalation_Queue__c LIMIT 1];
            if (queues.isEmpty()) {
                throw SIQ_ServiceException.of('CONFIG_ERROR', 'The escalation team is not configured.');
            }
            d.queueId = queues[0].Id;
            d.eligible = true;
            d.statusCode = 'ELIGIBLE';
            d.message = 'Case ' + c.CaseNumber + ' qualifies for escalation under policy ' + policy.Policy_Reference__c + ': it has been open ' +
                d.sla.ageDays + ' days (threshold ' + minDays + ' days for ' + c.Priority + ' priority)' +
                (d.sla.breached ? ' and has missed its ' + d.sla.targetHours.intValue() + '-hour resolution target' : '') + '.';
        } else {
            d.statusCode = 'NOT_YET_ELIGIBLE';
            d.message = 'Case ' + c.CaseNumber + ' does not qualify for escalation yet under policy ' + policy.Policy_Reference__c +
                ': ' + c.Priority + ' priority cases can be escalated after ' + minDays + ' days open or once the resolution target is missed. ' +
                'It becomes eligible on ' + SIQ_Format.dayTime(eligibleFrom) + '.';
        }
        return d;
    }

    /** Deterministic next-step statement by status (no invented resolution dates). */
    public static String nextStep(Case c) {
        if (c.IsClosed) {
            return 'The case is closed. If the issue continues, a new case can be opened.';
        }
        switch on c.Status {
            when 'New' {
                return 'The case is waiting for assignment and first review by the support team.';
            }
            when 'Escalated' {
                return 'The case is with the Tier 2 escalation team for priority review. No resolution date has been committed yet.';
            }
            when else {
                return 'The assigned team is working on the case. No resolution date has been committed yet.';
            }
        }
    }
}
