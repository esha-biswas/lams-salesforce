public without sharing class AttendanceService {
    public static final String PRESENT = 'Present';
    public static final String ABSENT = 'Absent';
    public static final String HALF_DAY = 'Half Day';
    public static final String WFH = 'Work From Home';
    public static final String ON_LEAVE = 'On Leave';
    public static final String HOLIDAY = 'Holiday';
    public static final String WEEKLY_OFF = 'Weekly Off';
    static final Set<String> WORKING = new Set<String>{ PRESENT, HALF_DAY, WFH };
    static final List<String> DAY_NAMES = new List<String>{ 'Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat' };
    @TestVisible static Set<String> testHalfKeys = new Set<String>(); // lets tests simulate past half-day leave

    // HR-configurable settings, with safe defaults
    public static Attendance_Settings__c settings() {
        Attendance_Settings__c s = Attendance_Settings__c.getOrgDefaults();
        if (s == null) s = new Attendance_Settings__c();
        if (s.Cut_Off_Hour__c == null) s.Cut_Off_Hour__c = 11;
        if (s.Minimum_Working_Hours__c == null) s.Minimum_Working_Hours__c = 8;
        if (String.isBlank(s.Working_Days__c)) s.Working_Days__c = 'Mon,Tue,Wed,Thu,Fri';
        return s;
    }

    // 7 Jan 1900 was a Sunday
    public static String dayName(Date d) {
        return DAY_NAMES[Math.mod(Date.newInstance(1900, 1, 7).daysBetween(d), 7)];
    }

    public static Boolean isWorkingDay(Date d) {
        return settings().Working_Days__c.contains(dayName(d));
    }

    public static String key(Id emp, Date d) {
        return emp + '|' + String.valueOf(d);
    }

    public static void beforeSave(List<Attendance__c> recs, Map<Id, Attendance__c> oldMap) {
        Attendance_Settings__c s = settings();
        Set<Id> empIds = new Set<Id>();
        Set<String> keys = new Set<String>();
        Date minD;
        Date maxD;
        for (Attendance__c a : recs) {
            if (a.Employee__c == null || a.Attendance_Date__c == null) continue; // required fields handle this
            a.Unique_Key__c = key(a.Employee__c, a.Attendance_Date__c);
            if (!keys.add(a.Unique_Key__c)) {
                a.addError('The same employee and date appear twice in this save.');
                continue;
            }
            empIds.add(a.Employee__c);
            if (minD == null || a.Attendance_Date__c < minD) minD = a.Attendance_Date__c;
            if (maxD == null || a.Attendance_Date__c > maxD) maxD = a.Attendance_Date__c;
        }
        if (empIds.isEmpty()) return;

        // One query each for duplicates, employees, holidays and approved leave
        Set<Id> ownIds = oldMap == null ? new Set<Id>() : oldMap.keySet();
        Set<String> taken = new Set<String>();
        for (Attendance__c x : [SELECT Unique_Key__c FROM Attendance__c WHERE Unique_Key__c IN :keys AND Id NOT IN :ownIds]) {
            taken.add(x.Unique_Key__c);
        }
        Map<Id, Employee__c> emps = new Map<Id, Employee__c>(
            [SELECT Id, Employee_Status__c, Attendance_Exception__c FROM Employee__c WHERE Id IN :empIds]
        );
        Set<Date> holidays = LeaveApplicationService.loadHolidays(minD, maxD);
        Set<String> leaveKeys = new Set<String>(); // approved full-day leave
        Set<String> halfKeys = new Set<String>(testHalfKeys); // approved half-day leave
        String approved = LeaveApplicationService.APPROVED; // plain locals: safe in batch context
        for (Leave_Application__c l : [
            SELECT Employee__c, Start_Date__c, End_Date__c, Leave_Duration_Type__c FROM Leave_Application__c
            WHERE Employee__c IN :empIds AND Status__c = :approved
            AND Start_Date__c <= :maxD AND End_Date__c >= :minD
        ]) {
            for (Date d = l.Start_Date__c; d <= l.End_Date__c; d = d.addDays(1)) {
                if (l.Leave_Duration_Type__c == HALF_DAY) halfKeys.add(key(l.Employee__c, d));
                else leaveKeys.add(key(l.Employee__c, d));
            }
        }

        for (Attendance__c a : recs) {
            Employee__c e = emps.get(a.Employee__c);
            if (e == null || a.hasErrors()) continue;
            Boolean working = WORKING.contains(a.Attendance_Status__c);
            Boolean dayOff = holidays.contains(a.Attendance_Date__c) || !isWorkingDay(a.Attendance_Date__c);
            if (working && halfKeys.contains(a.Unique_Key__c)) a.Attendance_Status__c = HALF_DAY; // other half is leave
            if (taken.contains(a.Unique_Key__c)) {
                a.addError('Attendance already exists for this employee on ' + a.Attendance_Date__c.format() + '.');
            } else if (working && oldMap == null && e.Employee_Status__c != 'Active') {
                a.addError('Inactive employees cannot record attendance.');
            } else if (working && dayOff && !e.Attendance_Exception__c) {
                a.Attendance_Date__c.addError('Attendance cannot be marked on a holiday or weekly off.');
            } else if (working && leaveKeys.contains(a.Unique_Key__c)) { // no working status on approved full-day leave
                a.addError('Approved full-day leave exists on this date, so attendance cannot be ' + a.Attendance_Status__c + '.');
            } else if (working && a.Attendance_Date__c > Date.today()) {
                a.Attendance_Date__c.addError('Attendance cannot be marked for a future date.');
            } else if (a.Check_In_Time__c != null && a.Check_In_Time__c.date() != a.Attendance_Date__c) {
                a.Check_In_Time__c.addError('Check-in time must be on the attendance date.');
            }
            // Check-out closes the day: flag short days and lock for employees
            if (a.Check_In_Time__c != null && a.Check_Out_Time__c != null && a.Check_Out_Time__c >= a.Check_In_Time__c) {
                Decimal hrs = (a.Check_Out_Time__c.getTime() - a.Check_In_Time__c.getTime()) / 3600000.0;
                Decimal need = a.Attendance_Status__c == HALF_DAY ? s.Minimum_Working_Hours__c / 2 : s.Minimum_Working_Hours__c;
                // Short day, or a full day's hours claimed on a half day
                a.Needs_Review__c = hrs < need || (a.Attendance_Status__c == HALF_DAY && hrs >= s.Minimum_Working_Hours__c);
                a.Submitted__c = true;
            }
        }
    }
}