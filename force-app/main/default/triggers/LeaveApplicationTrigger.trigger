trigger LeaveApplicationTrigger on Leave_Application__c (before insert, before update, after insert, after update) {
    LeaveApplicationTriggerHandler.run();
}