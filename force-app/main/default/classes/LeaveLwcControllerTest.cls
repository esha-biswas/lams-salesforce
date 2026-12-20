@isTest
private class LeaveLwcControllerTest {
    @TestSetup
    static void data() { LamsTestFactory.setup(); }

    // Employee submits an unpaid one-day leave through the controller
    static Id submitAsEmployee() {
        Id appId;
        System.runAs(LamsTestFactory.user('lemp')) {
            Date d = LamsTestFactory.nextWorkday();
            appId = LeaveDashboardController.submitLeave(LamsTestFactory.leaveType('Unpaid Leave'), d, d, 'Full Day', 'Family event', null);
        }
        return appId;
    }

    @isTest
    static void dashboardShowsMyData() {
        insert new Holiday__c(Name = 'Future Holiday', Holiday_Date__c = Date.today().addDays(30), Holiday_L__c = 'National', Active_Inactive__c = true);
        System.runAs(LamsTestFactory.user('lemp')) {
            Map<String, Object> d = LeaveDashboardController.getDashboard();
            Assert.areEqual(LamsTestFactory.emp('lemp').Id, ((Employee__c) d.get('employee')).Id);
            Assert.areEqual(1, ((List<Leave_Balance__c>) d.get('balances')).size());
            Assert.areEqual(1, ((List<Holiday__c>) d.get('holidays')).size());
            Assert.areEqual(2, LeaveDashboardController.getLeaveTypes().size());
        }
    }

    @isTest
    static void previewShowsDurationAndBalance() {
        Date d = LamsTestFactory.nextWorkday();
        Id casual = LamsTestFactory.leaveType('Casual Leave');
        System.runAs(LamsTestFactory.user('lemp')) {
            Map<String, Object> p = LeaveDashboardController.previewLeave(casual, d, d, 'Full Day');
            Assert.isTrue((Decimal) p.get('duration') == 1, 'One working day');
            Assert.isTrue((Decimal) p.get('available') == 12, 'Full balance available');
            Assert.isTrue((Decimal) LeaveDashboardController.previewLeave(casual, d, d, 'Half Day').get('duration') == 0.5, 'Half day');
        }
    }

    @isTest
    static void submitWithFileGoesToManager() {
        Date d = LamsTestFactory.nextWorkday();
        Id appId;
        System.runAs(LamsTestFactory.user('lemp')) {
            ContentVersion cv = new ContentVersion(Title = 'Ticket', PathOnClient = 'ticket.pdf', VersionData = Blob.valueOf('test'));
            insert cv;
            Id docId = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id].ContentDocumentId;
            Test.startTest();
            appId = LeaveDashboardController.submitLeave(LamsTestFactory.leaveType('Unpaid Leave'), d, d, 'Full Day', 'Travel', new List<Id>{ docId });
            Test.stopTest();
        }
        Leave_Application__c a = [SELECT Status__c, Manager_User__c FROM Leave_Application__c WHERE Id = :appId];
        Assert.areEqual(LeaveApplicationService.PENDING, a.Status__c);
        Assert.areEqual(LamsTestFactory.user('lmgr').Id, a.Manager_User__c);
        Assert.areEqual(1, [SELECT COUNT() FROM ContentDocumentLink WHERE LinkedEntityId = :appId]);
    }

    @isTest
    static void invalidLeaveShowsMessage() {
        Date d = LamsTestFactory.nextWorkday();
        System.runAs(LamsTestFactory.user('lemp')) {
            try {
                LeaveDashboardController.submitLeave(LamsTestFactory.leaveType('Casual Leave'), d, d.addDays(-1), 'Full Day', 'Bad dates', null);
                Assert.fail('End before start should fail');
            } catch (AuraHandledException e) {
                Assert.isTrue(String.isNotBlank(e.getMessage()));
            }
        }
        Assert.areEqual(0, [SELECT COUNT() FROM Leave_Application__c], 'Nothing saved');
    }

    @isTest
    static void managerSeesAndApproves() {
        Id appId = submitAsEmployee();
        Date d = LamsTestFactory.nextWorkday();
        System.runAs(LamsTestFactory.user('lmgr')) {
            Assert.areEqual(1, ManagerApprovalController.getPendingRequests().size());
            Assert.areEqual(1, ManagerApprovalController.getTeamLeaves(d.toStartOfMonth(), d.toStartOfMonth().addMonths(1).addDays(-1)).size());
            Test.startTest();
            ManagerApprovalController.decide(appId, true, '');
            Test.stopTest();
        }
        Leave_Application__c a = [SELECT Status__c, Approval_Date__c FROM Leave_Application__c WHERE Id = :appId];
        Assert.areEqual(LeaveApplicationService.APPROVED, a.Status__c);
        Assert.isNotNull(a.Approval_Date__c);
    }

    @isTest
    static void rejectNeedsComments() {
        Id appId = submitAsEmployee();
        System.runAs(LamsTestFactory.user('lmgr')) {
            try {
                ManagerApprovalController.decide(appId, false, ' ');
                Assert.fail('Reject without comments should fail');
            } catch (AuraHandledException e) {
                Assert.isTrue(e.getMessage().contains('mandatory'), e.getMessage());
            }
            ManagerApprovalController.decide(appId, false, 'Team is short that day');
        }
        Leave_Application__c a = [SELECT Status__c, Manager_Comments__c FROM Leave_Application__c WHERE Id = :appId];
        Assert.areEqual(LeaveApplicationService.REJECTED, a.Status__c);
        Assert.areEqual('Team is short that day', a.Manager_Comments__c);
    }

    // Unauthorised users: another employee cannot see or decide the request (TC14)
    @isTest
    static void otherEmployeeIsBlocked() {
        Id appId = submitAsEmployee();
        System.runAs(LamsTestFactory.user('lemp2')) {
            Assert.areEqual(0, [SELECT COUNT() FROM Leave_Application__c WHERE Id = :appId WITH USER_MODE]);
            try {
                ManagerApprovalController.decide(appId, true, '');
                Assert.fail('Only the approver may decide');
            } catch (AuraHandledException e) {
                Assert.isTrue(e.getMessage().contains('not waiting for your approval'), e.getMessage());
            }
        }
    }

    @isTest
    static void missingInputsAreRejected() {
        try {
            ManagerApprovalController.getTeamLeaves(null, null);
            Assert.fail('Dates are required');
        } catch (AuraHandledException e) {
            Assert.isTrue(e.getMessage().contains('required'));
        }
        try {
            LeaveDashboardController.getDashboard(); // admin has no employee record
            Assert.fail('Should fail without an employee');
        } catch (AuraHandledException e) {
            Assert.isTrue(e.getMessage().contains('No employee record'));
        }
    }
}