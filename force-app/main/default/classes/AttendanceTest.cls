@isTest
private class AttendanceTest {
    @TestSetup
    static void data() { LamsTestFactory.setup(); }

    static String saveError(SObject rec) {
        try {
            insert rec;
            return null;
        } catch (DmlException e) {
            return e.getDmlMessage(0);
        }
    }

    // TC11, TC12, TC13 through the controller, as the employee
    @isTest
    static void employeeChecksInAndOut() {
        Attendance_Settings__c s = Attendance_Settings__c.getOrgDefaults();
        s.Working_Days__c = 'Sun,Mon,Tue,Wed,Thu,Fri,Sat'; // so the test passes on any day
        update s;
        System.runAs(LamsTestFactory.user('lemp')) {
            Test.startTest();
            Assert.isNull(AttendanceController.getToday().get('record'), 'No attendance yet');
            Attendance__c a = AttendanceController.checkIn('Present');
            Assert.areEqual('Present', a.Attendance_Status__c);
            try {
                AttendanceController.checkIn('Present');
                Assert.fail('Second check-in should fail');
            } catch (AuraHandledException e) {
                Assert.isTrue(e.getMessage().contains('already'), e.getMessage());
            }
            a = AttendanceController.checkOut();
            Test.stopTest();
            Assert.isNotNull(a.Check_Out_Time__c);
            Assert.isTrue(a.Needs_Review__c, 'Zero hours is below the minimum');
            try {
                AttendanceController.checkOut();
                Assert.fail('Second check-out should fail');
            } catch (AuraHandledException e) {
                Assert.isTrue(e.getMessage().contains('already checked out'), e.getMessage());
            }
            Map<String, Object> month = AttendanceController.getMonth(Date.today().year(), Date.today().month());
            Assert.areEqual(1, ((List<Attendance__c>) month.get('records')).size());
        }
    }

    @isTest
    static void checkOutNeedsCheckIn() {
        System.runAs(LamsTestFactory.user('lemp')) {
            try {
                AttendanceController.checkOut();
                Assert.fail('Check-out without check-in should fail');
            } catch (AuraHandledException e) {
                Assert.isTrue(e.getMessage().contains('check in first'), e.getMessage());
            }
        }
    }

    @isTest
    static void noEmployeeLinkedShowsError() {
        try {
            AttendanceController.getToday(); // admin running the test has no employee record
            Assert.fail('Should fail without an employee');
        } catch (AuraHandledException e) {
            Assert.isTrue(e.getMessage().contains('No employee record'), e.getMessage());
        }
    }

    @isTest
    static void workingHoursAreCalculated() {
        Date d = LamsTestFactory.pastWorkday();
        Attendance__c a = LamsTestFactory.attendance(LamsTestFactory.emp('lemp').Id, d, 'Present', 9, 18);
        insert a;
        a = [SELECT Working_Hours__c, Needs_Review__c, Submitted__c, Unique_Key__c FROM Attendance__c WHERE Id = :a.Id];
        Assert.isTrue(a.Working_Hours__c == 9, 'Expected 9 hours, got ' + a.Working_Hours__c);
        Assert.isFalse(a.Needs_Review__c);
        Assert.isTrue(a.Submitted__c, 'Check-out submits the day');
        Assert.isTrue(a.Unique_Key__c.endsWith(String.valueOf(d)));
    }

    @isTest
    static void shortDayIsFlagged() {
        Attendance__c a = LamsTestFactory.attendance(LamsTestFactory.emp('lemp').Id, LamsTestFactory.pastWorkday(), 'Present', 9, 12);
        insert a;
        Assert.isTrue([SELECT Needs_Review__c FROM Attendance__c WHERE Id = :a.Id].Needs_Review__c);
    }

    @isTest
    static void checkOutBeforeCheckInIsBlocked() {
        String err = saveError(LamsTestFactory.attendance(LamsTestFactory.emp('lemp').Id, LamsTestFactory.pastWorkday(), 'Present', 17, 9));
        Assert.isTrue(err != null && err.contains('Check-out'), err);
    }

    @isTest
    static void duplicateAttendanceIsBlocked() {
        Id empId = LamsTestFactory.emp('lemp').Id;
        Date d = LamsTestFactory.pastWorkday();
        insert LamsTestFactory.attendance(empId, d, 'Present', 9, null);
        String err = saveError(LamsTestFactory.attendance(empId, d, 'Present', 10, null));
        Assert.isTrue(err != null && err.contains('already exists'), err);
        // Two rows for the same day in one save
        List<Database.SaveResult> res = Database.insert(new List<Attendance__c>{
            LamsTestFactory.attendance(empId, d.addDays(-7), 'Present', 9, null),
            LamsTestFactory.attendance(empId, d.addDays(-7), 'Present', 9, null) }, false);
        Assert.isFalse(res[1].isSuccess(), 'Second row of the same day must fail');
    }

    @isTest
    static void holidayAndWeeklyOffAreBlockedUnlessException() {
        Employee__c e = LamsTestFactory.emp('lemp');
        Date d = LamsTestFactory.pastWorkday();
        insert new Holiday__c(Name = 'Test Holiday', Holiday_Date__c = d, Holiday_L__c = 'National', Active_Inactive__c = true);
        String err = saveError(LamsTestFactory.attendance(e.Id, d, 'Present', 9, null));
        Assert.isTrue(err != null && err.contains('holiday or weekly off'), err);
        err = saveError(LamsTestFactory.attendance(e.Id, LamsTestFactory.nextWeekend(), 'Present', null, null));
        Assert.isTrue(err != null && err.contains('holiday or weekly off'), err);
        update new Employee__c(Id = e.Id, Attendance_Exception__c = true); // HR enables the exception
        Assert.isNull(saveError(LamsTestFactory.attendance(e.Id, d, 'Present', 9, null)));
    }

    @isTest
    static void approvedLeaveBlocksPresent() {
        Id empId = LamsTestFactory.emp('lemp').Id;
        Date d = LamsTestFactory.nextWorkday();
        LamsTestFactory.approvedLeave(empId, LamsTestFactory.leaveType('Unpaid Leave'), d);
        String err = saveError(LamsTestFactory.attendance(empId, d, 'Present', null, null));
        Assert.isTrue(err != null && err.contains('Approved full-day leave'), err);
        err = saveError(LamsTestFactory.attendance(empId, d, 'Half Day', null, null));
        Assert.isTrue(err != null && err.contains('Approved full-day leave'), err);
    }

    // Approved half-day leave: status becomes Half Day; a full day's hours is flagged for HR
    @isTest
    static void halfDayLeaveForcesHalfDayAndFlagsFullHours() {
        Id empId = LamsTestFactory.emp('lemp').Id;
        Date d = LamsTestFactory.pastWorkday();
        AttendanceService.testHalfKeys.add(AttendanceService.key(empId, d)); // past half-day leave cannot be created in tests
        Attendance__c a = LamsTestFactory.attendance(empId, d, 'Present', 9, 18);
        insert a;
        a = [SELECT Attendance_Status__c, Needs_Review__c FROM Attendance__c WHERE Id = :a.Id];
        Assert.areEqual('Half Day', a.Attendance_Status__c);
        Assert.isTrue(a.Needs_Review__c, '9 hours on a half day must be reviewed');
        Attendance__c ok = LamsTestFactory.attendance(empId, d.addDays(-7), 'Half Day', 9, 13);
        insert ok;
        Assert.isFalse([SELECT Needs_Review__c FROM Attendance__c WHERE Id = :ok.Id].Needs_Review__c, '4 hours is a normal half day');
    }

    @isTest
    static void futureAndInactiveAreBlocked() {
        Employee__c e2 = LamsTestFactory.emp('lemp2');
        String err = saveError(LamsTestFactory.attendance(e2.Id, LamsTestFactory.nextWorkday(), 'Present', null, null));
        Assert.isTrue(err != null && err.contains('future'), err);
        update new Employee__c(Id = e2.Id, Employee_Status__c = 'Inactive');
        err = saveError(LamsTestFactory.attendance(e2.Id, LamsTestFactory.pastWorkday(), 'Present', 9, null));
        Assert.isTrue(err != null && err.contains('Inactive'), err);
    }

    // TC15 and the edit lock after submission
    @isTest
    static void onlyHrCanCorrectWithReason() {
        Employee__c e = LamsTestFactory.emp('lemp');
        Attendance__c a = LamsTestFactory.attendance(e.Id, LamsTestFactory.pastWorkday(), 'Present', 9, 18);
        a.OwnerId = e.Salesforce_User__c;
        insert a;
        System.runAs(LamsTestFactory.user('lemp')) {
            try {
                update new Attendance__c(Id = a.Id, Remarks__c = 'Changed by employee');
                Assert.fail('Employee must not edit a submitted record');
            } catch (DmlException ex) {
                Assert.isTrue(ex.getDmlMessage(0).contains('HR'), ex.getDmlMessage(0));
            }
        }
        System.runAs(LamsTestFactory.user('lhr')) {
            try {
                update new Attendance__c(Id = a.Id, Attendance_Status__c = 'Half Day');
                Assert.fail('HR must give a reason');
            } catch (DmlException ex) {
                Assert.isTrue(ex.getDmlMessage(0).contains('reason'), ex.getDmlMessage(0));
            }
            update new Attendance__c(Id = a.Id, Attendance_Status__c = 'Half Day', Correction_Reason__c = 'Left early, approved by manager');
        }
        Assert.areEqual('Half Day', [SELECT Attendance_Status__c FROM Attendance__c WHERE Id = :a.Id].Attendance_Status__c);
    }

    // TC14: employees see only their own attendance; managers see their team
    @isTest
    static void recordAccessFollowsSharing() {
        Employee__c e2 = LamsTestFactory.emp('lemp2');
        Attendance__c a = LamsTestFactory.attendance(e2.Id, LamsTestFactory.pastWorkday(), 'Present', 9, 18);
        a.OwnerId = e2.Salesforce_User__c;
        insert a;
        System.runAs(LamsTestFactory.user('lemp')) {
            Assert.areEqual(0, [SELECT COUNT() FROM Attendance__c WHERE Id = :a.Id WITH USER_MODE], 'Other employee hidden');
        }
        System.runAs(LamsTestFactory.user('lmgr')) {
            Assert.areEqual(1, [SELECT COUNT() FROM Attendance__c WHERE Id = :a.Id WITH USER_MODE], 'Manager sees team');
        }
    }

    @isTest
    static void bulkInsert200Records() {
        Employee__c e = LamsTestFactory.emp('lemp');
        update new Employee__c(Id = e.Id, Attendance_Exception__c = true); // allows weekends in the 200 days
        List<Attendance__c> recs = new List<Attendance__c>();
        for (Integer i = 1; i <= 200; i++) recs.add(LamsTestFactory.attendance(e.Id, Date.today().addDays(-i), 'Present', 9, 18));
        Test.startTest();
        insert recs;
        Test.stopTest();
        Assert.areEqual(200, [SELECT COUNT() FROM Attendance__c WHERE Employee__c = :e.Id AND Submitted__c = true]);
    }

    // Batch: Absent for missing rows, existing rows untouched, rerun creates no duplicates, 200+ employees
    @isTest
    static void batchMarksAbsentAndIsRerunSafe() {
        Date d = LamsTestFactory.pastWorkday();
        Employee__c e = LamsTestFactory.emp('lemp');
        insert LamsTestFactory.attendance(e.Id, d, 'Present', 9, 18);
        List<Employee__c> extraEmps = new List<Employee__c>();
        for (Integer i = 0; i < 200; i++) {
            extraEmps.add(new Employee__c(Name = 'Bulk ' + i, Email__c = 'bulk' + i + '@lams.test', Department__c = 'IT',
                Joining_Date__c = d.addYears(-1), Employee_Status__c = 'Active'));
        }
        insert extraEmps;
        Test.startTest();
        Database.executeBatch(new AttendanceBatch(d), 500); // one chunk in tests
        Test.stopTest();
        Assert.areEqual(203, [SELECT COUNT() FROM Attendance__c WHERE Attendance_Date__c = :d AND Attendance_Status__c = 'Absent']);
        Assert.areEqual('Present', [SELECT Attendance_Status__c FROM Attendance__c WHERE Employee__c = :e.Id AND Attendance_Date__c = :d].Attendance_Status__c);
        Employee__c e2 = LamsTestFactory.emp('lemp2');
        Assert.areEqual(e2.Salesforce_User__c, [SELECT OwnerId FROM Attendance__c WHERE Employee__c = :e2.Id AND Attendance_Date__c = :d].OwnerId);
        // Rerun the same day
        new AttendanceBatch(d).execute(null, [SELECT Id, Salesforce_User__c, Salesforce_User__r.IsActive FROM Employee__c]);
        Assert.areEqual(204, [SELECT COUNT() FROM Attendance__c WHERE Attendance_Date__c = :d], 'No duplicates on rerun');
    }

    @isTest
    static void batchHandlesLeaveHolidayAndWeeklyOff() {
        List<Employee__c> emps = [SELECT Id, Salesforce_User__c, Salesforce_User__r.IsActive FROM Employee__c];
        Id empId = LamsTestFactory.emp('lemp').Id;
        Date leaveDay = LamsTestFactory.nextWorkday();
        LamsTestFactory.approvedLeave(empId, LamsTestFactory.leaveType('Unpaid Leave'), leaveDay);
        Date holiday = LamsTestFactory.pastWorkday();
        insert new Holiday__c(Name = 'Test Holiday', Holiday_Date__c = holiday, Holiday_L__c = 'National', Active_Inactive__c = true);
        Date weekend = LamsTestFactory.nextWeekend();

        Test.startTest();
        new AttendanceBatch(leaveDay).execute(null, emps);
        new AttendanceBatch(holiday).execute(null, emps);
        new AttendanceBatch(weekend).execute(null, emps);
        Test.stopTest();

        Assert.isTrue(AttendanceBatch.lastErrors.isEmpty(), String.join(AttendanceBatch.lastErrors, ' | ')); // shows the real reason

        Assert.areEqual('On Leave', [SELECT Attendance_Status__c FROM Attendance__c WHERE Employee__c = :empId AND Attendance_Date__c = :leaveDay].Attendance_Status__c);
        Assert.areEqual(1, [SELECT COUNT() FROM Attendance__c WHERE Attendance_Date__c = :leaveDay], 'Future day: only the leave is recorded');
        Assert.areEqual(emps.size(), [SELECT COUNT() FROM Attendance__c WHERE Attendance_Date__c = :holiday AND Attendance_Status__c = 'Holiday']);
        Assert.areEqual(emps.size(), [SELECT COUNT() FROM Attendance__c WHERE Attendance_Date__c = :weekend AND Attendance_Status__c = 'Weekly Off']);
    }

    // Batch updates open records: forgotten check-out is flagged, open day on leave becomes On Leave
    @isTest
    static void batchUpdatesOpenRecords() {
        List<Employee__c> emps = [SELECT Id, Salesforce_User__c, Salesforce_User__r.IsActive FROM Employee__c];
        Employee__c e = LamsTestFactory.emp('lemp');
        Employee__c e2 = LamsTestFactory.emp('lemp2');
        Date past = LamsTestFactory.pastWorkday();
        insert LamsTestFactory.attendance(e2.Id, past, 'Present', 9, null); // checked in, never checked out
        Date leaveDay = LamsTestFactory.nextWorkday();
        LamsTestFactory.approvedLeave(e.Id, LamsTestFactory.leaveType('Unpaid Leave'), leaveDay);
        insert new Attendance__c(Employee__c = e.Id, Attendance_Date__c = leaveDay, Attendance_Status__c = 'Absent'); // open day, no check-in

        Test.startTest();
        new AttendanceBatch(past).execute(null, emps);
        new AttendanceBatch(leaveDay).execute(null, emps);
        Test.stopTest();

        Assert.isTrue(AttendanceBatch.lastErrors.isEmpty(), String.join(AttendanceBatch.lastErrors, ' | '));
        Assert.isTrue([SELECT Needs_Review__c FROM Attendance__c WHERE Employee__c = :e2.Id AND Attendance_Date__c = :past].Needs_Review__c);
        Assert.areEqual('On Leave', [SELECT Attendance_Status__c FROM Attendance__c WHERE Employee__c = :e.Id AND Attendance_Date__c = :leaveDay].Attendance_Status__c);
    }

    // Half-day leave: left open on the day (second-half arrival), recorded on the next day's run if no attendance
    @isTest
    static void batchWaitsForHalfDayLeave() {
        Attendance_Settings__c s = Attendance_Settings__c.getOrgDefaults();
        s.Working_Days__c = 'Sun,Mon,Tue,Wed,Thu,Fri,Sat'; // today is a working day whatever the date
        update s;
        Employee__c e = LamsTestFactory.emp('lemp');
        List<Employee__c> emps = [SELECT Id, Salesforce_User__c, Salesforce_User__r.IsActive FROM Employee__c WHERE Id = :e.Id];
        AttendanceBatch.testHalfLeave.add(e.Id);
        Date past = Date.today().addDays(-1);
        Test.startTest();
        new AttendanceBatch(Date.today()).execute(null, emps);
        new AttendanceBatch(past).execute(null, emps);
        Test.stopTest();
        Assert.areEqual(0, [SELECT COUNT() FROM Attendance__c WHERE Employee__c = :e.Id AND Attendance_Date__c = TODAY], 'Still open today');
        Attendance__c a = [SELECT Attendance_Status__c, Needs_Review__c FROM Attendance__c WHERE Employee__c = :e.Id AND Attendance_Date__c = :past];
        Assert.areEqual('Absent', a.Attendance_Status__c, 'Only half was approved leave');
        Assert.isTrue(a.Needs_Review__c, 'HR decides how to count the day');
    }

    @isTest
    static void schedulerQueuesTheJob() {
        Test.startTest();
        Id jobId = System.schedule('LAMS Attendance Test', '0 0 23 * * ?', new AttendanceBatch(1)); // previous-day run
        Test.stopTest();
        Assert.areEqual(1, [SELECT COUNT() FROM CronTrigger WHERE Id = :jobId]);
    }
}