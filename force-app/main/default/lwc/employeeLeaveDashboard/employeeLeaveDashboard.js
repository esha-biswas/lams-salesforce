import { LightningElement } from 'lwc';
import getDashboard from '@salesforce/apex/LeaveDashboardController.getDashboard';

const COLUMNS = [
    { label: 'Number', fieldName: 'Leave_Application_Number__c' },
    { label: 'Leave Type', fieldName: 'type' },
    { label: 'Start', fieldName: 'Start_Date__c', type: 'date-local' },
    { label: 'End', fieldName: 'End_Date__c', type: 'date-local' },
    { label: 'Days', fieldName: 'Leave_Duration__c', type: 'number' },
    { label: 'Status', fieldName: 'status' },
    { label: 'Manager Comments', fieldName: 'Manager_Comments__c', wrapText: true }
];

export default class EmployeeLeaveDashboard extends LightningElement {
    columns = COLUMNS;
    data;
    error;
    loading = true;
    showForm = false;

    connectedCallback() { this.load(); }

    async load() {
        this.loading = true;
        try {
            const d = await getDashboard();
            // Flatten related names so the datatable can show them
            d.applications = d.applications.map(a => ({ ...a, type: a.Leave_Type__r?.Name, status: (a.Status__c || '').replace(/_/g, ' ') }));
            d.balances = d.balances.map(b => ({ ...b, type: b.Leave_Type__r?.Name }));
            this.data = d;
            this.error = undefined;
        } catch (e) {
            this.error = e.body?.message || e.message;
        } finally {
            this.loading = false;
        }
    }

    get emp() { return this.data?.employee; }
    get managerName() { return this.emp?.Manager__r?.Name || 'Not assigned'; }
    get balances() { return this.data?.balances || []; }
    get noBalances() { return this.balances.length === 0; }
    get holidays() { return this.data?.holidays || []; }
    get hasHolidays() { return this.holidays.length > 0; }
    get history() { return this.data?.applications || []; }
    byStatus(s) { return this.history.filter(a => a.Status__c === s); }
    get pending() { return this.byStatus('Pending_Manager_Approval'); }
    get approved() { return this.byStatus('Approved'); }
    get rejected() { return this.byStatus('Rejected'); }
    get pendingLabel() { return `Pending (${this.pending.length})`; }
    get approvedLabel() { return `Approved (${this.approved.length})`; }
    get rejectedLabel() { return `Rejected (${this.rejected.length})`; }
    get historyLabel() { return `All history (${this.history.length})`; }

    openForm() { this.showForm = true; }
    closeForm() { this.showForm = false; }
    handleSubmitted() { this.showForm = false; this.load(); }
}