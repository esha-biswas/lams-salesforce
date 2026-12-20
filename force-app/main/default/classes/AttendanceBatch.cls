public without sharing class AttendanceBatch implements Database.Batchable<SObject>, Schedulable {
    Date runDate;
    Integer daysBack = 0; // for the scheduler: 0 = the day it fires, 1 = the day before
    @TestVisible static List<String> lastErrors = new List<String>(); // failed rows, shown by tests
    @TestVisible static Set<Id> testHalfLeave = new Set<Id>(); // lets tests simulate half-day leave

    public AttendanceBatch() { this(Date.today()); }
    public AttendanceBatch(Date d) { runDate = d == null ? Date.today() : d; }
    public AttendanceBatch(Integer daysBack) { this(Date.today()); this.daysBack = daysBack; }

    // Scheduler entry: process the day it fires, or the day before
    public void execute(SchedulableContext sc) {
        Database.executeBatch(new AttendanceBatch(Date.today().addDays(-daysBack)), 200);
    }

    public Database.QueryLocator start(Database.BatchableContext bc) {
        Date d = runDate; // plain local variables only in batch binds
        return Database.getQueryLocator([
            SELECT Id, Salesforce_User__c, Salesforce_User__r.IsActive FROM Employee__c
            WHERE Employee_Status__c = 'Active' AND (Joining_Date__c = null OR Joining_Date__c <= :d)
        ]);
    }

    public void execute(Database.BatchableContext bc, List<Employee__c> scope) {
        Set<Id> empIds = new Map<Id, Employee__c>(scope).keySet();
        Date d = runDate;
        String approved = LeaveApplicationService.APPROVED;
        Map<Id, Attendance__c> existing = new Map<Id, Attendance__c>();
        for (Attendance__c a : [SELECT Id, Employee__c, Submitted__c, Check_In_Time__c, Check_Out_Time__c FROM Attendance__c
                                WHERE Employee__c IN :empIds AND Attendance_Date__c = :d]) {
            existing.put(a.Employee__c, a);
        }
        Set<Id> onLeave = new Set<Id>(); // approved full-day leave
        Set<Id> halfLeave = new Set<Id>(testHalfLeave); // approved half-day leave
        for (Leave_Application__c l : [SELECT Employee__c, Leave_Duration_Type__c FROM Leave_Application__c
                                       WHERE Employee__c IN :empIds AND Status__c = :approved
                                       AND Start_Date__c <= :d AND End_Date__c >= :d]) {
            if (l.Leave_Duration_Type__c == AttendanceService.HALF_DAY) halfLeave.add(l.Employee__c);
            else onLeave.add(l.Employee__c);
        }
        Boolean holiday = !LeaveApplicationService.loadHolidays(runDate, runDate).isEmpty();
        Boolean weeklyOff = !AttendanceService.isWorkingDay(runDate);
        Boolean pastCutOff = runDate < Date.today()
            || (runDate == Date.today() && Datetime.now().hour() >= AttendanceService.settings().Cut_Off_Hour__c);

        List<Attendance__c> toInsert = new List<Attendance__c>();
        List<Attendance__c> toUpdate = new List<Attendance__c>();
        for (Employee__c e : scope) {
            Attendance__c a = existing.get(e.Id);
            if (a != null) {
                if (a.Submitted__c) continue; // never touch submitted records
                if (onLeave.contains(e.Id) && a.Check_In_Time__c == null) {
                    toUpdate.add(new Attendance__c(Id = a.Id, Attendance_Status__c = AttendanceService.ON_LEAVE, Submitted__c = true));
                } else if (a.Check_In_Time__c != null && a.Check_Out_Time__c == null && runDate < Date.today()) {
                    toUpdate.add(new Attendance__c(Id = a.Id, Needs_Review__c = true)); // forgot to check out
                }
                continue;
            }
            String status = holiday ? AttendanceService.HOLIDAY
                : weeklyOff ? AttendanceService.WEEKLY_OFF
                : onLeave.contains(e.Id) ? AttendanceService.ON_LEAVE
                : !pastCutOff ? null
                : halfLeave.contains(e.Id) && runDate == Date.today() ? null // may come in for the second half
                : AttendanceService.ABSENT;
            if (status == null) continue; // before cut-off: employee may still check in
            Boolean halfOnly = status == AttendanceService.ABSENT && halfLeave.contains(e.Id); // only half was approved leave
            Attendance__c n = new Attendance__c(Employee__c = e.Id, Attendance_Date__c = runDate, Attendance_Status__c = status,
                Submitted__c = true, Needs_Review__c = halfOnly,
                Remarks__c = halfOnly ? 'Half-day leave approved; absent for the other half' : 'Auto-created by the attendance job');
            if (e.Salesforce_User__c != null && e.Salesforce_User__r.IsActive) n.OwnerId = e.Salesforce_User__c; // employee can see it
            toInsert.add(n);
        }
        // allOrNone=false: one bad row never stops the rest; the unique key blocks duplicates on reruns
        for (Database.SaveResult r : Database.insert(toInsert, false)) {
            if (!r.isSuccess()) lastErrors.add('Insert failed: ' + r.getErrors()[0].getMessage());
        }
        for (Database.SaveResult r : Database.update(toUpdate, false)) {
            if (!r.isSuccess()) lastErrors.add('Update failed: ' + r.getErrors()[0].getMessage());
        }
        for (String err : lastErrors) System.debug(LoggingLevel.WARN, err);
    }

    public void finish(Database.BatchableContext bc) {}
}