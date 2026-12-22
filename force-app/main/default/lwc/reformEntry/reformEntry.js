import { LightningElement, api, wire } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { getPicklistValuesByRecordType } from 'lightning/uiObjectInfoApi';
import { getRecords } from 'lightning/uiRecordApi';
import computeForm from '@salesforce/apex/ReformApi.form';
import computeNamedForm from '@salesforce/apex/ReformApi.formWithNames';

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
const NUMBER_STYLES = { CURRENCY: 'currency', PERCENT: 'percent-fixed' };
const INPUT_SELECTOR = 'lightning-input, lightning-textarea, lightning-combobox, lightning-dual-listbox, lightning-record-picker';

/**
 * A form drawn from a Reform blueprint.
 *
 * The server decides everything: which elements show, what their text says, what each field holds.
 * This component draws that, remembers what the user has changed, and asks again when a field the
 * blueprint's rules or text depend on (a "reactive" field) changes. Nothing is saved until Save.
 *
 * For a record that is stored, only what differs from what is stored is sent, and Save waits until
 * something does: a value typed and typed back is no change. A new record's Save is always there.
 *
 * With `viewFirst`, a stored record is shown as plain values under its label, with an Edit button
 * where the server says the user may save it. Edit opens the inputs; Save and Cancel go back to the
 * values. For a place where records are read more often than changed, such as a navigator.
 *
 * Fires `saved` with { recordId, name } after a save (name: the first two text values, such as a
 * first and last name), and `cancel` when the user backs out. `unsaved` says whether it holds a
 * change that is not saved, for a host about to draw over it.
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
 * In an interview, a lookup can be filled with a record entered elsewhere on the same screen and not
 * saved yet (`choices`). It is drawn as a choice of those records, holds { chosen: key }, and the
 * server puts the record in when it saves them together. "New ..." stays where the lookup can make
 * its record. Such a form fires `entrychange` when what it holds changes, so the host can name its
 * records in the other forms' choices (describe()).
 *
 * A picklist offers the values of the record's record type: the one the user just chose, else the
 * one the server names (the record's own, the blueprint's, or for a new record the one its save
 * will stamp). They come from the UI API. Where the server names none, or the UI API cannot answer
 * (an object it does not support), the server's list of every active value is offered instead. A
 * value the record already holds stays on offer.
 */
export default class ReformEntry extends LightningElement {
    /** The blueprint: a definition, { name } of a stored one, or both. */
    @api blueprint;
    /** Leave the buttons out, for a host that supplies its own and calls save(). */
    @api hideActions = false;
    /** Show a stored record as plain values first, with an Edit button. A new record's form is always open. */
    @api viewFirst = false;

    /**
     * For an interview: lookups filled with a record entered elsewhere on the screen, by field, each
     * a list of { value, label } (value: that record's key). A choice whose record is gone is dropped.
     */
    @api
    get choices() {
        return this.offeredChoices;
    }
    set choices(value) {
        this.offeredChoices = value || undefined;
        const kept = { ...this.changes };
        let dropped = false;
        Object.keys(kept).forEach((field) => {
            const held = kept[field];
            if (held && typeof held === 'object' && 'chosen' in held) {
                const offered = (this.offeredChoices && this.offeredChoices[field]) || [];
                if (!offered.some((choice) => choice.value === held.chosen)) {
                    delete kept[field];
                    dropped = true;
                }
            }
        });
        if (dropped) {
            this.changes = kept;
        }
    }

    offeredChoices;

    view;
    busy = false;
    failure;

    // What the user has changed since the form was loaded or saved, by field API name. A lookup
    // whose record is to be made holds { create: { ...its values } }.
    changes = {};
    // Each field's stored value and type, from the last answer to a request that sent no changes:
    // what a change is measured against.
    baseline = {};
    // With viewFirst: true from Edit until a save or a cancel.
    editingNow = false;
    // What to call each record to be made, by its lookup's API name.
    made = {};
    // What to call each record chosen from a lookup's table, by the lookup's API name.
    picked = {};
    // What to call each record found with a lookup's search, by the lookup's API name, for a host
    // that names the form's records (an interview offers them by name). Asked of the UI API, as the
    // user; a record whose object has no Name field stays unnamed.
    searched = {};
    // The records found with a lookup's search whose names are being asked: { field: { recordId, objectName } }.
    naming = {};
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
    typeValues;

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
            this.editingNow = false;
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
        this.announce();
    }

    /** Shows what the server refused for this record, for a host that saved it with others; nothing clears it. */
    @api
    showRefusal(message) {
        this.failure = message || undefined;
    }

    /**
     * For a host that names this form's records elsewhere: whether a lookup holds a record (or with no
     * field, the form itself), and a name for it where one is known: the record made there, the one
     * picked from a list, or the first text values typed here.
     */
    @api
    describe(field) {
        if (!field) {
            return { holds: true, name: this.typedName };
        }
        const held = this.changes[field];
        const holds = held !== undefined && held !== null && held !== '';
        return { holds, name: holds ? this.made[field] || this.picked[field] || this.searched[field] : undefined };
    }

    get namingRecords() {
        const asked = Object.values(this.naming);
        return asked.length ? asked.map(({ recordId, objectName }) => ({ recordIds: [recordId], optionalFields: [`${objectName}.Name`] })) : undefined;
    }

    @wire(getRecords, { records: '$namingRecords' })
    namedRecords({ data }) {
        if (!data) {
            return;
        }
        const found = {};
        (data.results || []).forEach(({ result }) => {
            const name = result && result.fields && result.fields.Name ? result.fields.Name.value : undefined;
            if (result && name) {
                found[result.id] = name;
            }
        });
        const searched = { ...this.searched };
        Object.keys(this.naming).forEach((field) => {
            if (found[this.naming[field].recordId]) {
                searched[field] = found[this.naming[field].recordId];
            }
        });
        this.searched = searched;
        this.announce();
    }

    // A record found with a lookup's search is named for a host; a lookup emptied forgets its name.
    nameSearched(field, recordId) {
        const naming = { ...this.naming };
        const searched = { ...this.searched };
        delete naming[field];
        delete searched[field];
        const part = this.view ? this.view.parts.find((each) => each.name === field) : undefined;
        if (recordId && part && part.lookupTo) {
            naming[field] = { recordId, objectName: part.lookupTo };
        }
        this.naming = naming;
        this.searched = searched;
    }

    // Tells a host that what the form holds changed.
    announce() {
        this.dispatchEvent(new CustomEvent('entrychange'));
    }

    forgetChanges() {
        this.changes = {};
        this.made = {};
        this.picked = {};
        this.naming = {};
        this.searched = {};
        this.closePick();
    }

    reportValidity() {
        const inputs = [...this.template.querySelectorAll(INPUT_SELECTOR)];
        // Every input is asked, so each shows its own message; only a plain false counts as invalid.
        return inputs.reduce((soFar, input) => input.reportValidity() !== false && soFar, true);
    }

    // What the user changed that is not what the form started from: a stored record's values, a new
    // record's defaults. A value typed and typed back is not among them.
    get differing() {
        const differing = {};
        Object.keys(this.changes).forEach((field) => {
            const stored = this.baseline[field];
            if (!stored || !same(this.changes[field], stored.value, stored.kind)) {
                differing[field] = this.changes[field];
            }
        });
        return differing;
    }

    // What is sent: for a new record everything entered, for a stored one only what differs from
    // what is stored.
    get outgoing() {
        return this.loadedRecordId ? this.differing : { ...this.changes };
    }

    /**
     * Whether the form holds something the user changed and has not saved. For a host that is about
     * to draw over the form, so it can ask first. Opening the form, or typing a value back, is not it.
     */
    @api
    get unsaved() {
        return Object.keys(this.differing).length > 0;
    }

    async compute(save) {
        const request = ++this.latestRequest;
        const values = this.outgoing;
        const sentNone = Object.keys(values).length === 0;
        if (this.loadedRecordId) {
            values.Id = this.loadedRecordId;
        }
        this.busy = true;
        try {
            // With names, the server names each lookup's record, for the values a reader is shown.
            const ask = this.viewFirst ? computeNamedForm : computeForm;
            const view = await ask({ blueprint: this.blueprint, values, save });
            if (request !== this.latestRequest) {
                return undefined;
            }
            this.failure = undefined;
            this.view = view;
            if (save || sentNone) {
                this.baseline = storedIn(view);
            }
            this.aimPicklists();
            if (save) {
                this.forgetChanges();
                this.editingNow = false;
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
        const chosen = this.changes.RecordTypeId;
        const recordType = (typeof chosen === 'string' && chosen) || this.view.recordTypeId || undefined;
        if (recordType !== this.picklistRecordType || this.view.objectName !== this.picklistObject) {
            // The last record type's values no longer apply; with none named, the wire stays quiet.
            this.typeValues = undefined;
        }
        this.picklistObject = this.view.objectName;
        this.picklistRecordType = recordType;
    }

    handleChange(event) {
        const { field, kind, reactive } = event.target.dataset;
        this.changes = { ...this.changes, [field]: valueFrom(event, kind) };
        if (kind === 'REFERENCE') {
            this.nameSearched(field, this.changes[field]);
        }
        this.announce();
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
        this.announce();
    }

    // A record entered elsewhere on the screen, chosen for a lookup.
    handleChoice(event) {
        const field = event.target.dataset.field;
        const chosen = event.detail.value;
        this.changes = { ...this.changes, [field]: chosen ? { chosen } : null };
        this.announce();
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
        this.announce();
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
        if (!this.saveDisabled) {
            this.save();
        }
    }

    handleEdit() {
        this.editingNow = true;
    }

    // With viewFirst, backing out of a stored record goes back to its values as they are stored.
    handleCancel() {
        if (this.viewFirst && this.loadedRecordId) {
            const asked = Object.keys(this.outgoing).length > 0;
            this.forgetChanges();
            this.editingNow = false;
            if (asked) {
                this.compute(false);
            }
        }
        this.dispatchEvent(new CustomEvent('cancel'));
    }

    // A stored record shown as plain values: viewFirst, until Edit.
    get reading() {
        return this.viewFirst === true && !!this.loadedRecordId && !this.editingNow;
    }

    get heading() {
        if (!this.view) {
            return '';
        }
        if (this.reading) {
            return this.view.label;
        }
        return this.view.recordId ? `Edit ${this.view.label}` : `New ${this.view.label}`;
    }

    get showEdit() {
        return this.reading && !this.hideActions && !!this.view && this.view.canEdit === true;
    }

    get showActions() {
        return !this.hideActions && !!this.view && !this.reading;
    }

    // A stored record's Save waits for something that differs from what is stored.
    get saveDisabled() {
        return this.busy || (!!this.loadedRecordId && Object.keys(this.outgoing).length === 0);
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
            .map(({ part, index }) => drawable(part, index, this.changes, this.made, this.picked, this.picking, this.typeValues, this.reading, this.offeredChoices));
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

// Each field's value as the server holds it, with its type.
function storedIn(view) {
    const stored = {};
    (view.parts || []).forEach((part) => {
        if (part.kind === 'FIELD' && part.name) {
            stored[part.name] = { value: part.value, kind: part.dataType };
        }
    });
    return stored;
}

// Whether a value entered is the value stored. Where the two cannot be compared with confidence
// they count as different: a spare write is better than a Save that never comes.
function same(entered, stored, kind) {
    const blank = (value) => value === null || value === undefined || value === '';
    if (blank(entered) || blank(stored)) {
        return blank(entered) && blank(stored);
    }
    if (typeof entered === 'object' || typeof stored === 'object') {
        return false;
    }
    if (kind === 'BOOLEAN') {
        return (entered === true) === (stored === true);
    }
    if (INPUT_TYPES[kind] === 'number') {
        return Number(entered) === Number(stored);
    }
    if (kind === 'MULTIPICKLIST') {
        const sorted = (value) => String(value).split(';').sort().join(';');
        return sorted(entered) === sorted(stored);
    }
    if (kind === 'DATETIME') {
        const [one, other] = [Date.parse(entered), Date.parse(stored)];
        return !Number.isNaN(one) && one === other;
    }
    return String(entered) === String(stored);
}

// How a field's value is shown to a reader. An empty value is shown as nothing, whatever its type.
function readOf(part, type, value, options, isLookup) {
    const empty = value === null || value === undefined || value === '';
    const labelOf = (held) => {
        const option = options.find((each) => each.value === held);
        return option ? option.label : held;
    };
    let kind = 'text';
    let text = empty ? '' : String(value);
    if (type === 'BOOLEAN') {
        kind = 'checkbox';
    } else if (empty) {
        kind = 'text';
    } else if (isLookup) {
        // The server's name for the record; without one (a record the user cannot see by name), a
        // picker that cannot be changed shows what the platform will.
        kind = part.valueName ? 'text' : 'picker';
        text = part.valueName || '';
    } else if (type === 'PICKLIST') {
        text = labelOf(value);
    } else if (type === 'MULTIPICKLIST') {
        text = String(value).split(';').map(labelOf).join('; ');
    } else if (INPUT_TYPES[type] === 'number') {
        kind = 'number';
    } else if (type === 'DATE' || type === 'DATETIME' || type === 'TIME' || type === 'EMAIL' || type === 'PHONE' || type === 'URL') {
        kind = type.toLowerCase();
    } else if (type === 'TEXTAREA') {
        kind = 'longtext';
    }
    return {
        text,
        numberStyle: NUMBER_STYLES[type] || 'decimal',
        isCheckbox: kind === 'checkbox',
        isPicker: kind === 'picker',
        isNumber: kind === 'number',
        isDate: kind === 'date',
        isDateTime: kind === 'datetime',
        isTime: kind === 'time',
        isEmail: kind === 'email',
        isPhone: kind === 'phone',
        isUrl: kind === 'url',
        isLongText: kind === 'longtext'
    };
}

function drawable(part, index, changes, made, picked, picking, typeValues, reading, choices) {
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
    const options = isPicklist || isMultiPicklist ? optionsFor(part, value, typeValues) : part.options || [];
    const choiceOptions = isLookup && choices ? choices[part.name] : undefined;
    const chosenKey = value && typeof value === 'object' && 'chosen' in value ? value.chosen : undefined;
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
        // In an interview: chosen from the records entered on the screen.
        isChoice: !!choiceOptions,
        choiceOptions: choiceOptions || [],
        choiceValue: chosenKey,
        lookupTo: part.lookupTo,
        // A record to be made, or one chosen from a table, is shown as a pill in the picker's place.
        isChosen: isMade || isPicked,
        chosenId: isMade ? 'made' : 'picked',
        chosenName: isMade ? made[part.name] : picked[part.name],
        canMake: isLookup && !!part.createBlueprint && !part.readOnly,
        createLabel: part.createLabel,
        canPick: isLookup && !!part.pickBlueprint && !part.readOnly,
        isPicking: isLookup && picking === part.name,
        options,
        kind: type,
        // A reader is shown the value, not a control.
        isRead: reading && isField,
        read: reading && isField ? readOf(part, type, value, options, isLookup) : undefined,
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
