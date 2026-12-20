public with sharing class AttendanceTriggerHandler {
    public static void run() {
        // Before insert and before update share the same rules
        if (Trigger.isBefore) {
            AttendanceService.beforeSave((List<Attendance__c>) Trigger.new, (Map<Id, Attendance__c>) Trigger.oldMap);
        }
    }
}