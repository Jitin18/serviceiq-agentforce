/**
 * Account Intelligence business logic: profile, subscriptions, billing history, activity and the
 * deterministic billing-variance explanation. All money arithmetic happens here, never in the LLM.
 */
public with sharing class SIQ_AccountService {

    public class VarianceResult {
        public String statusCode;
        public String message;
        public String currentInvoice;
        public String previousInvoice;
        public String currentPeriod;
        public String previousPeriod;
        public Decimal currentTotal;
        public Decimal previousTotal;
        public Decimal totalChange;
        public Decimal baseChange;
        public Decimal additionalLicenseChange;
        public Decimal discountChange;
        public Decimal taxChange;
        public Integer previousLicenses;
        public Integer currentLicenses;
        public Boolean reconciled;
        public Boolean licenseChargeMatchesPlanPrice;
        public String drivers;
        public String supportingActivity;
        public String explanation;
    }

    private SIQ_CustomerDataProvider provider;

    public SIQ_AccountService() {
        this(SIQ_Config.dataProvider());
    }

    public SIQ_AccountService(SIQ_CustomerDataProvider provider) {
        this.provider = provider;
    }

    public SIQ_Models.CustomerProfile profile(SIQ_Models.CustomerContext ctx) {
        return provider.getProfile(ctx);
    }

    public List<SIQ_Models.Subscription> subscriptions(SIQ_Models.CustomerContext ctx) {
        return provider.getSubscriptions(ctx.accountId);
    }

    public List<SIQ_Models.Invoice> invoices(SIQ_Models.CustomerContext ctx, Integer maxRecords) {
        return provider.getInvoices(ctx.accountId, maxRecords);
    }

    public List<SIQ_Models.Activity> activities(SIQ_Models.CustomerContext ctx, Integer days) {
        Integer window = (days == null || days < 1 || days > 365) ? 90 : days;
        return provider.getActivities(ctx.accountId, Date.today().addDays(-window), Date.today());
    }

    public static String describeSubscription(SIQ_Models.Subscription s) {
        SIQ_Product_Plan__mdt plan = SIQ_Config.plan(s.plan);
        String included = plan == null ? '' : ' (' + plan.Included_Licenses__c.intValue() + ' included, additional licenses ' +
            SIQ_Format.money(plan.Additional_License_Price__c) + '/month each)';
        return s.subscriptionNumber + ': ' + s.plan + ', ' + s.status + ', ' + s.licenses + ' licenses' + included +
            ', monthly price ' + SIQ_Format.money(s.monthlyPrice) + ', contract ' + SIQ_Format.day(s.contractStart) +
            ' to ' + SIQ_Format.day(s.contractEnd) + (s.customTerms == true ? ', negotiated custom terms' : '');
    }

    public static String describeInvoice(SIQ_Models.Invoice i) {
        return i.invoiceNumber + ' (' + SIQ_Format.day(i.periodStart) + ' to ' + SIQ_Format.day(i.periodEnd) +
            ', issued ' + SIQ_Format.day(i.billingDate) + '): total ' + SIQ_Format.money(i.total) +
            ' = base ' + SIQ_Format.money(i.base) + ' + additional licenses ' + SIQ_Format.money(i.additionalLicenses) +
            ' - discounts ' + SIQ_Format.money(i.discounts) + ' + taxes ' + SIQ_Format.money(i.taxes) +
            (i.licensesBilled == null ? '' : '; ' + i.licensesBilled + ' licenses billed') + '; payment ' + i.paymentStatus;
    }

    public static String describeActivity(SIQ_Models.Activity a) {
        String change = String.isBlank(a.previousValue) && String.isBlank(a.newValue) ? '' :
            ' (' + (a.previousValue == null ? '-' : a.previousValue) + ' -> ' + (a.newValue == null ? '-' : a.newValue) + ')';
        return SIQ_Format.day(a.activityDate) + ' ' + a.activityType + ': ' + a.description + change;
    }

    /**
     * Compares an invoice with the previous invoice of the same subscription and explains every component
     * change with supporting account activity. invoiceNumber blank = the latest invoice.
     */
    public VarianceResult explainVariance(SIQ_Models.CustomerContext ctx, String invoiceNumber) {
        VarianceResult r = new VarianceResult();
        List<SIQ_Models.Invoice> all = provider.getInvoices(ctx.accountId, 24);
        SIQ_Models.Invoice current = null;
        SIQ_Models.Invoice previous = null;
        for (Integer i = 0; i < all.size(); i++) {
            Boolean isTarget = String.isBlank(invoiceNumber) ? current == null
                : all[i].invoiceNumber.equalsIgnoreCase(invoiceNumber.trim());
            if (current == null && isTarget) {
                current = all[i];
                for (Integer j = i + 1; j < all.size(); j++) {
                    if (all[j].subscriptionId == current.subscriptionId) {
                        previous = all[j];
                        break;
                    }
                }
            }
        }
        if (current == null) {
            r.statusCode = String.isBlank(invoiceNumber) ? 'NO_DATA' : 'NOT_FOUND';
            r.message = String.isBlank(invoiceNumber) ? 'No invoices were found on this account.'
                : 'Invoice ' + invoiceNumber + ' was not found on this account.';
            return r;
        }
        if (previous == null) {
            r.statusCode = 'INSUFFICIENT_HISTORY';
            r.message = 'Invoice ' + current.invoiceNumber + ' is the first invoice for this subscription, so there is no earlier bill to compare.';
            return r;
        }

        r.currentInvoice = current.invoiceNumber;
        r.previousInvoice = previous.invoiceNumber;
        r.currentPeriod = SIQ_Format.month(current.periodStart);
        r.previousPeriod = SIQ_Format.month(previous.periodStart);
        r.currentTotal = current.total;
        r.previousTotal = previous.total;
        r.totalChange = current.total - previous.total;
        r.baseChange = current.base - previous.base;
        r.additionalLicenseChange = current.additionalLicenses - previous.additionalLicenses;
        r.discountChange = current.discounts - previous.discounts;
        r.taxChange = current.taxes - previous.taxes;
        r.previousLicenses = previous.licensesBilled;
        r.currentLicenses = current.licensesBilled;
        // Reconciliation: component changes must add up exactly to the total change.
        r.reconciled = (r.baseChange + r.additionalLicenseChange - r.discountChange + r.taxChange) == r.totalChange;

        List<String> drivers = new List<String>();
        addDriver(drivers, 'Base subscription', r.baseChange, previous.base, current.base);
        addDriver(drivers, 'Additional license charges', r.additionalLicenseChange, previous.additionalLicenses, current.additionalLicenses);
        if (r.discountChange != 0) {
            // A larger discount lowers the bill, so the effect on the total is the negative of the change.
            drivers.add('Discounts ' + SIQ_Format.money(previous.discounts) + ' -> ' + SIQ_Format.money(current.discounts) +
                ' (effect on total ' + SIQ_Format.signedMoney(-r.discountChange) + ')');
        }
        addDriver(drivers, 'Taxes', r.taxChange, previous.taxes, current.taxes);
        r.drivers = drivers.isEmpty() ? 'No component changed.' : String.join(drivers, '; ');

        // Check the license charge change against the plan's per-license price.
        r.licenseChargeMatchesPlanPrice = null;
        SIQ_Models.Subscription sub = findSubscription(ctx, current.subscriptionId);
        if (sub != null && r.previousLicenses != null && r.currentLicenses != null) {
            SIQ_Product_Plan__mdt plan = SIQ_Config.plan(sub.plan);
            if (plan != null) {
                Decimal expected = (r.currentLicenses - r.previousLicenses) * plan.Additional_License_Price__c;
                r.licenseChargeMatchesPlanPrice = expected == r.additionalLicenseChange;
            }
        }

        // Supporting activity: events after the previous invoice was issued, up to the current invoice date.
        List<String> evidence = new List<String>();
        for (SIQ_Models.Activity a : provider.getActivities(ctx.accountId, previous.billingDate.addDays(1), current.billingDate)) {
            if (a.subscriptionId == null || a.subscriptionId == current.subscriptionId) {
                evidence.add(describeActivity(a));
            }
        }
        r.supportingActivity = evidence.isEmpty() ? 'No account activity was recorded between the two invoices.' : String.join(evidence, ' | ');

        String direction = r.totalChange > 0 ? 'increased' : (r.totalChange < 0 ? 'decreased' : 'did not change');
        r.explanation = 'Your bill ' + direction + (r.totalChange == 0 ? '' : ' by ' + SIQ_Format.money(r.totalChange.abs())) +
            ': ' + r.currentInvoice + ' (' + r.currentPeriod + ') is ' + SIQ_Format.money(r.currentTotal) + ' versus ' +
            r.previousInvoice + ' (' + r.previousPeriod + ') at ' + SIQ_Format.money(r.previousTotal) + '. What changed: ' + r.drivers +
            (r.previousLicenses != null && r.currentLicenses != null && r.previousLicenses != r.currentLicenses
                ? '. Licenses billed went from ' + r.previousLicenses + ' to ' + r.currentLicenses : '') +
            '. Related account activity: ' + r.supportingActivity;
        if (r.reconciled != true) {
            r.explanation += ' NOTE: the invoice components do not reconcile to the total; a billing specialist should review.';
        }
        r.statusCode = r.reconciled == true ? 'EXPLAINED' : 'NEEDS_REVIEW';
        r.message = r.explanation;
        return r;
    }

    private void addDriver(List<String> drivers, String label, Decimal change, Decimal before, Decimal after) {
        if (change != 0) {
            drivers.add(label + ' ' + SIQ_Format.money(before) + ' -> ' + SIQ_Format.money(after) + ' (' + SIQ_Format.signedMoney(change) + ')');
        }
    }

    private SIQ_Models.Subscription findSubscription(SIQ_Models.CustomerContext ctx, Id subscriptionId) {
        for (SIQ_Models.Subscription s : provider.getSubscriptions(ctx.accountId)) {
            if (s.id == subscriptionId) {
                return s;
            }
        }
        return null;
    }
}
