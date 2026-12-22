import { LightningElement, api } from 'lwc';
import LightningConfirm from 'lightning/confirm';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import saveApplication from '@salesforce/apex/ReformApi.saveApplication';

const LEAVING = 'What you entered here is not saved, and leaving loses it. Leave?';

/**
 * An interview: several records entered on one screen and saved together, all of them or none (the
 * Reform application; ReformApplication on the server, structure.js for how it is declared).
 *
 * It begins with the start record's form. Under it, each step is a heading with Add, and each record
 * added is its node's form, with the steps under that step nested beneath it. A lookup the step
 * chooses is drawn as a choice of the records entered at the step it chooses from, as soon as they
 * are entered: a deal's contact among the company's people. A lookup that can make its record
 * ("New Person") shows that record's form in place, as a panel does, and the record is made with the
 * rest. Nothing is written until Save, which sends every form at once; what the server refuses is
 * shown on the form it belongs to, and everything typed stays.
 *
 * Fires `saved` with { startId } once everything is saved, and `cancel` when the person backs out
 * (asked first when something was entered). `unsaved` says whether anything was entered, for a host
 * about to draw over it.
 */
export default class ReformApplication extends LightningElement {
    /** The stored structure the interview is declared in: the server reads the declaration from it. */
    @api structureName;
    /** The interview as structure.js reads it: { name, label, start, steps }. */
    @api application;
    /** The structure's nodes, by name, as structure.js reads them: each step's form is its node's blueprint. */
    @api nodes;
    /** Laid over the start's blueprint: the place a list files its New under, [{ name, fixedValue }]. */
    @api parameters;

    // Every record entered: { key, step, parent }, in the order they were added.
    records = [];
    counter = 0;
    // The record whose lookup is making its record: { key, field, blueprint, useLabel, savedFirst }.
    making;
    // Raised when a form's content changes, so the choices that name its records are drawn again.
    named = 0;
    failure;
    busy = false;

    connectedCallback() {
        if (this.application && !this.records.length) {
            this.records = [{ key: this.nextKey(), step: this.application.start, parent: undefined }];
        }
    }

    nextKey() {
        this.counter += 1;
        return `r${this.counter}`;
    }

    get title() {
        return this.application ? this.application.label : '';
    }

    stepNamed(name) {
        return this.application.steps.find((step) => step.name === name);
    }

    // The steps drawn under a record of this step: those whose `under` names it.
    stepsUnder(stepName) {
        return this.application.steps.filter((step) => step.under && step.under.step === stepName);
    }

    // A step's form: its node's blueprint, with the start's place laid over it, and the lookup the
    // interview fills (field) hidden, since the record it takes is the one above it on this screen.
    definitionOf(step) {
        const node = this.nodes[step.node];
        const blueprint = typeof node.blueprint === 'string' ? { name: node.blueprint } : JSON.parse(JSON.stringify(node.blueprint));
        const parameters = [...(blueprint.parameters || [])];
        if (step.name === this.application.start) {
            parameters.push(...(this.parameters || []));
        }
        if (step.field) {
            parameters.push({ name: step.field, hidden: true, required: false });
        }
        blueprint.parameters = parameters;
        return blueprint;
    }

    //* What is drawn

    // The records and the step headings, in the order they are drawn: each record, then each step
    // under it with its own records, at any depth.
    get items() {
        // eslint-disable-next-line no-unused-expressions
        this.named;
        if (!this.application || !this.nodes) {
            return [];
        }
        const drawn = [];
        const start = this.records.find((record) => !record.parent);
        if (start) {
            this.drawRecord(start, 0, drawn);
        }
        return drawn;
    }

    drawRecord(record, depth, drawn) {
        const step = this.stepNamed(record.step);
        const making = this.making && this.making.key === record.key ? this.making : undefined;
        drawn.push({
            key: record.key,
            isRecord: true,
            canRemove: !!record.parent,
            style: indent(depth),
            definition: this.definitionFor(record.key, step),
            choices: this.choicesFor(step),
            entryClass: making ? 'slds-hide' : '',
            making,
            makingSavedFirst: !!making && making.savedFirst === true
        });
        this.stepsUnder(step.name).forEach((under) => {
            const below = this.records.filter((each) => each.step === under.name && each.parent === record.key);
            drawn.push({
                key: `${record.key}:${under.name}`,
                isStep: true,
                style: indent(depth + 1),
                label: under.label || this.labelOf(under.node),
                least: under.least ? `At least ${under.least}` : '',
                parent: record.key,
                step: under.name
            });
            below.forEach((child) => this.drawRecord(child, depth + 2, drawn));
        });
    }

    // One definition per record, kept, so a form is not handed a new object on every render.
    definitions = {};

    definitionFor(key, step) {
        if (!this.definitions[key]) {
            this.definitions[key] = this.definitionOf(step);
        }
        return this.definitions[key];
    }

    labelOf(alias) {
        const node = this.nodes[alias];
        return (node && (node.label || (typeof node.blueprint === 'object' && node.blueprint.label))) || alias;
    }

    // The lookups a step chooses, each with the records entered at the step it chooses from that
    // hold something there, named as their forms can name them.
    choicesFor(step) {
        const fields = Object.keys(step.choose || {});
        if (!fields.length) {
            return undefined;
        }
        const choices = {};
        fields.forEach((field) => {
            const source = step.choose[field];
            const from = this.stepNamed(source.step);
            const noun = this.labelOf(from.node);
            choices[field] = this.records
                .filter((record) => record.step === source.step)
                .map((record, index) => ({ record, index, said: this.describe(record.key, source.lookup) }))
                .filter(({ said }) => said.holds)
                .map(({ record, index, said }) => ({
                    value: record.key,
                    label: said.name ? `${said.name} (${noun} ${index + 1})` : `${noun} ${index + 1}`
                }));
        });
        return choices;
    }

    describe(key, field) {
        const entry = this.entryFor(key);
        if (!entry) {
            return { holds: !field, name: undefined };
        }
        return entry.describe(field) || { holds: false };
    }

    entryFor(key) {
        return this.template.querySelector(`c-reform-entry[data-key="${key}"]`);
    }

    // A form's content changed: the choices that name its records are worked out again.
    handleEntryChange() {
        this.named += 1;
    }

    //* Adding and removing

    handleAdd(event) {
        const { parent, step } = event.currentTarget.dataset;
        this.records = [...this.records, { key: this.nextKey(), step, parent }];
    }

    // A record goes with every record under it; a choice that named one is dropped by its form.
    handleRemove(event) {
        const key = event.currentTarget.dataset.key;
        const gone = new Set([key]);
        let grew = true;
        while (grew) {
            grew = false;
            this.records.forEach((record) => {
                if (record.parent && gone.has(record.parent) && !gone.has(record.key)) {
                    gone.add(record.key);
                    grew = true;
                }
            });
        }
        this.records = this.records.filter((record) => !gone.has(record.key));
        if (this.making && gone.has(this.making.key)) {
            this.making = undefined;
        }
        this.named += 1;
    }

    //* A record made from a lookup, as a panel makes one

    handleMake(event) {
        const key = event.currentTarget.dataset.key;
        const { field, blueprint, label } = event.detail;
        const noun = (label || 'record').replace(/^New /, '').toLowerCase();
        this.making = { key, field, blueprint, useLabel: `Use this ${noun}` };
    }

    handleNewPicked(event) {
        const key = event.currentTarget.dataset.key;
        const { field, blueprint } = event.detail;
        this.making = { key, field, blueprint, savedFirst: true };
    }

    handleMadeSaved(event) {
        const { recordId, name } = event.detail;
        this.entryFor(this.making.key).usePickedRecord(this.making.field, recordId, name);
        this.making = undefined;
    }

    handleMakeBack() {
        this.making = undefined;
    }

    handleMakeUse() {
        const collected = this.template.querySelector('[data-id="made-entry"]').collect();
        if (!collected) {
            return;
        }
        this.entryFor(this.making.key).useNewRecord(this.making.field, collected.values, collected.summary);
        this.making = undefined;
    }

    //* Saving

    /** Whether anything was entered, for a host about to draw over the interview. */
    @api
    get unsaved() {
        return this.records.length > 1 || [...this.template.querySelectorAll('c-reform-entry')].some((entry) => entry.unsaved === true);
    }

    // Steps that need more records under a record than it has, as one sentence.
    get tooFew() {
        const missing = [];
        this.application.steps
            .filter((step) => step.least > 0)
            .forEach((step) => {
                this.records
                    .filter((parent) => parent.step === step.under.step)
                    .forEach((parent) => {
                        const count = this.records.filter((record) => record.step === step.name && record.parent === parent.key).length;
                        if (count < step.least) {
                            missing.push(`${step.label || this.labelOf(step.node)}: add at least ${step.least}`);
                        }
                    });
            });
        return [...new Set(missing)].join('. ');
    }

    async handleSave() {
        if (this.making) {
            this.failure = 'Finish the record you are making first: use it, or go back.';
            return;
        }
        const tooFew = this.tooFew;
        const sent = [];
        let complete = true;
        this.records.forEach((record) => {
            const entry = this.entryFor(record.key);
            entry.showRefusal(undefined);
            const collected = entry.collect();
            if (!collected) {
                complete = false;
                return;
            }
            sent.push({ key: record.key, step: record.step, parent: record.parent, values: collected.values });
        });
        if (!complete || tooFew) {
            this.failure = [tooFew, complete ? '' : 'Some fields need a value, or a different one: each is marked.'].filter((each) => each).join(' ');
            return;
        }
        this.failure = undefined;
        this.busy = true;
        try {
            const outcome = await saveApplication({
                structureName: this.structureName,
                application: this.application.name,
                entered: JSON.stringify({ parameters: this.parameters || [], records: sent })
            });
            if (outcome.saved) {
                this.dispatchEvent(new ShowToastEvent({ title: `${this.title}: saved`, variant: 'success' }));
                this.dispatchEvent(new CustomEvent('saved', { detail: { startId: outcome.startId } }));
                return;
            }
            const refused = outcome.refused || {};
            Object.keys(refused).forEach((key) => {
                const entry = this.entryFor(key);
                if (entry) {
                    entry.showRefusal(refused[key]);
                }
            });
            const count = Object.keys(refused).length;
            this.failure = `Nothing was saved: ${count === 1 ? 'one form says' : `${count} forms say`} what to change.`;
        } catch (error) {
            this.failure = messageOf(error);
        } finally {
            this.busy = false;
        }
    }

    async handleCancel() {
        if (this.unsaved && (await LightningConfirm.open({ label: 'Unsaved changes', message: LEAVING, theme: 'warning' })) !== true) {
            return;
        }
        this.dispatchEvent(new CustomEvent('cancel'));
    }
}

function indent(depth) {
    return `margin-left: ${depth * 1.5}rem`;
}

function messageOf(error) {
    if (error && error.body && error.body.message) {
        return error.body.message;
    }
    return (error && error.message) || 'Something went wrong';
}
