/** Agent action: GetBillingHistory — recent invoices with every component, newest first. */
public with sharing class SIQ_GetBillingHistoryAction {
    public class Request {
        @InvocableVariable(label='Number of Invoices' description='How many recent invoices to return (default 6, max 24).') public Integer numberOfInvoices;
        @InvocableVariable(label='Verification Token') public String verificationToken;
        @InvocableVariable(label='Messaging Session Id') public String messagingSessionId;
    }

    public class Response {
        @InvocableVariable public Boolean success;
        @InvocableVariable public String statusCode;
        @InvocableVariable public String message;
        @InvocableVariable public String invoices;
        @InvocableVariable public String latestInvoiceNumber;
        @InvocableVariable public Decimal latestTotal;
    }

    @InvocableMethod(label='SIQ Get Billing History' description='Returns the verified customer recent invoices (base, additional licenses, discounts, taxes, total, payment status).' category='ServiceIQ')
    public static List<Response> run(List<Request> requests) {
        List<Response> out = new List<Response>();
        for (Request req : requests) {
            Response res = new Response();
            res.success = false;
            SIQ_Models.CustomerContext ctx;
            try {
                ctx = SIQ_ActionSupport.resolve(req.verificationToken, req.messagingSessionId);
                Integer n = (req.numberOfInvoices == null || req.numberOfInvoices < 1) ? 6 : Math.min(req.numberOfInvoices, 24);
                List<SIQ_Models.Invoice> invoices = new SIQ_AccountService().invoices(ctx, n);
                List<String> lines = new List<String>();
                for (SIQ_Models.Invoice i : invoices) {
                    lines.add(SIQ_AccountService.describeInvoice(i));
                }
                res.success = !invoices.isEmpty();
                res.statusCode = invoices.isEmpty() ? 'NO_DATA' : 'FOUND';
                res.invoices = String.join(lines, ' | ');
                if (!invoices.isEmpty()) {
                    res.latestInvoiceNumber = invoices[0].invoiceNumber;
                    res.latestTotal = invoices[0].total;
                }
                res.message = invoices.isEmpty() ? 'No invoices were found on this account.' : 'Newest first: ' + res.invoices;
                SIQ_ActionSupport.audit('GetBillingHistory', res.statusCode, ctx, null, req.messagingSessionId);
            } catch (Exception e) {
                SIQ_ActionSupport.Outcome o = SIQ_ActionSupport.fail('GetBillingHistory', e, ctx, req.messagingSessionId);
                res.statusCode = o.statusCode;
                res.message = o.message;
            }
            out.add(res);
        }
        return out;
    }
}