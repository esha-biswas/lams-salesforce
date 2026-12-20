public with sharing class LeaveApplicationTriggerHandler {
    public static void run() {
        List<Leave_Application__c> newList = (List<Leave_Application__c>) Trigger.new;
        Map<Id, Leave_Application__c> oldMap = (Map<Id, Leave_Application__c>) Trigger.oldMap;
        if (Trigger.isBefore && Trigger.isInsert) {
            LeaveApplicationService.setManager(newList);
            LeaveApplicationService.setDuration(newList);
            LeaveApplicationService.validate(newList, null);
        } else if (Trigger.isBefore && Trigger.isUpdate) {
            LeaveApplicationService.checkTransitions(newList, oldMap);
            List<Leave_Application__c> changed = new List<Leave_Application__c>();
            for (Leave_Application__c a : newList) {
                if (LeaveApplicationService.hasKeyChange(a, oldMap.get(a.Id))) changed.add(a);
            }
            if (!changed.isEmpty()) LeaveApplicationService.setDuration(changed);
            LeaveApplicationService.validate(newList, oldMap);
            LeaveApplicationService.stampApprovalDate(newList, oldMap);
        } else if (Trigger.isAfter && Trigger.isInsert) {
            LeaveApplicationService.submitForApproval(newList);
        } else if (Trigger.isAfter && Trigger.isUpdate) {
            LeaveBalanceService.processChanges(newList, oldMap);
        }
    }
}