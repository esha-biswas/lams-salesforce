@isTest
private class LeaveApplicationControllerTest {
    @TestSetup
    static void data() { LamsTestFactory.setup(); }

    // Employee submits an unpaid one-day leave through the Week 2 controller
    static Id submitAsEmployee() {
        Id appId;
        System.runAs(LamsTestFactory.user('lemp')) {
            Date d = LamsTestFactory.nextWorkday();
            appId = LeaveApplicationController.submitLeave(LamsTestFactory.leaveType('Unpaid Leave'), d, d, 'Full Day', 'Family event');
        }
        return appId;
    }

    @isTest
    static void employeeSeesTypesBalancesAndPreview() {
        Date d = LamsTestFactory.nextWorkday();
        System.runAs(LamsTestFactory.user('lemp')) {
            Assert.areEqual(2, LeaveApplicationController.getLeaveTypes().size());
            List<LeaveApplicationController.BalanceInfo> b = LeaveApplicationController.getMyBalances(String.valueOf(d.year()));
            Assert.areEqual(1, b.size());
            Assert.isTrue(b[0].available == 12, 'Full balance available');
            Assert.isTrue(LeaveApplicationController.previewDuration(d, d, 'Full Day') == 1, 'One working day');
            Assert.isTrue(LeaveApplicationController.previewDuration(null, d, 'Full Day') == 0, 'No dates gives zero');
        }
    }

    @isTest
    static void previewRejectsBadRanges() {
        Date d = LamsTestFactory.nextWorkday();
        for (Date endDate : new List<Date>{ d.addDays(-1), d.addDays(400) }) {
            try {
                LeaveApplicationController.previewDuration(d, endDate, 'Full Day');
                Assert.fail('Bad range should fail');
            } catch (AuraHandledException e) {
                Assert.isTrue(String.isNotBlank(e.getMessage()));
            }
        }
    }

    @isTest
    static void noEmployeeLinkedShowsError() {
        try {
            LeaveApplicationController.getMyBalances(null); // admin running the test has no employee record
            Assert.fail('Should fail without an employee');
        } catch (AuraHandledException e) {
            Assert.isTrue(e.getMessage().contains('No employee record'), e.getMessage());
        }
    }

    // TC03 and TC05: valid submit goes to Pending; an overlapping one is rejected
    @isTest
    static void submitThenOverlapIsRejected() {
        Id appId = submitAsEmployee();
        Assert.areEqual(LeaveApplicationService.PENDING, [SELECT Status__c FROM Leave_Application__c WHERE Id = :appId].Status__c);
        System.runAs(LamsTestFactory.user('lemp')) {
            Date d = LamsTestFactory.nextWorkday();
            try {
                LeaveApplicationController.submitLeave(LamsTestFactory.leaveType('Unpaid Leave'), d, d, 'Full Day', 'Again');
                Assert.fail('Overlap must be rejected');
            } catch (AuraHandledException e) {
                Assert.isTrue(e.getMessage().contains('overlap'), e.getMessage());
            }
        }
    }

    @isTest
    static void cancelPendingLeave() {
        Id appId = submitAsEmployee();
        Test.startTest();
        LeaveApplicationController.cancelLeave(appId); // run as admin
        Test.stopTest();
        Assert.areEqual(LeaveApplicationService.CANCELLED, [SELECT Status__c FROM Leave_Application__c WHERE Id = :appId].Status__c);
        try {
            LeaveApplicationController.cancelLeave(null);
            Assert.fail('A missing id should fail');
        } catch (AuraHandledException e) {
            Assert.isTrue(String.isNotBlank(e.getMessage()));
        }
    }

    // TC08 through the Week 2 decide method, with its input checks
    @isTest
    static void managerApprovesWithChecks() {
        Id appId = submitAsEmployee();
        System.runAs(LamsTestFactory.user('lmgr')) {
            for (String action : new List<String>{ 'Maybe', 'Reject' }) {
                try {
                    LeaveApplicationController.decide(appId, action, '');
                    Assert.fail('Invalid action or missing reason should fail');
                } catch (AuraHandledException e) {
                    Assert.isTrue(String.isNotBlank(e.getMessage()));
                }
            }
            Test.startTest();
            LeaveApplicationController.decide(appId, 'Approve', 'Enjoy your break');
            Test.stopTest();
        }
        Assert.areEqual(LeaveApplicationService.APPROVED, [SELECT Status__c FROM Leave_Application__c WHERE Id = :appId].Status__c);
    }

    @isTest
    static void otherEmployeeCannotDecide() {
        Id appId = submitAsEmployee();
        System.runAs(LamsTestFactory.user('lemp2')) {
            try {
                LeaveApplicationController.decide(appId, 'Approve', '');
                Assert.fail('Only the approver may decide');
            } catch (AuraHandledException e) {
                Assert.isTrue(e.getMessage().contains('not waiting for your approval'), e.getMessage());
            }
        }
    }
}