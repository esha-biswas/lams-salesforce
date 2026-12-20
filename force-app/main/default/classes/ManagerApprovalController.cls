public with sharing class ManagerApprovalController {
    static AuraHandledException fail(String msg) {
        AuraHandledException e = new AuraHandledException(msg);
        e.setMessage(msg);
        return e;
    }

    // Pending requests routed to the logged-in manager
    @AuraEnabled
    public static List<Leave_Application__c> getPendingRequests() {
        return [SELECT Id, Leave_Application_Number__c, Employee__c, Employee__r.Name, Leave_Type__c, Leave_Type__r.Name,
                Start_Date__c, End_Date__c, Leave_Duration__c, Leave_Duration_Type__c, Reason_For_Leave__c, CreatedDate
                FROM Leave_Application__c
                WHERE Manager_User__c = :UserInfo.getUserId() AND Status__c = :LeaveApplicationService.PENDING
                WITH USER_MODE ORDER BY CreatedDate];
    }

    // Team leave that overlaps the calendar month on screen
    @AuraEnabled
    public static List<Leave_Application__c> getTeamLeaves(Date fromDate, Date toDate) {
        if (fromDate == null || toDate == null) throw fail('A date range is required.');
        return [SELECT Id, Employee__r.Name, Leave_Type__r.Name, Start_Date__c, End_Date__c, Status__c, Leave_Duration_Type__c
                FROM Leave_Application__c
                WHERE Manager_User__c = :UserInfo.getUserId()
                AND Status__c IN (:LeaveApplicationService.PENDING, :LeaveApplicationService.APPROVED)
                AND Start_Date__c <= :toDate AND End_Date__c >= :fromDate
                WITH USER_MODE ORDER BY Start_Date__c];
    }

    @AuraEnabled
    public static void decide(Id appId, Boolean approve, String comments) {
        if (appId == null || approve == null) throw fail('Choose a request and an action.');
        if (!approve && String.isBlank(comments)) throw fail('Rejection comments are mandatory.');
        // Only the assigned approver may act
        List<ProcessInstanceWorkitem> w = [SELECT Id FROM ProcessInstanceWorkitem
                                           WHERE ProcessInstance.TargetObjectId = :appId AND ActorId = :UserInfo.getUserId() LIMIT 1];
        if (w.isEmpty()) throw fail('This request is not waiting for your approval.');
        Savepoint sp = Database.setSavepoint();
        try {
            if (String.isNotBlank(comments)) update as user new Leave_Application__c(Id = appId, Manager_Comments__c = comments);
            Approval.ProcessWorkitemRequest req = new Approval.ProcessWorkitemRequest();
            req.setWorkitemId(w[0].Id);
            req.setAction(approve ? 'Approve' : 'Reject');
            req.setComments(comments);
            Approval.process(req);
        } catch (Exception ex) {
            Database.rollback(sp);
            throw fail(ex instanceof DmlException ? ((DmlException) ex).getDmlMessage(0) : ex.getMessage());
        }
    }
}