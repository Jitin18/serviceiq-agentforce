/**
 * Agent action: ExplainBillingVariance — deterministic comparison of an invoice with the previous one,
 * component by component, with supporting account activity. The model only phrases the result.
 */
public with sharing class SIQ_ExplainBillingVarianceAction {
    public class Request {
        @InvocableVariable(label='Invoice Number' description='Invoice to explain, if the customer named one. Blank = latest invoice.') public String invoiceNumber;
        @InvocableVariable(label='Verification Token') public String verificationToken;
        @InvocableVariable(label='Messaging Session Id') public String messagingSessionId;
    }

    public class Response {
        @InvocableVariable public Boolean success;
        @InvocableVariable public String statusCode;
        @InvocableVariable public String message;
        @InvocableVariable public String explanation;
        @InvocableVariable public String currentInvoice;
        @InvocableVariable public String previousInvoice;
        @InvocableVariable public String currentTotal;
        @InvocableVariable public String previousTotal;
        @InvocableVariable public String totalChange;
        @InvocableVariable public Decimal totalChangeAmount;
        @InvocableVariable public String drivers;
        @InvocableVariable public String supportingActivity;
        @InvocableVariable public Boolean reconciled;
    }

    @InvocableMethod(label='SIQ Explain Billing Variance' description='Compares the latest (or named) invoice with the previous invoice, calculates every component change exactly and lists the account activity that explains it.' category='ServiceIQ')
    public static List<Response> run(List<Request> requests) {
        List<Response> out = new List<Response>();
        for (Request req : requests) {
            Response res = new Response();
            res.success = false;
            SIQ_Models.CustomerContext ctx;
            try {
                ctx = SIQ_ActionSupport.resolve(req.verificationToken, req.messagingSessionId);
                SIQ_AccountService.VarianceResult v = new SIQ_AccountService().explainVariance(ctx, req.invoiceNumber);
                res.statusCode = v.statusCode;
                res.message = v.message;
                res.success = v.statusCode == 'EXPLAINED' || v.statusCode == 'NEEDS_REVIEW';
                if (res.success) {
                    res.explanation = v.explanation;
                    res.currentInvoice = v.currentInvoice;
                    res.previousInvoice = v.previousInvoice;
                    res.currentTotal = SIQ_Format.money(v.currentTotal);
                    res.previousTotal = SIQ_Format.money(v.previousTotal);
                    res.totalChange = SIQ_Format.signedMoney(v.totalChange);
                    res.totalChangeAmount = v.totalChange;
                    res.drivers = v.drivers;
                    res.supportingActivity = v.supportingActivity;
                    res.reconciled = v.reconciled;
                }
                SIQ_ActionSupport.audit('ExplainBillingVariance', res.statusCode, ctx, null, req.messagingSessionId);
            } catch (Exception e) {
                SIQ_ActionSupport.Outcome o = SIQ_ActionSupport.fail('ExplainBillingVariance', e, ctx, req.messagingSessionId);
                res.statusCode = o.statusCode;
                res.message = o.message;
            }
            out.add(res);
        }
        return out;
    }
}