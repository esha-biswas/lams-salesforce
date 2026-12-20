// No logic here; the handler decides what runs
trigger AttendanceTrigger on Attendance__c (before insert, before update) {
    AttendanceTriggerHandler.run();
}