public without sharing class LeaveBalanceService {
    // Deduct when a request becomes Approved; give days back when approved leave is Cancelled
    public static void processChanges(List<Leave_Application__c> apps, Map<Id, Leave_Application__c> oldMap) {
        List<Leave_Application__c> deduct = new List<Leave_Application__c>();
        List<Leave_Application__c> restore = new List<Leave_Application__c>();
        for (Leave_Application__c a : apps) {
            String o = oldMap.get(a.Id).Status__c;
            if (a.Status__c == o) continue;
            if (a.Status__c == LeaveApplicationService.APPROVED) deduct.add(a);
            else if (o == LeaveApplicationService.APPROVED && a.Status__c == LeaveApplicationService.CANCELLED) restore.add(a);
        }
        if (!deduct.isEmpty()) adjust(deduct, 1);
        if (!restore.isEmpty()) adjust(restore, -1);
    }

    static void adjust(List<Leave_Application__c> apps, Integer sign) {
        Set<Id> empIds = new Set<Id>();
        Set<Id> typeIds = new Set<Id>();
        Set<String> years = new Set<String>();
        for (Leave_Application__c a : apps) {
            empIds.add(a.Employee__c);
            typeIds.add(a.Leave_Type__c);
            years.add(String.valueOf(a.Start_Date__c.year()));
        }
        Map<Id, Leave_Type__c> types = new Map<Id, Leave_Type__c>([SELECT Id, Is_Paid__c FROM Leave_Type__c WHERE Id IN :typeIds]);
        Map<String, Leave_Balance__c> bal = new Map<String, Leave_Balance__c>();
        // FOR UPDATE locks these rows so two approvals cannot overwrite each other
        for (Leave_Balance__c b : [SELECT Id, Employee__c, Leave_Type__c, Leave_Year__c, Consumed_Leave__c, Available_Balance__c
                                   FROM Leave_Balance__c
                                   WHERE Employee__c IN :empIds AND Leave_Type__c IN :typeIds AND Leave_Year__c IN :years
                                   FOR UPDATE]) {
            bal.put(LeaveApplicationService.key(b.Employee__c, b.Leave_Type__c, b.Leave_Year__c), b);
        }
        Map<Id, Decimal> left = new Map<Id, Decimal>();
        for (Leave_Balance__c b : bal.values()) left.put(b.Id, b.Available_Balance__c == null ? 0 : b.Available_Balance__c);

        Map<Id, Leave_Balance__c> changed = new Map<Id, Leave_Balance__c>();
        for (Leave_Application__c a : apps) {
            Leave_Type__c t = types.get(a.Leave_Type__c);
            if (t == null || t.Is_Paid__c != true || a.Leave_Duration__c == null) continue; // unpaid leave has no balance
            Leave_Balance__c b = bal.get(LeaveApplicationService.key(a.Employee__c, a.Leave_Type__c, String.valueOf(a.Start_Date__c.year())));
            if (b == null) {
                a.addError('No leave balance record found for this employee, leave type and year.');
                continue;
            }
            Decimal days = a.Leave_Duration__c * sign;
            if (sign > 0 && days > left.get(b.Id)) {
                a.addError('Cannot approve: only ' + left.get(b.Id) + ' day(s) are left in the balance.');
                continue;
            }
            Decimal consumed = (b.Consumed_Leave__c == null ? 0 : b.Consumed_Leave__c) + days;
            b.Consumed_Leave__c = consumed < 0 ? 0 : consumed;
            left.put(b.Id, left.get(b.Id) - days);
            changed.put(b.Id, new Leave_Balance__c(Id = b.Id, Consumed_Leave__c = b.Consumed_Leave__c)); // update only the changed field
        }
        if (!changed.isEmpty()) update changed.values();
    }
}