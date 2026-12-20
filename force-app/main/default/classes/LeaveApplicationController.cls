public with sharing class LeaveApplicationController {
    public class BalanceInfo {
        @AuraEnabled public String leaveType;
        @AuraEnabled public Decimal opening;
        @AuraEnabled public Decimal credited;
        @AuraEnabled public Decimal consumed;
        @AuraEnabled public Decimal available;
    }

    // Makes the real message show in the screen instead of 'Script-thrown exception'
    static AuraHandledException fail(String msg) {
        AuraHandledException e = new AuraHandledException(msg);
        e.setMessage(msg);
        return e;
    }

    static Employee__c me() {
        List<Employee__c> l = [SELECT Id FROM Employee__c WHERE Salesforce_User__c = :UserInfo.getUserId() WITH USER_MODE LIMIT 1];
        if (l.isEmpty()) throw fail('No employee record is linked to your user. Contact HR.');
        return l[0];
    }

    @AuraEnabled(cacheable=true)
    public static List<Leave_Type__c> getLeaveTypes() {
        return [SELECT Id, Name, Is_Paid__c FROM Leave_Type__c WHERE Active_Inactive__c = true WITH USER_MODE ORDER BY Name];
    }

    @AuraEnabled(cacheable=true)
    public static List<BalanceInfo> getMyBalances(String year) {
        String yr = String.isBlank(year) ? String.valueOf(Date.today().year()) : year;
        Id empId = me().Id;
        List<BalanceInfo> out = new List<BalanceInfo>();
        for (Leave_Balance__c b : [SELECT Leave_Type__r.Name, Opening_Balance__c, Credited_Leave__c, Consumed_Leave__c, Available_Balance__c
                                   FROM Leave_Balance__c WHERE Employee__c = :empId AND Leave_Year__c = :yr
                                   WITH USER_MODE ORDER BY Leave_Type__r.Name]) {
            BalanceInfo i = new BalanceInfo();
            i.leaveType = b.Leave_Type__r.Name;
            i.opening = b.Opening_Balance__c;
            i.credited = b.Credited_Leave__c;
            i.consumed = b.Consumed_Leave__c;
            i.available = b.Available_Balance__c;
            out.add(i);
        }
        return out;
    }

    // Shows the duration on screen before the employee submits
    @AuraEnabled(cacheable=true)
    public static Decimal previewDuration(Date startDate, Date endDate, String durationType) {
        if (startDate == null || endDate == null) return 0;
        if (endDate < startDate) throw fail('End Date cannot be earlier than Start Date.');
        if (startDate.daysBetween(endDate) > 366) throw fail('Leave cannot be longer than one year.');
        return LeaveApplicationService.calculateDuration(startDate, endDate, durationType, LeaveApplicationService.loadHolidays(startDate, endDate));
    }

    @AuraEnabled
    public static Id submitLeave(Id leaveTypeId, Date startDate, Date endDate, String durationType, String reason) {
        Id empId = me().Id;
        try {
            Leave_Application__c a = new Leave_Application__c(Employee__c = empId, Leave_Type__c = leaveTypeId,
                Start_Date__c = startDate, End_Date__c = endDate, Leave_Duration_Type__c = durationType, Reason_For_Leave__c = reason);
            insert as user a;
            return a.Id;
        } catch (DmlException e) {
            throw fail(e.getDmlMessage(0));
        }
    }

    @AuraEnabled
    public static void cancelLeave(Id applicationId) {
        try {
            Leave_Application__c a = new Leave_Application__c(Id = applicationId, Status__c = LeaveApplicationService.CANCELLED);
            update as user a;
        } catch (DmlException e) {
            throw fail(e.getDmlMessage(0));
        }
    }

    // Manager approves or rejects; a rejection needs a reason
    @AuraEnabled
    public static void decide(Id applicationId, String action, String comments) {
        if (action != 'Approve' && action != 'Reject') throw fail('Action must be Approve or Reject.');
        if (action == 'Reject' && String.isBlank(comments)) throw fail('Please enter a reason for rejection.');
        List<ProcessInstanceWorkitem> items = [SELECT Id FROM ProcessInstanceWorkitem
            WHERE ProcessInstance.TargetObjectId = :applicationId AND ActorId = :UserInfo.getUserId() LIMIT 1];
        if (items.isEmpty()) throw fail('This request is not waiting for your approval.');
        try {
            Leave_Application__c a = new Leave_Application__c(Id = applicationId, Manager_Comments__c = comments);
            update as user a;
            Approval.ProcessWorkitemRequest r = new Approval.ProcessWorkitemRequest();
            r.setWorkitemId(items[0].Id);
            r.setAction(action);
            r.setComments(comments);
            Approval.process(r);
        } catch (DmlException e) {
            throw fail(e.getDmlMessage(0));
        }
    }
}