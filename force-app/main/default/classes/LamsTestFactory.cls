@isTest
public class LamsTestFactory {
    static Id profileId;

    // Users, roles, employees, leave types, balances and settings for Week 3 tests
    public static void setup() {
        System.runAs(new User(Id = UserInfo.getUserId())) {
            createUsers(); // setup objects in their own context (mixed DML rule)
        }
        Employee__c mgr = employee('lmgr', null);
        insert mgr;
        insert new List<Employee__c>{ employee('lemp', mgr.Id), employee('lemp2', mgr.Id), employee('lhr', null) };

        Leave_Type__c casual = new Leave_Type__c(Name = 'Casual Leave', Is_Paid__c = true, Annual_Entitlement__c = 12,
            Maximum_Consecutive_Leave_Days__c = 5, Active_Inactive__c = true);
        Leave_Type__c unpaid = new Leave_Type__c(Name = 'Unpaid Leave', Is_Paid__c = false,
            Maximum_Consecutive_Leave_Days__c = 30, Active_Inactive__c = true);
        insert new List<Leave_Type__c>{ casual, unpaid };

        insert new Attendance_Settings__c(SetupOwnerId = UserInfo.getOrganizationId(), Working_Days__c = 'Mon,Tue,Wed,Thu,Fri',
            Cut_Off_Hour__c = 0, Minimum_Working_Hours__c = 8);

        // Casual balance for every year the tests touch
        Set<Integer> years = new Set<Integer>{ Date.today().year(), nextWorkday().year() };
        List<Leave_Balance__c> bals = new List<Leave_Balance__c>();
        for (Integer y : years) {
            bals.add(new Leave_Balance__c(Employee__c = emp('lemp').Id, Leave_Type__c = casual.Id, Leave_Year__c = String.valueOf(y),
                Opening_Balance__c = 0, Credited_Leave__c = 12, Consumed_Leave__c = 0));
        }
        insert bals;
    }

    static void createUsers() {
        UserRole mgrRole = new UserRole(Name = 'LAMS Test Manager');
        insert mgrRole;
        UserRole empRole = new UserRole(Name = 'LAMS Test Employee', ParentRoleId = mgrRole.Id);
        insert empRole;
        Map<String, User> users = new Map<String, User>{
            'lmgr' => newUser('lmgr', mgrRole.Id), 'lemp' => newUser('lemp', empRole.Id),
            'lemp2' => newUser('lemp2', empRole.Id), 'lhr' => newUser('lhr', null)
        };
        insert users.values();

        Map<String, List<String>> sets = new Map<String, List<String>>{
            'lmgr' => new List<String>{ 'LAMS Employee', 'LAMS Manager' },
            'lemp' => new List<String>{ 'LAMS Employee' },
            'lemp2' => new List<String>{ 'LAMS Employee' },
            'lhr' => new List<String>{ 'LAMS HR Admin' }
        };
        Map<String, Id> ps = new Map<String, Id>();
        for (PermissionSet p : [SELECT Id, Label FROM PermissionSet WHERE Label IN ('LAMS Employee', 'LAMS Manager', 'LAMS HR Admin')]) {
            ps.put(p.Label, p.Id);
        }
        if (ps.size() < 3) throw new IllegalArgumentException('Permission set labels must be LAMS Employee, LAMS Manager and LAMS HR Admin.');
        List<PermissionSetAssignment> psa = new List<PermissionSetAssignment>();
        for (String alias : sets.keySet()) {
            for (String label : sets.get(alias)) psa.add(new PermissionSetAssignment(AssigneeId = users.get(alias).Id, PermissionSetId = ps.get(label)));
        }
        insert psa;
    }

    static User newUser(String alias, Id roleId) {
        if (profileId == null) {
            profileId = [SELECT Id FROM Profile WHERE Name IN ('Minimum Access - Salesforce', 'Standard User') ORDER BY Name LIMIT 1].Id;
        }
        return new User(Alias = alias, LastName = alias, Email = alias + '@lams.test', UserRoleId = roleId, ProfileId = profileId,
            Username = alias + '.' + UserInfo.getOrganizationId() + '@lams.test', TimeZoneSidKey = 'Asia/Kolkata',
            LocaleSidKey = 'en_IN', EmailEncodingKey = 'UTF-8', LanguageLocaleKey = 'en_US');
    }

    static Employee__c employee(String alias, Id managerId) {
        return new Employee__c(Name = 'Test ' + alias, Email__c = alias + '@lams.test', Department__c = 'IT', Designation__c = 'Tester',
            Joining_Date__c = Date.today().addYears(-1), Employee_Status__c = 'Active', Manager__c = managerId, Salesforce_User__c = user(alias).Id);
    }

    public static User user(String alias) {
        return [SELECT Id FROM User WHERE Email = :alias + '@lams.test' LIMIT 1];
    }

    public static Employee__c emp(String alias) {
        return [SELECT Id, Salesforce_User__c FROM Employee__c WHERE Email__c = :alias + '@lams.test' LIMIT 1];
    }

    public static Id leaveType(String name) {
        return [SELECT Id FROM Leave_Type__c WHERE Name = :name LIMIT 1].Id;
    }

    public static Date pastWorkday() {
        Date d = Date.today().addDays(-1);
        while (!AttendanceService.isWorkingDay(d)) d = d.addDays(-1);
        return d;
    }

    public static Date nextWorkday() {
        Date d = Date.today().addDays(1);
        while (LeaveApplicationService.isWeekend(d)) d = d.addDays(1);
        return d;
    }

    public static Date nextWeekend() {
        Date d = Date.today().addDays(1);
        while (!LeaveApplicationService.isWeekend(d)) d = d.addDays(1);
        return d;
    }

    // Attendance with check-in/out times on the given date
    public static Attendance__c attendance(Id empId, Date d, String status, Integer inHour, Integer outHour) {
        return new Attendance__c(Employee__c = empId, Attendance_Date__c = d, Attendance_Status__c = status,
            Check_In_Time__c = inHour == null ? null : Datetime.newInstance(d, Time.newInstance(inHour, 0, 0, 0)),
            Check_Out_Time__c = outHour == null ? null : Datetime.newInstance(d, Time.newInstance(outHour, 0, 0, 0)));
    }

    // Uses the Week 2 path: insert as Draft (auto-submitted), then approve the work item
    public static Leave_Application__c approvedLeave(Id empId, Id typeId, Date d) {
        Leave_Application__c a = new Leave_Application__c(Employee__c = empId, Leave_Type__c = typeId, Start_Date__c = d, End_Date__c = d,
            Leave_Duration_Type__c = 'Full Day', Reason_For_Leave__c = 'Test leave', Status__c = LeaveApplicationService.DRAFT);
        insert a;
        Approval.ProcessWorkitemRequest r = new Approval.ProcessWorkitemRequest();
        r.setWorkitemId([SELECT Id FROM ProcessInstanceWorkitem WHERE ProcessInstance.TargetObjectId = :a.Id LIMIT 1].Id);
        r.setAction('Approve');
        Approval.process(r);
        return a;
    }
}