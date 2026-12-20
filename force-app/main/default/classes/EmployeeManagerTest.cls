@IsTest
private class EmployeeManagerTest {
    static User mk(String alias) {
        Profile p = [SELECT Id FROM Profile WHERE Name = 'System Administrator' LIMIT 1]; // admin can read every object
        return new User(Alias = alias, LastName = alias, Email = alias + '@lams-test.com', ProfileId = p.Id,
            Username = alias + '.' + System.currentTimeMillis() + '@lams-test.com', EmailEncodingKey = 'UTF-8',
            LanguageLocaleKey = 'en_US', LocaleSidKey = 'en_US', TimeZoneSidKey = 'Asia/Kolkata');
    }
    static Employee__c emp(String name, String email, Id mgrId, Id userId) {
        return new Employee__c(Name = name, Email__c = email, Department__c = 'IT', Joining_Date__c = Date.today().addYears(-1),
            Employee_Status__c = 'Active', Manager__c = mgrId, Salesforce_User__c = userId);
    }
    @IsTest
    static void managerUserIsCopiedAndRefreshed() {
        User u1 = mk('mgrA');
        User u2 = mk('mgrB');
System.runAs(new User(Id = UserInfo.getUserId())) { insert new List<User>{u1, u2}; }        Employee__c boss = emp('Boss', 'boss@lams-test.com', null, u1.Id);
        insert boss;
        Employee__c worker = emp('Worker', 'worker@lams-test.com', boss.Id, null);
        insert worker;
        Assert.areEqual(u1.Id, [SELECT Manager_User__c FROM Employee__c WHERE Id = :worker.Id].Manager_User__c, 'Copied on insert');
        boss.Salesforce_User__c = u2.Id;
        update boss;
        Assert.areEqual(u2.Id, [SELECT Manager_User__c FROM Employee__c WHERE Id = :worker.Id].Manager_User__c, 'Refreshed when the manager gets a new user');
    }
}