public with sharing class LeaveDashboardController {
    static AuraHandledException fail(String msg) {
        AuraHandledException e = new AuraHandledException(msg);
        e.setMessage(msg);
        return e;
    }

    static Employee__c me() {
        List<Employee__c> l = [SELECT Id, Name, Employee_ID__c, Email__c, Department__c, Designation__c, Joining_Date__c,
                               Employee_Status__c, Manager__r.Name FROM Employee__c
                               WHERE Salesforce_User__c = :UserInfo.getUserId() WITH USER_MODE LIMIT 1];
        if (l.isEmpty()) throw fail('No employee record is linked to your user. Contact HR.');
        return l[0];
    }

    // Everything the Employee Leave Dashboard shows, in one call
    @AuraEnabled
    public static Map<String, Object> getDashboard() {
        Employee__c e = me();
        String yr = String.valueOf(Date.today().year());
        return new Map<String, Object>{
            'employee' => e,
            'balances' => [SELECT Id, Leave_Type__r.Name, Opening_Balance__c, Credited_Leave__c, Consumed_Leave__c, Available_Balance__c
                           FROM Leave_Balance__c WHERE Employee__c = :e.Id AND Leave_Year__c = :yr WITH USER_MODE ORDER BY Leave_Type__r.Name],
            'applications' => [SELECT Id, Leave_Application_Number__c, Leave_Type__r.Name, Start_Date__c, End_Date__c, Leave_Duration__c,
                               Leave_Duration_Type__c, Status__c, Manager_Comments__c, Approval_Date__c FROM Leave_Application__c
                               WHERE Employee__c = :e.Id WITH USER_MODE ORDER BY Start_Date__c DESC LIMIT 200],
            'holidays' => [SELECT Id, Name, Holiday_Date__c, Holiday_L__c FROM Holiday__c
                           WHERE Active_Inactive__c = true AND Holiday_Date__c >= TODAY WITH USER_MODE ORDER BY Holiday_Date__c LIMIT 10]
        };
    }

    @AuraEnabled(cacheable=true)
    public static List<Leave_Type__c> getLeaveTypes() {
        return [SELECT Id, Name, Is_Paid__c FROM Leave_Type__c WHERE Active_Inactive__c = true WITH USER_MODE ORDER BY Name];
    }

    // Live preview for the form: duration, balance and days already reserved by pending requests
    @AuraEnabled
    public static Map<String, Object> previewLeave(Id typeId, Date startDate, Date endDate, String durationType) {
        Employee__c e = me();
        Map<String, Object> r = new Map<String, Object>{ 'duration' => 0, 'pending' => 0 };
        if (startDate != null && endDate != null && endDate >= startDate && startDate.daysBetween(endDate) <= 366) {
            Set<Date> hol = LeaveApplicationService.loadHolidays(startDate, endDate);
            Decimal days = 0;
            for (Date d = startDate; d <= endDate; d = d.addDays(1)) {
                if (!LeaveApplicationService.isWeekend(d) && !hol.contains(d)) days++;
            }
                        r.put('duration', durationType == LeaveApplicationService.HALF_DAY ? days * 0.5 : days); // half day = 0.5 per working day
        }
        if (typeId != null && startDate != null) {
            String yr = String.valueOf(startDate.year());
            List<Leave_Balance__c> b = [SELECT Available_Balance__c FROM Leave_Balance__c
                                        WHERE Employee__c = :e.Id AND Leave_Type__c = :typeId AND Leave_Year__c = :yr WITH USER_MODE LIMIT 1];
            AggregateResult[] p = [SELECT SUM(Leave_Duration__c) d FROM Leave_Application__c
                                   WHERE Employee__c = :e.Id AND Leave_Type__c = :typeId AND Status__c = :LeaveApplicationService.PENDING
                                   AND CALENDAR_YEAR(Start_Date__c) = :startDate.year() WITH USER_MODE];
            Decimal pending = (Decimal) p[0].get('d');
            r.put('available', b.isEmpty() ? null : b[0].Available_Balance__c);
            r.put('pending', pending == null ? 0 : pending);
        }
        return r;
    }

    // Creates the request (trigger validates and auto-submits) and links uploaded files
        // Creates the request (trigger validates and auto-submits) and links uploaded files
    @AuraEnabled
    public static Id submitLeave(Id typeId, Date startDate, Date endDate, String durationType, String reason, List<Id> documentIds) {
        Employee__c e = me();
        // Status is left empty so its picklist default (Draft) applies, as in Week 2
        Leave_Application__c a = new Leave_Application__c(Employee__c = e.Id, Leave_Type__c = typeId, Start_Date__c = startDate,
            End_Date__c = endDate, Leave_Duration_Type__c = durationType, Reason_For_Leave__c = reason);
        Savepoint sp = Database.setSavepoint();
        try {
            insert as user a;
            if (documentIds != null && !documentIds.isEmpty()) {
                List<ContentDocumentLink> links = new List<ContentDocumentLink>();
                for (Id docId : documentIds) {
                    links.add(new ContentDocumentLink(ContentDocumentId = docId, LinkedEntityId = a.Id, ShareType = 'I'));
                }
                insert links;
            }
        } catch (DmlException ex) {
            Database.rollback(sp);
            throw fail(ex.getDmlMessage(0));
        }
        return a.Id;
    }
}