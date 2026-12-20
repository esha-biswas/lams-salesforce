import { LightningElement } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getToday from '@salesforce/apex/AttendanceController.getToday';
import checkIn from '@salesforce/apex/AttendanceController.checkIn';
import checkOut from '@salesforce/apex/AttendanceController.checkOut';
import getMonth from '@salesforce/apex/AttendanceController.getMonth';

const STATUSES = ['Present', 'Work From Home', 'Half Day', 'On Leave', 'Absent', 'Holiday', 'Weekly Off'];
const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
const COLUMNS = [
    { label: 'Date', fieldName: 'Attendance_Date__c', type: 'date-local' },
    { label: 'Status', fieldName: 'Attendance_Status__c' },
    { label: 'Check-in', fieldName: 'Check_in_Time__c', type: 'date', typeAttributes: { hour: '2-digit', minute: '2-digit' } },
    { label: 'Check-out', fieldName: 'Check_out_Time__c', type: 'date', typeAttributes: { hour: '2-digit', minute: '2-digit' } },
    { label: 'Hours', fieldName: 'Working_Hours__c', type: 'number' },
    { label: 'Review', fieldName: 'flag', cellAttributes: { class: 'slds-text-color_error' } }
];

export default class AttendanceDashboard extends LightningElement {
    columns = COLUMNS;
    today;
    month;
    mode = 'Present';
    modeOptions = [{ label: 'In office', value: 'Present' }, { label: 'Work from home', value: 'Work From Home' }];
    year = new Date().getFullYear();
    monthNo = new Date().getMonth() + 1; // 1-12
    busy = false;
    error;

    connectedCallback() { this.refresh(); }

    async refresh() {
        try {
            this.today = await getToday();
            const m = await getMonth({ year: this.year, month: this.monthNo });
            m.records = m.records.map(r => ({ ...r, flag: r.Needs_Review__c ? 'Needs review' : '' }));
            this.month = m;
            this.error = undefined;
        } catch (e) {
            this.error = e.body?.message || e.message;
        }
    }

    get rec() { return this.today?.record; }
    get statusText() { return this.rec ? this.rec.Attendance_Status__c : (this.today?.dayOff ? 'Day off (holiday or weekly off)' : 'Not checked in'); }
    get canCheckIn() { return this.today && !this.rec; }
    get canCheckOut() { return this.rec?.Check_in_Time__c && !this.rec?.Check_out_Time__c; }
    get checkInDisabled() { return this.busy || !this.canCheckIn; }
    get checkOutDisabled() { return this.busy || !this.canCheckOut; }
    get todayHours() { return this.rec?.Working_Hours__c ?? 0; }
    get shortDay() { return this.rec?.Needs_Review__c; }

    // Monthly summary
    get monthLabel() { return `${MONTHS[this.monthNo - 1]} ${this.year}`; }
    get records() { return this.month?.records || []; }
    get summary() {
        return STATUSES.map(s => ({ label: s, count: this.records.filter(r => r.Attendance_Status__c === s).length }));
    }
    get missing() { return this.month?.missing || []; }
    get hasMissing() { return this.missing.length > 0; }
    get missingCount() { return this.missing.length; }
    get totalHours() { return Number(this.month?.totalHours || 0).toFixed(2); }

    prevMonth() { this.shift(-1); }
    nextMonth() { this.shift(1); }
    shift(step) {
        const d = new Date(this.year, this.monthNo - 1 + step, 1);
        this.year = d.getFullYear();
        this.monthNo = d.getMonth() + 1;
        this.refresh();
    }

    handleMode(e) { this.mode = e.detail.value; }
    doCheckIn() { this.run(() => checkIn({ status: this.mode }), 'Checked in'); }
    doCheckOut() { this.run(() => checkOut(), 'Checked out'); }

    async run(action, title) {
        this.busy = true;
        try {
            await action();
            this.dispatchEvent(new ShowToastEvent({ title, variant: 'success' }));
            await this.refresh();
        } catch (e) {
            this.dispatchEvent(new ShowToastEvent({ title: 'Not saved', message: e.body?.message || e.message, variant: 'error' }));
        } finally {
            this.busy = false;
        }
    }
}