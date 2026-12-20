import { LightningElement, wire } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getLeaveTypes from '@salesforce/apex/LeaveDashboardController.getLeaveTypes';
import previewLeave from '@salesforce/apex/LeaveDashboardController.previewLeave';
import submitLeave from '@salesforce/apex/LeaveDashboardController.submitLeave';

const HALF_DAY = 'Half Day';

export default class LeaveApplicationForm extends LightningElement {
    types = [];
    typeId;
    startDate;
    endDate;
    durationType = 'Full Day';
    reason = '';
    files = [];
    preview = { duration: 0, pending: 0 };
    saving = false;
    touched = false;
    serverError;
    durationOptions = [{ label: 'Full Day', value: 'Full Day' }, { label: 'Half Day', value: HALF_DAY }];
    acceptedFormats = ['.pdf', '.png', '.jpg', '.jpeg', '.doc', '.docx'];

    @wire(getLeaveTypes)
    wiredTypes({ data, error }) {
        if (data) this.types = data;
        if (error) this.serverError = error.body?.message;
    }

    get typeOptions() { return this.types.map(t => ({ label: t.Name, value: t.Id })); }
    get selectedType() { return this.types.find(t => t.Id === this.typeId); }
    get isPaid() { return this.selectedType?.Is_Paid__c === true; }
    get isUnpaid() { return !!this.selectedType && !this.isPaid; }
    get isHalfDay() { return this.durationType === HALF_DAY; }
    get today() { return new Date().toLocaleDateString('en-CA'); } // YYYY-MM-DD in local time
    get remaining() { return (this.preview.available ?? 0) - (this.preview.pending ?? 0); }
    get hasBalanceInfo() { return this.isPaid && this.preview.available != null; }
    get noBalance() { return this.isPaid && this.preview.available === null; }

    // Client-side checks shown before submission
    get problems() {
        const p = [];
        if (!this.typeId) p.push('Select a leave type.');
        if (!this.startDate || !this.endDate) p.push('Select start and end dates.');
        if (this.startDate && this.startDate < this.today) p.push('Start Date cannot be earlier than today.');
        if (this.startDate && this.endDate && this.endDate < this.startDate) p.push('End Date cannot be earlier than Start Date.');
        if (this.startDate && this.endDate && this.preview.duration <= 0) p.push('Leave duration must be greater than zero (weekends and holidays are excluded).');
        if (this.noBalance) p.push('No leave balance is set up for this leave type and year.');
        if (this.hasBalanceInfo && this.preview.duration > this.remaining) p.push(`Insufficient leave balance: only ${this.remaining} day(s) available.`);
        if (!this.reason.trim()) p.push('Enter a reason for leave.');
        return p;
    }
    get hasProblems() { return this.problems.length > 0; }
    get showProblems() { return this.touched && this.hasProblems; } // only after the user starts

    handleType(e) { this.touched = true; this.typeId = e.detail.value; this.refresh(); }
    handleStart(e) {
        this.touched = true;
        this.startDate = e.detail.value;
        if (!this.endDate) this.endDate = this.startDate; // default end date to start date
        this.refresh();
    }
    handleEnd(e) { this.touched = true; this.endDate = e.detail.value; this.refresh(); }
    handleDuration(e) {
        this.durationType = e.detail.value;
        this.refresh();
    }
    handleReason(e) { this.reason = e.detail.value || ''; }
    handleRemoveFile(e) { this.files = this.files.filter(f => f.id !== e.target.name); } // file stays only in the user's own Files
    handleUpload(e) { this.files = [...this.files, ...e.detail.files.map(f => ({ id: f.documentId, name: f.name }))]; }

    async refresh() {
        this.serverError = undefined;
        if (!this.startDate) return;
        try {
            this.preview = await previewLeave({ typeId: this.typeId, startDate: this.startDate, endDate: this.endDate, durationType: this.durationType });
        } catch (e) {
            this.serverError = e.body?.message || e.message;
        }
    }

    async handleSubmit() {
        this.touched = true;
        if (this.hasProblems) return;
        this.saving = true;
        this.serverError = undefined;
        try {
            await submitLeave({ typeId: this.typeId, startDate: this.startDate, endDate: this.endDate, durationType: this.durationType,
                reason: this.reason, documentIds: this.files.map(f => f.id) });
            this.dispatchEvent(new ShowToastEvent({ title: 'Leave submitted', message: 'Your request was sent to your manager.', variant: 'success' }));
            this.dispatchEvent(new CustomEvent('submitted'));
            this.reset();
        } catch (e) {
            this.serverError = e.body?.message || e.message; // server rules: overlap, balance, inactive...
        } finally {
            this.saving = false;
        }
    }

    handleCancel() { this.reset(); this.dispatchEvent(new CustomEvent('cancel')); }

    reset() {
        this.typeId = this.startDate = this.endDate = undefined;
        this.durationType = 'Full Day';
        this.reason = '';
        this.files = [];
        this.preview = { duration: 0, pending: 0 };
        this.touched = false;
    }
}