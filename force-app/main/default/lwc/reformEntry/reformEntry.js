import { LightningElement, api, wire } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { getObjectInfo, getPicklistValuesByRecordType } from 'lightning/uiObjectInfoApi';
import computeForm from '@salesforce/apex/ReformApi.form';

// How long to wait after a change before asking the server again, so typing is not a request per key.
const RECOMPUTE_DELAY = 350;

const INPUT_TYPES = {
    DATE: 'date',
    DATETIME: 'datetime',
    TIME: 'time',
    EMAIL: 'email',
    PHONE: 'tel',
    URL: 'url',
    CURRENCY: 'number',
    DOUBLE: 'number',
    INTEGER: 'number',
    LONG: 'number',
    PERCENT: 'number'
};
const FORMATTERS = { CURRENCY: 'currency', PERCENT: 'percent-fixed' };
const STEPS = { CURRENCY: '0.01', DOUBLE: 'any', PERCENT: 'any', INTEGER: '1', LONG: '1' };
const INPUT_SELECTOR = 'lightning-input, lightning-textarea, lightning-combobox, lightning-dual-listbox, lightning-record-picker';

/**
 * A form drawn from a Reform blueprint.
 *
 * The server decides everything: which elements show, what their text says, what each field holds.
 * This component draws that, remembers what the user has changed, and asks again when a field the
 * blueprint's rules or text depend on (a "reactive" field) changes. Nothing is saved until Save.
 *
 * Fires `saved` with { recordId, name } after a save (name: the first two text values, such as a
 * first and last name), and `cancel` when the user backs out.
 *
 * A lookup whose blueprint element can make its record offers "New ..." beside the picker. That
 * fires `createrecord` with { field, blueprint, label } for the host to collect the new record's
 * values in a form of its own; the host hands them back with useNewRecord(), and they are saved with
 * this record. Nothing is saved before this form's Save.
 *
 * A lookup whose element names a table to pick from offers "Choose from a list". The table is a
 * c-reform-list of that stored blueprint, drawn under the field, and choosing a row fills the lookup.
 * The table offers New when its blueprint and the user allow it. That fires `newrecord` with
 * { field, blueprint, label } for the host to show the new record's form; the record is saved there,
 * on its own and before this one (a user, a setup object, cannot be saved with an ordinary record),
 * and the host hands it back with usePickedRecord().
 *
 * A picklist offers the values of the record's record type: the one the user just chose, else the
 * record's own or the blueprint's (the server says which), else the default the UI API reports for
 * the user (their profile's; a new record can still be saved under another, see the README). They come from
 * the UI API; where it cannot answer (an object it does not support), the server's list of every
 * active value is offered instead. A value the record already holds stays on offer.
 */
export default class ReformEntry extends LightningElement {
    /** The blueprint: a definition, { name } of a stored one, or both. */
    @api blueprint;
    /** Leave the buttons out, for a host that supplies its own and calls save(). */
    @api hideActions = false;

    view;
    busy = false;
    failure;

    // What the user has changed since the form was loaded or saved, by field API name. A lookup
    // whose record is to be made holds { create: { ...its values } }.
    changes = {};
    // What to call each record to be made, by its lookup's API name.
    made = {};
    // What to call each record chosen from a lookup's table, by the lookup's API name.
    picked = {};
    // The lookup whose table is open, and the blueprint that table is drawn from.
    picking;
    pickList;
    // True from opening a table until its search box has the cursor.
    focusPick = false;
    loadedRecordId;
    recomputeTimer;
    // Each request gets a number; an answer to anything but the latest is dropped.
    latestRequest = 0;
    connected = false;
    // The object and record type whose picklist values the form offers, and what the UI API says.
    picklistObject;
    picklistRecordType;
    defaultRecordType;
    typeValues;

    @wire(getObjectInfo, { objectApiName: '$picklistObject' })
    wiredObjectInfo({ data }) {
        this.defaultRecordType = data ? data.defaultRecordTypeId : undefined;
        this.aimPicklists();
    }

    @wire(getPicklistValuesByRecordType, { objectApiName: '$picklistObject', recordTypeId: '$picklistRecordType' })
    wiredTypeValues({ data }) {
        // No answer (an object the UI API does not support) leaves the server's list in place.
        this.typeValues = data ? data.picklistFieldValues : undefined;
    }

    /** The record to edit; leave empty for a new one. */
    @api
    get recordId() {
        return this.loadedRecordId;
    }
    set recordId(value) {
        const changed = value !== this.loadedRecordId;
        this.loadedRecordId = value;
        if (changed && this.connected) {
            this.forgetChanges();
            this.compute(false);
        }
    }

    connectedCallback() {
        this.connected = true;
        this.compute(false);
    }

    disconnectedCallback() {
        this.connected = false;
        window.clearTimeout(this.recomputeTimer);
    }

    /** Saves, if every input is valid. Resolves to the saved record's Id, or undefined. */
    @api
    async save() {
        if (!this.reportValidity()) {
            return undefined;
        }
        window.clearTimeout(this.recomputeTimer);
        const saved = await this.compute(true);
        return saved ? saved.recordId : undefined;
    }

    /**
     * The values entered so far and a short name for them, if every input is valid: for a host that
     * collects a record to be made from another form's lookup. Saves nothing.
     */
    @api
    collect() {
        if (!this.reportValidity()) {
            return undefined;
        }
        return { values: { ...this.changes }, summary: this.summary };
    }

    /** Fills a lookup with a record saved elsewhere, such as one made from its table's New. */
    @api
    usePickedRecord(field, recordId, name) {
        this.choose(field, recordId, name);
    }

    /** Makes the record a lookup points at from these values, when this form is saved. */
    @api
    useNewRecord(field, values, summary) {
        this.changes = { ...this.changes, [field]: { create: { ...values } } };
        this.made = { ...this.made, [field]: summary };
    }

    forgetChanges() {
        this.changes = {};
        this.made = {};
        this.picked = {};
        this.closePick();
    }

    reportValidity() {
        const inputs = [...this.template.querySelectorAll(INPUT_SELECTOR)];
        // Every input is asked, so each shows its own message; only a plain false counts as invalid.
        return inputs.reduce((soFar, input) => input.reportValidity() !== false && soFar, true);
    }

    async compute(save) {
        const request = ++this.latestRequest;
        const values = { ...this.changes };
        if (this.loadedRecordId) {
            values.Id = this.loadedRecordId;
        }
        this.busy = true;
        try {
            const view = await computeForm({ blueprint: this.blueprint, values, save });
            if (request !== this.latestRequest) {
                return undefined;
            }
            this.failure = undefined;
            this.view = view;
            this.aimPicklists();
            if (save) {
                this.forgetChanges();
                this.loadedRecordId = view.recordId;
                this.dispatchEvent(new ShowToastEvent({ title: `${view.label} saved`, variant: 'success' }));
                this.dispatchEvent(new CustomEvent('saved', { detail: { recordId: view.recordId, name: this.typedName } }));
            }
            return view;
        } catch (error) {
            if (request === this.latestRequest) {
                this.failure = messageOf(error);
            }
            return undefined;
        } finally {
            if (request === this.latestRequest) {
                this.busy = false;
            }
        }
    }

    // Points the picklist wires at the form's object and the record type whose values it offers.
    aimPicklists() {
        if (!this.view) {
            return;
        }
        this.picklistObject = this.view.objectName;
        const chosen = this.changes.RecordTypeId;
        this.picklistRecordType = (typeof chosen === 'string' && chosen) || this.view.recordTypeId || this.defaultRecordType;
    }

    handleChange(event) {
        const { field, kind, reactive } = event.target.dataset;
        this.changes = { ...this.changes, [field]: valueFrom(event, kind) };
        if (field === 'RecordTypeId') {
            this.aimPicklists();
        }
        if (reactive === 'true') {
            window.clearTimeout(this.recomputeTimer);
            // eslint-disable-next-line @lwc/lwc/no-async-operation
            this.recomputeTimer = window.setTimeout(() => this.compute(false), RECOMPUTE_DELAY);
        }
    }

    handleMake(event) {
        const field = event.target.dataset.field;
        const part = this.view.parts.find((each) => each.name === field);
        this.dispatchEvent(
            new CustomEvent('createrecord', {
                detail: { field, blueprint: { name: part.createBlueprint }, label: part.createLabel }
            })
        );
    }

    // Takes back a record to be made, or one chosen from a table: the lookup holds what it held.
    handleRemoveChosen(event) {
        const field = event.target.dataset.field;
        const changes = { ...this.changes };
        delete changes[field];
        const made = { ...this.made };
        delete made[field];
        const picked = { ...this.picked };
        delete picked[field];
        this.changes = changes;
        this.made = made;
        this.picked = picked;
    }

    // Opens the lookup's table under it, or closes it when it is open. The table may list and, where
    // its blueprint and the user allow, offer New; it does not edit or delete.
    handleOpenPick(event) {
        const field = event.target.dataset.field;
        if (this.picking === field) {
            this.closePick();
            return;
        }
        const part = this.view.parts.find((each) => each.name === field);
        this.pickList = { name: part.pickBlueprint, updateable: false, deleteable: false };
        this.picking = field;
        this.focusPick = true;
    }

    renderedCallback() {
        if (this.focusPick) {
            const list = this.template.querySelector('[data-id="pick-list"]');
            if (list) {
                this.focusPick = false;
                list.focusSearch();
            }
        }
    }

    // A row chosen from the table fills the lookup, as a record picked by search would.
    handlePick(event) {
        const { recordId, name } = event.detail;
        this.choose(event.target.dataset.field, recordId, name);
    }

    // New in the table: the host shows the new record's form and saves it on its own.
    handlePickNew(event) {
        const field = event.target.dataset.field;
        const part = this.view.parts.find((each) => each.name === field);
        this.closePick();
        this.dispatchEvent(
            new CustomEvent('newrecord', {
                detail: { field, blueprint: { name: part.pickBlueprint, updateable: false, deleteable: false }, label: `New ${part.label}` }
            })
        );
    }

    choose(field, recordId, name) {
        this.changes = { ...this.changes, [field]: recordId };
        const made = { ...this.made };
        delete made[field];
        this.made = made;
        this.picked = { ...this.picked, [field]: name || recordId };
        this.closePick();
        const part = this.view ? this.view.parts.find((each) => each.name === field) : undefined;
        if (part && part.reactive) {
            window.clearTimeout(this.recomputeTimer);
            this.compute(false);
        }
    }

    handleClosePick() {
        this.closePick();
    }

    closePick() {
        this.picking = undefined;
        this.pickList = undefined;
    }

    // A short name for what has been entered: the first two text values on show, such as a first
    // and last name.
    get summary() {
        return this.typedName || `New ${this.view ? this.view.label : 'record'}`;
    }

    get typedName() {
        const texts = this.parts
            .filter((part) => part.isInput && part.inputType === 'text' && part.value)
            .slice(0, 2)
            .map((part) => part.value);
        return texts.length ? texts.join(' ') : undefined;
    }

    handleSave() {
        this.save();
    }

    handleCancel() {
        this.dispatchEvent(new CustomEvent('cancel'));
    }

    get heading() {
        if (!this.view) {
            return '';
        }
        return this.view.recordId ? `Edit ${this.view.label}` : `New ${this.view.label}`;
    }

    get showActions() {
        return !this.hideActions && !!this.view;
    }

    // Every mistake in the blueprint, for whoever maintains it.
    get problems() {
        if (!this.view) {
            return [];
        }
        const found = [...(this.view.problems || [])];
        this.view.parts.forEach((part, index) => {
            (part.problems || []).forEach((problem) => found.push(`Element ${index + 1}: ${problem}`));
        });
        return found;
    }

    get hasProblems() {
        return this.problems.length > 0;
    }

    // The parts on show, each with what the template needs to draw it.
    get parts() {
        if (!this.view) {
            return [];
        }
        return this.view.parts
            .map((part, index) => ({ part, index }))
            .filter(({ part }) => part.visible)
            .map(({ part, index }) => drawable(part, index, this.changes, this.made, this.picked, this.picking, this.typeValues));
    }
}

// The choices a picklist offers: the record type's values when the UI API gave them, else the
// server's. A value already held that the record type does not list is kept, so it is not shown blank.
function optionsFor(part, value, typeValues) {
    const given = typeValues && typeValues[part.name];
    if (!given) {
        return part.options || [];
    }
    const offered = given.values.map((each) => ({ label: each.label, value: each.value }));
    const held = typeof value === 'string' && value ? value.split(';') : [];
    held.filter((each) => !offered.some((option) => option.value === each)).forEach((each) => offered.push({ label: each, value: each }));
    return offered;
}

function drawable(part, index, changes, made, picked, picking, typeValues) {
    const type = part.dataType;
    const isField = part.kind === 'FIELD';
    // What the user typed stays on screen while a recompute is in flight.
    const value = isField && part.name in changes ? changes[part.name] : part.value;
    const isLookup = isField && type === 'REFERENCE' && !!part.lookupTo;
    const isPicklist = isField && type === 'PICKLIST';
    const isMultiPicklist = isField && type === 'MULTIPICKLIST';
    const isLongText = isField && type === 'TEXTAREA';
    const isCheckbox = isField && type === 'BOOLEAN';
    const isMade = isLookup && part.name in made;
    const isPicked = isLookup && !isMade && part.name in picked;
    return {
        key: `${index}-${part.name || part.kind}`,
        cellClass: `slds-col slds-size_1-of-1 slds-medium-size_${part.width}-of-12 slds-p-bottom_small`,
        name: part.name,
        label: part.label,
        helpText: part.helpText,
        required: part.required === true,
        readOnly: part.readOnly === true,
        reactive: part.reactive === true ? 'true' : 'false',
        content: part.content,
        value: value === null || value === undefined ? '' : value,
        checked: value === true,
        selected: typeof value === 'string' && value ? value.split(';') : [],
        lookupValue: typeof value === 'string' && value ? value : undefined,
        lookupTo: part.lookupTo,
        // A record to be made, or one chosen from a table, is shown as a pill in the picker's place.
        isChosen: isMade || isPicked,
        chosenId: isMade ? 'made' : 'picked',
        chosenName: isMade ? made[part.name] : picked[part.name],
        canMake: isLookup && !!part.createBlueprint && !part.readOnly,
        createLabel: part.createLabel,
        canPick: isLookup && !!part.pickBlueprint && !part.readOnly,
        isPicking: isLookup && picking === part.name,
        options: isPicklist || isMultiPicklist ? optionsFor(part, value, typeValues) : part.options || [],
        kind: type,
        inputType: INPUT_TYPES[type] || 'text',
        formatter: FORMATTERS[type],
        step: STEPS[type],
        isHeading: part.kind === 'HEADING',
        isRichText: part.kind === 'RICH_TEXT',
        isLookup,
        isPicklist,
        isMultiPicklist,
        isLongText,
        isCheckbox,
        isInput: isField && !isLookup && !isPicklist && !isMultiPicklist && !isLongText && !isCheckbox
    };
}

// The value a change event carries, as the server expects it for the field's type.
function valueFrom(event, kind) {
    if (kind === 'REFERENCE') {
        return event.detail.recordId || null;
    }
    if (kind === 'BOOLEAN') {
        return event.target.checked;
    }
    if (kind === 'MULTIPICKLIST') {
        return (event.detail.value || []).join(';') || null;
    }
    const raw = event.detail && event.detail.value !== undefined ? event.detail.value : event.target.value;
    if (raw === '' || raw === null || raw === undefined) {
        return null;
    }
    return INPUT_TYPES[kind] === 'number' ? Number(raw) : raw;
}

function messageOf(error) {
    if (error && error.body && error.body.message) {
        return error.body.message;
    }
    return (error && error.message) || 'Something went wrong';
}
