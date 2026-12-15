import { LightningElement, api } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import scaffold from '@salesforce/apex/ReformApi.scaffold';
import saveStructure from '@salesforce/apex/ReformApi.saveStructure';
import isStored from '@salesforce/apex/ReformApi.isStored';

// A saved structure is deployed as metadata, which finishes a few seconds later: ask this often, this many times.
const WAIT_MS = 2000;
const WAIT_TRIES = 30;

/**
 * Any object on one screen: name it, and a navigator draws it with what it looks up to and what
 * looks up to it, a step or two out, from the schema (ReformApi.scaffold). Nothing is stored until
 * the person saves the structure under a name; then a Reform Navigator can show it by that name,
 * and it can be edited: filters, labels, stored blueprints over its nodes, actions.
 *
 * Saving deploys a Reform_Blueprint__mdt record, so the screen waits until it is stored. An org that
 * does not let Unify deploy metadata gets the record as a file to deploy instead.
 */
export default class ReformScaffold extends LightningElement {
    /** The object to start from, by API name. */
    @api objectName;
    /** How far out to draw: one step or two. */
    @api steps = 1;
    @api title;
    @api pageSize = 10;

    busy = false;
    failure;
    // The structure drawn, as JSON text, and the object it was drawn from.
    drawn;
    drawnFrom;
    // One navigator at a time, keyed so that a new drawing replaces it whole.
    drawings = [];
    saveName = '';
    // While a save is deploying, what the person is told; and when the org refused it, why and the file.
    notice;
    refused;

    connectedCallback() {
        if (this.objectName) {
            this.draw();
        }
    }

    get heading() {
        return this.title || 'Any object on one screen';
    }

    get hasDrawing() {
        return !!this.drawn;
    }

    handleObject(event) {
        this.objectName = (event.detail.value || '').trim();
    }

    handleSteps(event) {
        this.steps = Number(event.detail.value) || 1;
    }

    handleSaveName(event) {
        this.saveName = (event.detail.value || '').trim();
    }

    handleDraw() {
        this.draw();
    }

    async draw() {
        if (!this.objectName) {
            this.failure = 'Name an object to draw.';
            return;
        }
        this.busy = true;
        try {
            const structure = await scaffold({ objectName: this.objectName, steps: Number(this.steps) || 1 });
            this.drawn = structure;
            this.drawnFrom = this.objectName;
            this.drawings = [{ key: `${this.objectName}:${this.steps}:${Date.now()}`, structure }];
            this.failure = undefined;
        } catch (error) {
            this.failure = messageOf(error);
        } finally {
            this.busy = false;
        }
    }

    async handleSave() {
        if (!this.saveName) {
            this.failure = 'Give the structure an API name to save it under.';
            return;
        }
        this.busy = true;
        this.failure = undefined;
        this.refused = undefined;
        try {
            const saved = await saveStructure({ apiName: this.saveName, objectName: this.drawnFrom, structure: this.drawn });
            if (!saved.jobId) {
                this.refused = { reason: saved.refusal, fileName: saved.fileName, file: saved.file };
                return;
            }
            this.notice = `Deploying ${saved.name}. This takes a few seconds.`;
            const stored = await waitFor(saved.name);
            this.notice = undefined;
            if (!stored) {
                this.failure = `${saved.name} is still deploying. Setup's Deployment Status shows how it went (${saved.jobId}).`;
                return;
            }
            this.dispatchEvent(
                new ShowToastEvent({
                    title: `Saved as ${saved.name}`,
                    message: 'A Reform Navigator can now show it by that name, and it can be edited and given actions.',
                    variant: 'success'
                })
            );
        } catch (error) {
            this.notice = undefined;
            this.failure = messageOf(error);
        } finally {
            this.busy = false;
        }
    }
}

async function waitFor(name) {
    for (let tries = 0; tries < WAIT_TRIES; tries++) {
        // eslint-disable-next-line no-await-in-loop
        await pause(WAIT_MS);
        // eslint-disable-next-line no-await-in-loop
        if (await isStored({ apiName: name })) {
            return true;
        }
    }
    return false;
}

function pause(ms) {
    return new Promise((resolve) => {
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        setTimeout(resolve, ms);
    });
}

function messageOf(error) {
    if (error && error.body && error.body.message) {
        return error.body.message;
    }
    return (error && error.message) || 'Something went wrong';
}
