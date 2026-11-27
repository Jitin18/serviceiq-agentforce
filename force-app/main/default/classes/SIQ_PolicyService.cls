/**
 * Product & Policy Intelligence deterministic rules: which policy version applies, license-reduction
 * eligibility and fees, and plan price comparison. Policy TEXT is retrieved by RAG (Data Library);
 * policy DECISIONS are made here from effective-dated custom metadata, so the model cannot talk a
 * customer into (or out of) a fee.
 */
public with sharing class SIQ_PolicyService {
    public static final String LICENSE_REDUCTION = 'LICENSE_REDUCTION';

    public class EligibilityResult {
        public String statusCode;
        public String message;
        public String subscriptionNumber;
        public String plan;
        public Integer additionalLicenses;
        public Integer licensesToRemove;
        public Date activationDate;
        public Integer daysSinceActivation;
        public Date penaltyFreeUntil;
        public Decimal fee;
        public Decimal monthlySavings;
        public String policyReference;
        public String policyNote;
    }

    public class ComparisonResult {
        public String statusCode;
        public String message;
        public String comparison;
    }

    private SIQ_CustomerDataProvider provider;

    public SIQ_PolicyService() {
        this(SIQ_Config.dataProvider());
    }

    public SIQ_PolicyService(SIQ_CustomerDataProvider provider) {
        this.provider = provider;
    }

    public static String describeRule(SIQ_Policy_Rule__mdt r, Date today) {
        Boolean current = r.Effective_From__c <= today && (r.Effective_To__c == null || r.Effective_To__c >= today);
        String state = current ? 'CURRENT' : (r.Effective_From__c > today ? 'FUTURE' : 'SUPERSEDED');
        return r.Policy_Code__c + ' v' + r.Version__c + ' "' + r.Document_Title__c + '" [' + state + '], effective ' +
            SIQ_Format.day(r.Effective_From__c) + ' to ' + (r.Effective_To__c == null ? 'present' : SIQ_Format.day(r.Effective_To__c)) +
            ': licenses can be removed without penalty within ' + r.Penalty_Free_Window_Days__c.intValue() +
            ' days of activation; afterwards an early-reduction fee of ' + r.Early_Reduction_Fee_Percent__c +
            '% of the remaining-term charges for those licenses applies.';
    }

    /** All versions of a policy with their status relative to today. */
    public static String applicablePolicy(String ruleType) {
        List<String> lines = new List<String>();
        for (SIQ_Policy_Rule__mdt r : SIQ_Config.policyVersions(String.isBlank(ruleType) ? LICENSE_REDUCTION : ruleType)) {
            lines.add(describeRule(r, Date.today()));
        }
        return lines.isEmpty() ? '' : String.join(lines, ' | ') +
            ' | Rule: the version in effect on the date the licenses were activated governs the reduction.';
    }

    /**
     * Can the customer remove additional licenses without a penalty?
     * licensesToRemove null/0 = all additional (above-included) licenses.
     */
    public EligibilityResult checkLicenseReduction(SIQ_Models.CustomerContext ctx, Integer licensesToRemove) {
        EligibilityResult r = new EligibilityResult();
        SIQ_Models.Subscription sub = null;
        Integer activeCount = 0;
        for (SIQ_Models.Subscription s : provider.getSubscriptions(ctx.accountId)) {
            if (s.status == 'Active') {
                activeCount++;
                sub = s;
            }
        }
        if (sub == null) {
            r.statusCode = 'NOT_FOUND';
            r.message = 'There is no active subscription on this account.';
            return r;
        }
        if (activeCount > 1) {
            r.statusCode = 'NEEDS_REVIEW';
            r.message = 'The account has several active subscriptions, so a support specialist needs to confirm which licenses to remove.';
            return r;
        }
        r.subscriptionNumber = sub.subscriptionNumber;
        r.plan = sub.plan;
        SIQ_Product_Plan__mdt plan = SIQ_Config.plan(sub.plan);
        if (plan == null) {
            r.statusCode = 'NEEDS_REVIEW';
            r.message = 'The plan ' + sub.plan + ' is not in the standard catalog, so the standard policy cannot be applied automatically.';
            return r;
        }
        if (sub.customTerms == true) {
            r.statusCode = 'NEEDS_REVIEW';
            r.message = 'This subscription has negotiated custom contract terms that override the standard policy, so the answer must come from an account specialist.';
            return r;
        }
        r.additionalLicenses = Math.max(0, sub.licenses - plan.Included_Licenses__c.intValue());
        if (r.additionalLicenses == 0) {
            r.statusCode = 'NO_ADDITIONAL_LICENSES';
            r.message = 'The subscription only has the ' + plan.Included_Licenses__c.intValue() + ' licenses included in ' + sub.plan +
                '; included licenses cannot be removed separately (that would be a plan change).';
            return r;
        }
        r.licensesToRemove = (licensesToRemove == null || licensesToRemove <= 0) ? r.additionalLicenses : licensesToRemove;
        if (r.licensesToRemove > r.additionalLicenses) {
            r.statusCode = 'INVALID_INPUT';
            r.message = 'Only ' + r.additionalLicenses + ' additional licenses can be removed.';
            return r;
        }

        // Licenses removed are the most recently added ones (last in, first out).
        List<SIQ_Models.Activity> adds = new List<SIQ_Models.Activity>();
        for (SIQ_Models.Activity a : provider.getActivities(ctx.accountId, sub.contractStart == null ? Date.today().addYears(-3) : sub.contractStart, Date.today())) {
            if (a.activityType == 'License Added' && (a.subscriptionId == null || a.subscriptionId == sub.id)) {
                adds.add(a); // newest first
            }
        }
        if (adds.isEmpty()) {
            r.statusCode = 'NEEDS_REVIEW';
            r.message = 'The activation date of the additional licenses could not be determined, so eligibility needs a specialist review.';
            return r;
        }
        r.activationDate = adds[0].activityDate;
        return finishLicenseDecision(r, plan, sub);
    }

    private EligibilityResult finishLicenseDecision(EligibilityResult r, SIQ_Product_Plan__mdt plan, SIQ_Models.Subscription sub) {
        Date today = Date.today();
        SIQ_Policy_Rule__mdt rule = SIQ_Config.policyInEffect(LICENSE_REDUCTION, r.activationDate);
        if (rule == null) {
            r.statusCode = 'NEEDS_REVIEW';
            r.message = 'No license-reduction policy version was in effect on the activation date (' + SIQ_Format.day(r.activationDate) +
                '), so the case needs a specialist review.';
            return r;
        }
        SIQ_Policy_Rule__mdt currentRule = SIQ_Config.policyInEffect(LICENSE_REDUCTION, today);
        r.policyReference = rule.Policy_Code__c + ' v' + rule.Version__c + ' (' + rule.Document_Title__c + ')';
        r.policyNote = (currentRule != null && currentRule.Id != rule.Id)
            ? 'The governing version differs from the current version ' + currentRule.Policy_Code__c + ' v' + currentRule.Version__c + '.'
            : 'Older versions (if any) are superseded and do not apply.';
        Integer window = rule.Penalty_Free_Window_Days__c.intValue();
        r.daysSinceActivation = r.activationDate.daysBetween(today);
        r.penaltyFreeUntil = r.activationDate.addDays(window);
        r.monthlySavings = r.licensesToRemove * plan.Additional_License_Price__c;
        if (r.daysSinceActivation <= window) {
            r.fee = 0;
            r.statusCode = 'ELIGIBLE_NO_PENALTY';
            r.message = 'Yes. The ' + r.licensesToRemove + ' additional license(s) were activated on ' + SIQ_Format.day(r.activationDate) + ' (' +
                r.daysSinceActivation + ' days ago). Under ' + r.policyReference + ' they can be removed without penalty within ' + window +
                ' days of activation, that is until ' + SIQ_Format.day(r.penaltyFreeUntil) + '. Removing them lowers the monthly bill by ' +
                SIQ_Format.money(r.monthlySavings) + ' in total from the next billing period.';
            return r;
        }
        if (sub.contractEnd == null) {
            r.statusCode = 'NEEDS_REVIEW';
            r.message = 'The penalty-free window has passed and the contract end date is missing, so the fee cannot be calculated automatically.';
            return r;
        }
        Integer remainingMonths = Math.max(0, today.monthsBetween(sub.contractEnd));
        r.fee = (r.monthlySavings * remainingMonths * rule.Early_Reduction_Fee_Percent__c / 100).setScale(2, RoundingMode.HALF_UP);
        r.statusCode = 'PENALTY_APPLIES';
        r.message = 'The penalty-free window under ' + r.policyReference + ' (' + window + ' days from activation on ' +
            SIQ_Format.day(r.activationDate) + ') ended on ' + SIQ_Format.day(r.penaltyFreeUntil) + '. Removing ' + r.licensesToRemove +
            ' license(s) now incurs an early-reduction fee of ' + SIQ_Format.money(r.fee) + ' (' + rule.Early_Reduction_Fee_Percent__c +
            '% of ' + remainingMonths + ' remaining months x ' + SIQ_Format.money(r.monthlySavings) + '/month, the combined monthly price of the ' +
            r.licensesToRemove + ' licenses), and saves ' + SIQ_Format.money(r.monthlySavings) + '/month in total afterwards. Alternatively the licenses can be removed at renewal on ' +
            SIQ_Format.day(sub.contractEnd) + ' without a fee.';
        return r;
    }

    /** Monthly cost of each plan (or two named plans) for a given license count. */
    public static ComparisonResult comparePlans(String planA, String planB, Integer licenses, String currentPlan) {
        ComparisonResult r = new ComparisonResult();
        List<SIQ_Product_Plan__mdt> selected = new List<SIQ_Product_Plan__mdt>();
        for (String name : new List<String>{ planA, planB }) {
            if (String.isNotBlank(name)) {
                SIQ_Product_Plan__mdt p = SIQ_Config.plan(name);
                if (p == null) {
                    r.statusCode = 'NOT_FOUND';
                    r.message = 'There is no plan called "' + name + '". Plans: Starter, Business, Enterprise, Enterprise Plus.';
                    return r;
                }
                selected.add(p);
            }
        }
        if (selected.size() < 2) {
            selected = SIQ_Config.plans();
        }
        Integer seats = (licenses == null || licenses < 1) ? null : licenses;
        List<String> rows = new List<String>();
        for (SIQ_Product_Plan__mdt p : selected) {
            String cost = '';
            if (seats != null) {
                Integer extra = Math.max(0, seats - p.Included_Licenses__c.intValue());
                Decimal monthly = p.Monthly_Base_Price__c + extra * p.Additional_License_Price__c;
                cost = '; for ' + seats + ' licenses: ' + SIQ_Format.money(monthly) + '/month';
            }
            rows.add(p.Plan_Name__c + (p.Plan_Name__c == currentPlan ? ' (current plan)' : '') + ': base ' +
                SIQ_Format.money(p.Monthly_Base_Price__c) + '/month incl. ' + p.Included_Licenses__c.intValue() + ' licenses, extra licenses ' +
                SIQ_Format.money(p.Additional_License_Price__c) + ' each, support ' + p.Support_Tier__c + ', uptime SLA ' + p.Uptime_SLA__c +
                ', features: ' + p.Key_Features__c + cost);
        }
        r.statusCode = 'OK';
        r.comparison = String.join(rows, ' | ');
        r.message = 'Prices are list prices before tax and discounts (pricing source: plan catalog).';
        return r;
    }
}
