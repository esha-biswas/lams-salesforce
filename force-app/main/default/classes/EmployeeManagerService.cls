public without sharing class EmployeeManagerService {
    // Copy each manager's Salesforce user onto their reports
    public static void setManagerUser(List<Employee__c> emps) {
        Set<Id> mgrIds = new Set<Id>();
        for (Employee__c e : emps) if (e.Manager__c != null) mgrIds.add(e.Manager__c);
        Map<Id, Employee__c> mgrs = new Map<Id, Employee__c>([SELECT Id, Salesforce_User__c FROM Employee__c WHERE Id IN :mgrIds]);
        for (Employee__c e : emps) {
            Employee__c m = e.Manager__c == null ? null : mgrs.get(e.Manager__c);
            e.Manager_User__c = m == null ? null : m.Salesforce_User__c;
        }
    }

    // When a manager gets a different user, refresh their reports
    public static void refreshReports(List<Employee__c> emps, Map<Id, Employee__c> oldMap) {
        Set<Id> changed = new Set<Id>();
        for (Employee__c e : emps) if (e.Salesforce_User__c != oldMap.get(e.Id).Salesforce_User__c) changed.add(e.Id);
        if (changed.isEmpty()) return;
        List<Employee__c> reports = [SELECT Id FROM Employee__c WHERE Manager__c IN :changed];
        if (!reports.isEmpty()) update reports;
    }
}