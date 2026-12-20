import { LightningElement } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getPendingRequests from '@salesforce/apex/ManagerApprovalController.getPendingRequests';
import getTeamLeaves from '@salesforce/apex/ManagerApprovalController.getTeamLeaves';
import decide from '@salesforce/apex/ManagerApprovalController.decide';

const COLUMNS = [
    { label: 'Number', fieldName: 'Leave_Application_Number__c' },
    { label: 'Employee', fieldName: 'employee' },
    { label: 'Leave Type', fieldName: 'type' },
    { label: 'Start', fieldName: 'Start_Date__c', type: 'date-local' },
    { label: 'End', fieldName: 'End_Date__c', type: 'date-local' },
    { label: 'Days', fieldName: 'Leave_Duration__c', type: 'number' },
    { type: 'button', typeAttributes: { label: 'View', name: 'view', variant: 'base' } }
];
const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
const pad = n => String(n).padStart(2, '0');

export default class ManagerApprovalDashboard extends LightningElement {
    columns = COLUMNS;
    weekdays = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
    requests = [];
    selected;
    comments = '';
    busy = false;
    error;
    filterEmployee = '';
    filterType = '';
    filterDate;
    calYear = new Date().getFullYear();
    calMonth = new Date().getMonth(); // 0-based
    teamLeaves = [];

    connectedCallback() {
        this.loadRequests();
        this.loadCalendar();
    }

    async loadRequests() {
        try {
            const rows = await getPendingRequests();
            this.requests = rows.map(r => ({ ...r, employee: r.Employee__r?.Name, type: r.Leave_Type__r?.Name }));
            this.error = undefined;
        } catch (e) {
            this.error = e.body?.message || e.message;
        }
    }

    // Filter options come from the loaded requests
    options(field, idField) {
        const seen = new Map();
        this.requests.forEach(r => seen.set(r[idField], r[field]));
        return [{ label: 'All', value: '' }, ...[...seen].map(([value, label]) => ({ label, value }))];
    }
    get employeeOptions() { return this.options('employee', 'Employee__c'); }
    get typeOptions() { return this.options('type', 'Leave_Type__c'); }

    get filtered() {
        return this.requests.filter(r =>
            (!this.filterEmployee || r.Employee__c === this.filterEmployee) &&
            (!this.filterType || r.Leave_Type__c === this.filterType) &&
            (!this.filterDate || (r.Start_Date__c <= this.filterDate && r.End_Date__c >= this.filterDate)));
    }
    get hasRequests() { return this.filtered.length > 0; }

    handleEmployee(e) { this.filterEmployee = e.detail.value; }
    handleType(e) { this.filterType = e.detail.value; }
    handleDate(e) { this.filterDate = e.detail.value; }
    clearFilters() { this.filterEmployee = ''; this.filterType = ''; this.filterDate = null; }

    handleRowAction(e) {
        this.selected = e.detail.row;
        this.comments = '';
    }
    closeDetails() { this.selected = undefined; }
    handleComments(e) { this.comments = e.detail.value || ''; }

    approve() { this.act(true); }
    reject() {
        if (!this.comments.trim()) { // mandatory before calling Apex
            this.toast('Comments required', 'Enter a reason before rejecting.', 'error');
            return;
        }
        this.act(false);
    }

    async act(isApprove) {
        this.busy = true;
        try {
            await decide({ appId: this.selected.Id, approve: isApprove, comments: this.comments });
            this.toast(isApprove ? 'Approved' : 'Rejected', `${this.selected.Leave_Application_Number__c} was ${isApprove ? 'approved' : 'rejected'}.`, 'success');
            this.selected = undefined;
            await this.loadRequests();
            await this.loadCalendar();
        } catch (e) {
            this.toast('Action failed', e.body?.message || e.message, 'error');
        } finally {
            this.busy = false;
        }
    }

    // Team calendar
    get monthLabel() { return `${MONTHS[this.calMonth]} ${this.calYear}`; }
    prevMonth() { this.shiftMonth(-1); }
    nextMonth() { this.shiftMonth(1); }
    shiftMonth(step) {
        const d = new Date(this.calYear, this.calMonth + step, 1);
        this.calYear = d.getFullYear();
        this.calMonth = d.getMonth();
        this.loadCalendar();
    }

    async loadCalendar() {
        const last = new Date(this.calYear, this.calMonth + 1, 0).getDate();
        const base = `${this.calYear}-${pad(this.calMonth + 1)}`;
        try {
            this.teamLeaves = await getTeamLeaves({ fromDate: `${base}-01`, toDate: `${base}-${pad(last)}` });
        } catch (e) {
            this.error = e.body?.message || e.message;
        }
    }

    get calendarCells() {
        const cells = [];
        const firstDay = new Date(this.calYear, this.calMonth, 1).getDay();
        const days = new Date(this.calYear, this.calMonth + 1, 0).getDate();
        for (let i = 0; i < firstDay; i++) cells.push({ key: `blank${i}`, cls: 'cell blank', items: [] });
        for (let d = 1; d <= days; d++) {
            const iso = `${this.calYear}-${pad(this.calMonth + 1)}-${pad(d)}`;
            const items = this.teamLeaves
                .filter(l => l.Start_Date__c <= iso && l.End_Date__c >= iso)
                .map(l => ({ key: l.Id + iso, name: l.Employee__r?.Name, cls: l.Status__c === 'Approved' ? 'chip approved' : 'chip pending' }));
            cells.push({ key: iso, day: d, cls: 'cell', items });
        }
        return cells;
    }

    toast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }
}