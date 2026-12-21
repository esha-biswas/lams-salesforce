@IsTest
private class LeaveApplicationTest {

    // ---------- helpers ----------
    // A Monday about a week away, with two full weeks inside one year
    static Date monday() {
        Date d = Date.today().addDays(7);
        while (Math.mod(Date.newInstance(1900, 1, 7).daysBetween(d), 7) != 1) d = d.addDays(1);
        if (d.year() != d.addDays(11).year()) d = d.addDays(14);
        return d;
    }
    static void eq(Decimal expected, Decimal actual) {
        Assert.isTrue(expected == actual, 'Expected ' + expected + ' but got ' + actual);
    }
    static User makeUser(String alias) {
        Profile p = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
        return new User(Alias = alias, LastName = alias, Email = alias + '@lams-test.com', ProfileId = p.Id,
            Username = alias + '.' + System.currentTimeMillis() + '@lams-test.com', EmailEncodingKey = 'UTF-8',
            LanguageLocaleKey = 'en_US', LocaleSidKey = 'en_US', TimeZoneSidKey = 'Asia/Kolkata');
    }
    static Employee__c emp(String name, String email, Id mgrId, Id userId) {
        return new Employee__c(Name = name, Email__c = email, Department__c = 'IT',
            Joining_Date__c = Date.today().addYears(-1), Employee_Status__c = 'Active', Manager__c = mgrId, Salesforce_User__c = userId);
    }
    static Employee__c emp1() { return [SELECT Id FROM Employee__c WHERE Email__c = 'eli@lams-test.com' LIMIT 1]; }
    static Leave_Type__c paid() { return [SELECT Id FROM Leave_Type__c WHERE Name = 'Test Casual' LIMIT 1]; }
    static Leave_Type__c unpaid() { return [SELECT Id FROM Leave_Type__c WHERE Name = 'Test Unpaid' LIMIT 1]; }
    static Leave_Balance__c balance() {
        Id e = emp1().Id;
        return [SELECT Id, Credited_Leave__c, Consumed_Leave__c, Available_Balance__c FROM Leave_Balance__c WHERE Employee__c = :e LIMIT 1];
    }
    static Leave_Application__c app(Date s, Date e, Id typeId, String dur) {
        return new Leave_Application__c(Employee__c = emp1().Id, Leave_Type__c = typeId, Start_Date__c = s, End_Date__c = e,
            Leave_Duration_Type__c = dur, Reason_For_Leave__c = 'Test reason');
    }
    static Leave_Application__c reload(Id id) {
        return [SELECT Status__c, Leave_Duration__c, Manager_User__c, Approval_Date__c FROM Leave_Application__c WHERE Id = :id];
    }
    static Boolean has(List<Database.Error> errs, String text) {
        for (Database.Error e : errs) if (e.getMessage().contains(text)) return true;
        return false;
    }
    static void failsOnInsert(Leave_Application__c a, String text) {
        Database.SaveResult r = Database.insert(a, false);
        Assert.isFalse(r.isSuccess(), 'Expected the insert to fail: ' + text);
        Assert.isTrue(has(r.getErrors(), text), 'Wrong error: ' + r.getErrors());
    }
    static void failsOnUpdate(Leave_Application__c a, String text) {
        Database.SaveResult r = Database.update(a, false);
        Assert.isFalse(r.isSuccess(), 'Expected the update to fail: ' + text);
        Assert.isTrue(has(r.getErrors(), text), 'Wrong error: ' + r.getErrors());
    }
    static Leave_Application__c setStatus(Id id, String status, String comments) {
        return new Leave_Application__c(Id = id, Status__c = status, Manager_Comments__c = comments);
    }

    // ---------- test data ----------
    @TestSetup
    static void setup() {
        User mu = makeUser('mgr1');
        User eu = makeUser('emp1');
        System.runAs(new User(Id = UserInfo.getUserId())) { insert new List<User>{mu, eu}; }

        Leave_Type__c p = new Leave_Type__c(Name = 'Test Casual', Annual_Entitlement__c = 12, Maximum_Consecutive_Leave_Days__c = 10,
            Carry_Forward_Allowed__c = false, Is_Paid__c = true, Active_Inactive__c = true);
        Leave_Type__c u = new Leave_Type__c(Name = 'Test Unpaid', Maximum_Consecutive_Leave_Days__c = 30,
            Carry_Forward_Allowed__c = false, Is_Paid__c = false, Active_Inactive__c = true);
        insert new List<Leave_Type__c>{p, u};

        Employee__c mgr = emp('Maya Manager', 'maya@lams-test.com', null, mu.Id);
        insert mgr;
        Employee__c e = emp('Eli Employee', 'eli@lams-test.com', mgr.Id, eu.Id);
        insert e;

        insert new Leave_Balance__c(Employee__c = e.Id, Leave_Type__c = p.Id, Leave_Year__c = String.valueOf(monday().year()),
            Opening_Balance__c = 0, Credited_Leave__c = 12, Consumed_Leave__c = 0);
    }

    // ---------- duration ----------
    @IsTest
    static void durationMatchesTheBrief() {
        Date mon = monday();
        Set<Date> none = new Set<Date>();
        eq(5, LeaveApplicationService.calculateDuration(mon, mon.addDays(4), 'Full Day', none));
        eq(2, LeaveApplicationService.calculateDuration(mon.addDays(4), mon.addDays(7), 'Full Day', none));
        eq(3, LeaveApplicationService.calculateDuration(mon, mon.addDays(2), 'Full Day', none));
        eq(0.5, LeaveApplicationService.calculateDuration(mon.addDays(4), mon.addDays(4), 'Half Day', none));
        eq(4, LeaveApplicationService.calculateDuration(mon, mon.addDays(4), 'Full Day', new Set<Date>{mon.addDays(2)}));
        eq(0, LeaveApplicationService.calculateDuration(mon.addDays(5), mon.addDays(6), 'Full Day', none));
    }

    @IsTest
    static void holidayIsExcludedFromDuration() {
        Date mon = monday();
        insert new Holiday__c(Name = 'Test Holiday', Holiday_Date__c = mon.addDays(2), Holiday_L__c = 'National', Active_Inactive__c = true);
        Leave_Application__c a = app(mon, mon.addDays(4), paid().Id, 'Full Day');
        insert a;
        eq(4, reload(a.Id).Leave_Duration__c);
    }

    // ---------- submit and validate ----------
    @IsTest
    static void validRequestIsSubmittedToManager() {
        Date mon = monday();
        Leave_Application__c a = app(mon, mon.addDays(4), paid().Id, 'Full Day');
        insert a;
        Leave_Application__c r = reload(a.Id);
        Assert.areEqual(LeaveApplicationService.PENDING, r.Status__c, 'Should be waiting for the manager');
        Assert.isNotNull(r.Manager_User__c, 'Manager user should be copied');
        eq(5, r.Leave_Duration__c);
        eq(0, balance().Consumed_Leave__c); // pending leave does not deduct
    }

    @IsTest
    static void dateRulesAreEnforced() {
        Date mon = monday();
        failsOnInsert(app(Date.today().addDays(-1), Date.today().addDays(-1), paid().Id, 'Full Day'), 'earlier than today');
        failsOnInsert(app(mon.addDays(2), mon, paid().Id, 'Full Day'), 'End Date cannot be earlier');
       
        failsOnInsert(app(mon.addDays(5), mon.addDays(6), paid().Id, 'Full Day'), 'greater than zero');
    }

    @IsTest
    static void halfDayIsHalfADay() {
        Date mon = monday();
        Leave_Application__c a = app(mon, mon, paid().Id, 'Half Day');
        insert a;
        eq(0.5, reload(a.Id).Leave_Duration__c);
    }

    @IsTest
    static void inactiveEmployeeCannotApply() {
        Employee__c e = emp1();
        e.Employee_Status__c = 'Inactive';
        update e;
        failsOnInsert(app(monday(), monday(), paid().Id, 'Full Day'), 'Inactive employees');
    }

    // ---------- balance ----------
    @IsTest
    static void cannotExceedAvailableBalance() {
        Leave_Balance__c b = balance();
        b.Credited_Leave__c = 3;
        update b;
        failsOnInsert(app(monday(), monday().addDays(4), paid().Id, 'Full Day'), 'Insufficient leave balance');
    }

    @IsTest
    static void pendingRequestsCannotTogetherExceedBalance() {
        Leave_Balance__c b = balance();
        b.Credited_Leave__c = 8;
        update b;
        Date mon = monday();
        insert app(mon, mon.addDays(4), paid().Id, 'Full Day'); // 5 days pending
        failsOnInsert(app(mon.addDays(7), mon.addDays(10), paid().Id, 'Full Day'), 'Insufficient leave balance'); // 4 more would be 9
    }

    @IsTest
    static void unpaidLeaveIgnoresBalance() {
        Date mon = monday();
        Leave_Application__c a = app(mon, mon.addDays(4), unpaid().Id, 'Full Day');
        insert a;
        Assert.areEqual(LeaveApplicationService.PENDING, reload(a.Id).Status__c);
    }

    // ---------- overlap ----------
    @IsTest
    static void overlapIsBlockedUnlessEarlierRequestWasRejected() {
        Date mon = monday();
        Leave_Application__c first = app(mon, mon.addDays(2), paid().Id, 'Full Day');
        insert first;
        failsOnInsert(app(mon.addDays(1), mon.addDays(3), paid().Id, 'Full Day'), 'overlaps');
        update setStatus(first.Id, 'Rejected', 'Team is busy');
        insert app(mon.addDays(1), mon.addDays(3), paid().Id, 'Full Day'); // allowed now
    }

    // ---------- approval, rejection, cancel ----------
    @IsTest
    static void approvalDeductsBalanceAndStampsDate() {
        Date mon = monday();
        Leave_Application__c a = app(mon, mon.addDays(4), paid().Id, 'Full Day');
        insert a;
        update setStatus(a.Id, 'Approved', null);
        Leave_Balance__c b = balance();
        eq(5, b.Consumed_Leave__c);
        eq(7, b.Available_Balance__c);
        Assert.isNotNull(reload(a.Id).Approval_Date__c, 'Approval date should be stamped');
    }

    @IsTest
    static void rejectionNeedsCommentAndKeepsBalance() {
        Date mon = monday();
        Leave_Application__c a = app(mon, mon.addDays(4), paid().Id, 'Full Day');
        insert a;
        failsOnUpdate(setStatus(a.Id, 'Rejected', null), 'mandatory');
        update setStatus(a.Id, 'Rejected', 'Not possible this week');
        Assert.areEqual('Rejected', reload(a.Id).Status__c);
        eq(0, balance().Consumed_Leave__c);
    }

    @IsTest
    static void invalidStatusChangeIsBlocked() {
        Date mon = monday();
        Leave_Application__c a = app(mon, mon.addDays(1), paid().Id, 'Full Day');
        insert a;
        update setStatus(a.Id, 'Rejected', 'No');
        failsOnUpdate(setStatus(a.Id, 'Approved', null), 'Invalid status change');
    }

        @IsTest
    static void cancellingApprovedLeaveNeedsPermissionThenRestoresBalance() {
        Date mon = monday();
        Leave_Application__c a = app(mon, mon.addDays(4), paid().Id, 'Full Day');
        insert a;
        update setStatus(a.Id, 'Approved', null);
        LeaveApplicationService.testCanCancel = false; // act as a user without the HR permission
        failsOnUpdate(setStatus(a.Id, 'Cancelled', null), 'not authorized');
        LeaveApplicationService.testCanCancel = true;  // now act as HR
        update setStatus(a.Id, 'Cancelled', null);
        eq(0, balance().Consumed_Leave__c);
    }

    // ---------- bulk ----------
        @IsTest
    static void twoHundredRequestsSubmitAndApprove() {
        Integer bulkSize = 200;
        Id mgrId = [SELECT Id FROM Employee__c WHERE Email__c = 'maya@lams-test.com' LIMIT 1].Id;
        Id typeId = paid().Id;
        Date mon = monday();
        List<Employee__c> emps = new List<Employee__c>();
        for (Integer i = 0; i < bulkSize; i++) emps.add(emp('Bulk ' + i, 'bulk' + i + '@lams-test.com', mgrId, null));
        insert emps;
        List<Leave_Balance__c> bals = new List<Leave_Balance__c>();
        List<Leave_Application__c> apps = new List<Leave_Application__c>();
        for (Employee__c e : emps) {
            bals.add(new Leave_Balance__c(Employee__c = e.Id, Leave_Type__c = typeId, Leave_Year__c = String.valueOf(mon.year()),
                Opening_Balance__c = 0, Credited_Leave__c = 12, Consumed_Leave__c = 0));
            apps.add(new Leave_Application__c(Employee__c = e.Id, Leave_Type__c = typeId, Start_Date__c = mon,
                End_Date__c = mon.addDays(1), Leave_Duration_Type__c = 'Full Day', Reason_For_Leave__c = 'Bulk test'));
        }
        insert bals;

        // Approval submission is tested in validRequestIsSubmittedToManager; here we test bulk validation, duration and balances
        LeaveApplicationService.testSkipApproval = true;
        Test.startTest();
        insert apps;
        Test.stopTest();

        // All 200 were saved with the right duration
        List<Leave_Application__c> saved = [SELECT Id, Employee__c, Leave_Type__c, Start_Date__c, Leave_Duration__c, Status__c
                                            FROM Leave_Application__c WHERE Employee__c IN :emps];
        Assert.areEqual(bulkSize, saved.size(), 'All requests should be saved');
        for (Leave_Application__c a : saved) {
            Assert.areEqual(LeaveApplicationService.DRAFT, a.Status__c);
            eq(2, a.Leave_Duration__c);
        }

        // Approve all 200 through the balance service directly
        Map<Id, Leave_Application__c> oldMap = new Map<Id, Leave_Application__c>();
        List<Leave_Application__c> approved = new List<Leave_Application__c>();
        for (Leave_Application__c a : saved) {
            oldMap.put(a.Id, a);
            Leave_Application__c n = a.clone(true, true, false, false);
            n.Status__c = LeaveApplicationService.APPROVED;
            approved.add(n);
        }
        LeaveBalanceService.processChanges(approved, oldMap);

        Assert.areEqual(bulkSize, [SELECT COUNT() FROM Leave_Balance__c WHERE Employee__c IN :emps AND Consumed_Leave__c = 2],
            'Every employee should have 2 days consumed');
    }

    // ---------- controller ----------
    @IsTest
    static void controllerWorksForAnEmployee() {
        User eu = [SELECT Id FROM User WHERE Alias = 'emp1' LIMIT 1];
        PermissionSet ps = [SELECT Id FROM PermissionSet WHERE Name = 'LAMS_Employee' LIMIT 1];
        System.runAs(new User(Id = UserInfo.getUserId())) { insert new PermissionSetAssignment(AssigneeId = eu.Id, PermissionSetId = ps.Id); }
        Date mon = monday();
        Id typeId = paid().Id;
        System.runAs(eu) {
            eq(5, LeaveApplicationController.previewDuration(mon, mon.addDays(4), 'Full Day'));
            Assert.isTrue(LeaveApplicationController.getLeaveTypes().size() > 0, 'Leave types should load');
            List<LeaveApplicationController.BalanceInfo> b = LeaveApplicationController.getMyBalances(String.valueOf(mon.year()));
            Assert.areEqual(1, b.size(), 'One balance expected');
            eq(12, b[0].available);
            Assert.isNotNull(LeaveApplicationController.submitLeave(typeId, mon, mon.addDays(1), 'Full Day', 'Family event'));
        }
    }

    @IsTest
    static void controllerRejectsUserWithoutEmployeeRecord() {
        User u = makeUser('nobody1');
        System.runAs(new User(Id = UserInfo.getUserId())) { insert u; }
        Boolean failed = false;
        System.runAs(u) {
            try { LeaveApplicationController.getMyBalances(null); } catch (Exception e) { failed = true; }
        }
        Assert.isTrue(failed, 'A user without an employee record must get an error');
    }

    @IsTest
    static void controllerChecksDecisionInput() {
        Boolean badAction = false;
        Boolean noComment = false;
        try { LeaveApplicationController.decide(null, 'Maybe', 'x'); } catch (Exception e) { badAction = true; }
        try { LeaveApplicationController.decide(null, 'Reject', ''); } catch (Exception e) { noComment = true; }
        Assert.isTrue(badAction, 'Unknown action must be refused');
        Assert.isTrue(noComment, 'Rejection without a reason must be refused');
    }

    @IsTest
    static void controllerCancelsApprovedLeave() {
        Date mon = monday();
        Leave_Application__c a = app(mon, mon.addDays(4), paid().Id, 'Full Day');
        insert a;
        update setStatus(a.Id, 'Approved', null);
        LeaveApplicationService.testCanCancel = true;
        LeaveApplicationController.cancelLeave(a.Id);
        Assert.areEqual('Cancelled', reload(a.Id).Status__c);
        eq(0, balance().Consumed_Leave__c);
    }
}