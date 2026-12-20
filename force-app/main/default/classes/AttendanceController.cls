public with sharing class AttendanceController {
    static AuraHandledException fail(String msg) {
        AuraHandledException e = new AuraHandledException(msg);
        e.setMessage(msg);
        return e;
    }

    static Employee__c me() {
        List<Employee__c> l = [SELECT Id, Name, Employee_Status__c FROM Employee__c
                               WHERE Salesforce_User__c = :UserInfo.getUserId() WITH USER_MODE LIMIT 1];
        if (l.isEmpty()) throw fail('No employee record is linked to your user. Contact HR.');
        return l[0];
    }

    static Attendance__c todayRec(Id empId) {
        List<Attendance__c> l = [SELECT Id, Name, Attendance_Status__c, Check_In_Time__c, Check_Out_Time__c, Working_Hours__c, Needs_Review__c
                                 FROM Attendance__c WHERE Employee__c = :empId AND Attendance_Date__c = TODAY WITH USER_MODE LIMIT 1];
        return l.isEmpty() ? null : l[0];
    }

    @AuraEnabled
    public static Map<String, Object> getToday() {
        Employee__c e = me();
        Date d = Date.today();
        Boolean dayOff = !AttendanceService.isWorkingDay(d) || !LeaveApplicationService.loadHolidays(d, d).isEmpty();
        return new Map<String, Object>{ 'employee' => e, 'record' => todayRec(e.Id), 'dayOff' => dayOff };
    }

    @AuraEnabled
    public static Attendance__c checkIn(String status) {
        Employee__c e = me();
        if (todayRec(e.Id) != null) throw fail('You have already recorded attendance today.');
        Attendance__c a = new Attendance__c(Employee__c = e.Id, Attendance_Date__c = Date.today(), Check_In_Time__c = Datetime.now(),
            Attendance_Status__c = status == AttendanceService.WFH ? AttendanceService.WFH : AttendanceService.PRESENT);
        try {
            insert as user a;
        } catch (DmlException ex) {
            throw fail(ex.getDmlMessage(0));
        }
        return todayRec(e.Id);
    }

    @AuraEnabled
    public static Attendance__c checkOut() {
        Employee__c e = me();
        Attendance__c a = todayRec(e.Id);
        if (a == null || a.Check_In_Time__c == null) throw fail('Please check in first.');
        if (a.Check_Out_Time__c != null) throw fail('You have already checked out today.');
        try {
            update as user new Attendance__c(Id = a.Id, Check_Out_Time__c = Datetime.now()); // only the changed field
        } catch (DmlException ex) {
            throw fail(ex.getDmlMessage(0));
        }
        return todayRec(e.Id);
    }

    @AuraEnabled
    public static Map<String, Object> getMonth(Integer year, Integer month) {
        if (year == null || month == null || month < 1 || month > 12) throw fail('Choose a valid month.');
        Employee__c e = me();
        Date first = Date.newInstance(year, month, 1);
        Date last = first.addMonths(1).addDays(-1);
        List<Attendance__c> recs = [SELECT Id, Name, Attendance_Date__c, Attendance_Status__c, Check_In_Time__c, Check_Out_Time__c,
                                    Working_Hours__c, Needs_Review__c FROM Attendance__c
                                    WHERE Employee__c = :e.Id AND Attendance_Date__c >= :first AND Attendance_Date__c <= :last
                                    WITH USER_MODE ORDER BY Attendance_Date__c];
        Set<Date> have = new Set<Date>();
        Decimal hours = 0;
        for (Attendance__c a : recs) {
            have.add(a.Attendance_Date__c);
            hours += a.Working_Hours__c == null ? 0 : a.Working_Hours__c;
        }
        // Past working days with no record are "missing"
        Set<Date> hol = LeaveApplicationService.loadHolidays(first, last);
        List<Date> missing = new List<Date>();
        for (Date d = first; d <= last && d < Date.today(); d = d.addDays(1)) {
            if (AttendanceService.isWorkingDay(d) && !hol.contains(d) && !have.contains(d)) missing.add(d);
        }
        return new Map<String, Object>{ 'records' => recs, 'missing' => missing, 'totalHours' => hours };
    }
}