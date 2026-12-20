trigger EmployeeTrigger on Employee__c (before insert, before update, after update) {
    if (Trigger.isBefore) EmployeeManagerService.setManagerUser((List<Employee__c>) Trigger.new);
    else EmployeeManagerService.refreshReports((List<Employee__c>) Trigger.new, (Map<Id, Employee__c>) Trigger.oldMap);
}