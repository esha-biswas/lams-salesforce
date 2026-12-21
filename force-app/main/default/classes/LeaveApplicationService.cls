public without sharing class LeaveApplicationService {
    public static final String DRAFT = 'Draft';
    public static final String PENDING = 'Pending_Manager_Approval';
    public static final String APPROVED = 'Approved';
    public static final String REJECTED = 'Rejected';
    public static final String CANCELLED = 'Cancelled';
    public static final String HALF_DAY = 'Half Day';
    @TestVisible static Boolean testCanCancel;
    @TestVisible static Boolean testSkipApproval = false; // bulk test only: approval submission is tested separately

    // Allowed status changes: from => to
    static final Map<String, Set<String>> ALLOWED = new Map<String, Set<String>>{
        DRAFT => new Set<String>{PENDING, CANCELLED},
        PENDING => new Set<String>{APPROVED, REJECTED, CANCELLED},
        APPROVED => new Set<String>{CANCELLED}
    };

    public static Boolean isWeekend(Date d) {
        // 7 Jan 1900 was a Sunday, so 0 = Sunday and 6 = Saturday
        Integer n = Math.mod(Date.newInstance(1900, 1, 7).daysBetween(d), 7);
        return n == 0 || n == 6;
    }

    public static String key(Id emp, Id typ, String yr) {
        return emp + '|' + typ + '|' + yr;
    }

    public static Set<Date> loadHolidays(Date fromDate, Date toDate) {
        Set<Date> result = new Set<Date>();
        if (fromDate == null || toDate == null) return result;
        for (Holiday__c h : [SELECT Holiday_Date__c FROM Holiday__c
                             WHERE Active_Inactive__c = true AND Holiday_Date__c >= :fromDate AND Holiday_Date__c <= :toDate]) {
            result.add(h.Holiday_Date__c);
        }
        return result;
    }

    public static Decimal calculateDuration(Date startDate, Date endDate, String durationType, Set<Date> holidays) {
        if (startDate == null || endDate == null || endDate < startDate) return 0;
        Decimal days = 0;
        for (Date d = startDate; d <= endDate; d = d.addDays(1)) {
            if (!isWeekend(d) && !holidays.contains(d)) days += 1;
        }
        if (durationType == HALF_DAY) return days *0.5;
        return days;
    }

    public static Boolean hasKeyChange(Leave_Application__c n, Leave_Application__c o) {
        return n.Start_Date__c != o.Start_Date__c || n.End_Date__c != o.End_Date__c
            || n.Leave_Type__c != o.Leave_Type__c || n.Employee__c != o.Employee__c
            || n.Leave_Duration_Type__c != o.Leave_Duration_Type__c;
    }

    // Copy the employee's manager (as a User) onto the request for approval routing
        // Read the manager's user from the employee's own row
        public static void setManager(List<Leave_Application__c> apps) {
        Set<Id> ids = new Set<Id>();
        for (Leave_Application__c a : apps) ids.add(a.Employee__c);
        Map<Id, Employee__c> emps = new Map<Id, Employee__c>([SELECT Id, Manager_User__c FROM Employee__c WHERE Id IN :ids]);
        for (Leave_Application__c a : apps) {
            Employee__c e = emps.get(a.Employee__c);
            a.Manager_User__c = e == null ? null : e.Manager_User__c;
        }
    }

    // One holiday query for the whole batch, then count working days per request
    public static void setDuration(List<Leave_Application__c> apps) {
        Date minD; Date maxD;
        for (Leave_Application__c a : apps) {
            if (a.Start_Date__c == null || a.End_Date__c == null) continue;
            if (minD == null || a.Start_Date__c < minD) minD = a.Start_Date__c;
            if (maxD == null || a.End_Date__c > maxD) maxD = a.End_Date__c;
        }
        Set<Date> holidays = loadHolidays(minD, maxD);
        for (Leave_Application__c a : apps) {
            if (a.Start_Date__c != null && a.End_Date__c != null && a.Start_Date__c.daysBetween(a.End_Date__c) > 366) {
                a.addError('Leave cannot be longer than one year.');
                continue;
            }
            a.Leave_Duration__c = calculateDuration(a.Start_Date__c, a.End_Date__c, a.Leave_Duration_Type__c, holidays);
        }
    }

    public static void validate(List<Leave_Application__c> apps, Map<Id, Leave_Application__c> oldMap) {
        List<Leave_Application__c> todo = new List<Leave_Application__c>();
        Set<Id> empIds = new Set<Id>();
        Set<Id> typeIds = new Set<Id>();
        Set<String> years = new Set<String>();
        for (Leave_Application__c a : apps) {
            Boolean isOpen = a.Status__c == DRAFT || a.Status__c == PENDING;
            if (!isOpen || (oldMap != null && !hasKeyChange(a, oldMap.get(a.Id)))) continue;
            if (a.Employee__c == null || a.Leave_Type__c == null || a.Start_Date__c == null || a.End_Date__c == null) continue;
            todo.add(a);
            empIds.add(a.Employee__c);
            typeIds.add(a.Leave_Type__c);
            years.add(String.valueOf(a.Start_Date__c.year()));
        }
        if (todo.isEmpty()) return;

        Map<Id, Employee__c> emps = new Map<Id, Employee__c>(
            [SELECT Id, Employee_Status__c FROM Employee__c WHERE Id IN :empIds]);
        Map<Id, Leave_Type__c> types = new Map<Id, Leave_Type__c>(
            [SELECT Id, Is_Paid__c, Active_Inactive__c, Maximum_Consecutive_Leave_Days__c FROM Leave_Type__c WHERE Id IN :typeIds]);
        Map<String, Decimal> avail = new Map<String, Decimal>();
        for (Leave_Balance__c b : [SELECT Employee__c, Leave_Type__c, Leave_Year__c, Available_Balance__c
                                   FROM Leave_Balance__c
                                   WHERE Employee__c IN :empIds AND Leave_Type__c IN :typeIds AND Leave_Year__c IN :years]) {
            avail.put(key(b.Employee__c, b.Leave_Type__c, b.Leave_Year__c), b.Available_Balance__c);
        }
        // Existing pending and approved requests, grouped by employee
        Map<Id, List<Leave_Application__c>> others = new Map<Id, List<Leave_Application__c>>();
        for (Leave_Application__c x : [SELECT Id, Employee__c, Leave_Type__c, Start_Date__c, End_Date__c, Leave_Duration__c, Status__c
                                       FROM Leave_Application__c
                                       WHERE Employee__c IN :empIds AND Status__c IN (:PENDING, :APPROVED) AND Leave_Year__c IN :years]) {
            if (!others.containsKey(x.Employee__c)) others.put(x.Employee__c, new List<Leave_Application__c>());
            others.get(x.Employee__c).add(x);
        }

        for (Leave_Application__c a : todo) {
            Employee__c e = emps.get(a.Employee__c);
            Leave_Type__c t = types.get(a.Leave_Type__c);
            String err = null;
            if (e == null || t == null) err = 'Invalid employee or leave type.';
            else if (e.Employee_Status__c != 'Active') err = 'Inactive employees cannot submit leave requests.';
            else if (t.Active_Inactive__c != true) err = 'This leave type is inactive and cannot be used.';
            else if (a.Manager_User__c == null) err = 'Your employee record has no reporting manager with a Salesforce user. Contact HR.';
            else if (a.End_Date__c < a.Start_Date__c) err = 'End Date cannot be earlier than Start Date.';
            else if ((oldMap == null || a.Start_Date__c != oldMap.get(a.Id).Start_Date__c) && a.Start_Date__c < Date.today()) err = 'Start Date cannot be earlier than today.';
           
            else if (a.Start_Date__c.year() != a.End_Date__c.year()) err = 'Leave cannot span two calendar years. Please submit two requests.';
            else if (a.Leave_Duration__c == null || a.Leave_Duration__c <= 0) err = 'Leave duration must be greater than zero. Weekends and holidays are not counted.';
            else if (t.Maximum_Consecutive_Leave_Days__c != null && a.Leave_Duration__c > t.Maximum_Consecutive_Leave_Days__c) err = 'You can take at most ' + t.Maximum_Consecutive_Leave_Days__c + ' consecutive days of this leave type.';
            else err = checkOverlapAndBalance(a, t, avail, others);
            if (err != null) { a.addError(err); continue; }
            // Remember this request so later ones in the same batch are checked against it
            if (!others.containsKey(a.Employee__c)) others.put(a.Employee__c, new List<Leave_Application__c>());
            others.get(a.Employee__c).add(a);
        }
    }

    static String checkOverlapAndBalance(Leave_Application__c a, Leave_Type__c t, Map<String, Decimal> avail, Map<Id, List<Leave_Application__c>> others) {
        Decimal pending = 0;
        List<Leave_Application__c> mine = others.containsKey(a.Employee__c) ? others.get(a.Employee__c) : new List<Leave_Application__c>();
        for (Leave_Application__c x : mine) {
            if (x.Id != null && x.Id == a.Id) continue;
            if (x.Start_Date__c <= a.End_Date__c && x.End_Date__c >= a.Start_Date__c) {
                return 'You already have a pending or approved leave that overlaps these dates.';
            }
            // Pending requests of the same type already reserve part of the balance
            if (x.Leave_Type__c == a.Leave_Type__c && x.Status__c != APPROVED && x.Start_Date__c.year() == a.Start_Date__c.year()) {
                pending += x.Leave_Duration__c;
            }
        }
        if (t.Is_Paid__c == true) {
            String k = key(a.Employee__c, a.Leave_Type__c, String.valueOf(a.Start_Date__c.year()));
            if (!avail.containsKey(k)) return 'No leave balance is set up for this leave type and year. Contact HR.';
            if (a.Leave_Duration__c + pending > avail.get(k)) {
                return 'Insufficient leave balance. Available: ' + avail.get(k) + ', already pending: ' + pending + ', requested: ' + a.Leave_Duration__c + '.';
            }
        }
        return null;
    }

        public static void checkTransitions(List<Leave_Application__c> apps, Map<Id, Leave_Application__c> oldMap) {
        // Tests can force the permission on or off; otherwise use the user's real permission
        Boolean canCancel = testCanCancel != null ? testCanCancel : FeatureManagement.checkPermission('Cancel_Approved_Leave');
        for (Leave_Application__c a : apps) {
            String o = oldMap.get(a.Id).Status__c;
            if (a.Status__c == o) continue;
            Set<String> ok = ALLOWED.get(o);
            if (ok == null || !ok.contains(a.Status__c)) {
                a.addError('Invalid status change from ' + o + ' to ' + a.Status__c + '.');
            } else if (o == APPROVED && !canCancel) {
                a.addError('You are not authorized to cancel approved leave. Contact HR.');
            } else if (a.Status__c == REJECTED && String.isBlank(a.Manager_Comments__c)) {
                a.addError('Manager comments are mandatory when rejecting a leave request.');
            }
        }
    }

    public static void stampApprovalDate(List<Leave_Application__c> apps, Map<Id, Leave_Application__c> oldMap) {
        for (Leave_Application__c a : apps) {
            if (a.Status__c != oldMap.get(a.Id).Status__c && (a.Status__c == APPROVED || a.Status__c == REJECTED)) {
                a.Approval_Date__c = System.now();
            }
        }
    }

    // Sends each new Draft request into the Approval Process (set up in Step 5)
    public static void submitForApproval(List<Leave_Application__c> apps) {
                if (testSkipApproval) return; // bulk test checks validation/duration/balance, not the approval engine

        List<Approval.ProcessSubmitRequest> reqs = new List<Approval.ProcessSubmitRequest>();
        List<Leave_Application__c> sent = new List<Leave_Application__c>();
        for (Leave_Application__c a : apps) {
            if (a.Status__c != DRAFT) continue;
            Approval.ProcessSubmitRequest r = new Approval.ProcessSubmitRequest();
            r.setObjectId(a.Id);
            reqs.add(r);
            sent.add(a);
        }
        if (reqs.isEmpty()) return;
        List<Approval.ProcessResult> res = Approval.process(reqs, false);
        for (Integer i = 0; i < res.size(); i++) {
            if (!res[i].isSuccess()) sent[i].addError('Could not submit for approval: ' + res[i].getErrors()[0].getMessage());
        }
    }
}