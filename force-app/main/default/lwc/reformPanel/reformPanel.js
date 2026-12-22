import { LightningElement, api } from 'lwc';

/**
 * A blueprint's table and form together: the list, with New, Edit and Delete, and the form in its
 * place while a record is being entered.
 *
 * On a record page, set "parent field" to the lookup that points at the page's record. The panel
 * then lists only that record's children and files new ones under it: a related list drawn from a
 * blueprint.
 *
 * When the form offers to make the record a lookup points at ("New Person" beside a Contact lookup),
 * the panel shows that record's own form in its place, and hands what was entered back to the form,
 * which saves both together.
 *
 * When the user asks for New in a lookup's table to choose from, the panel shows that record's form
 * the same way, but the record is saved there, on its own, and the lookup is filled with it. A user
 * is made this way: it is a setup object, and cannot be saved with an ordinary record.
 *
 * A host that shows several panels hears `saved` and `deleted` (each with { recordId }) when a record
 * of this one was saved or deleted, and calls refresh() on the others: what a save changes, a share
 * made by a trigger or a total, may be what another list shows. Before it draws over a panel, such
 * a host reads `unsaved`: whether a form open here holds a change that is not saved.
 */
export default class ReformPanel extends LightningElement {
    /** API name of a stored blueprint. */
    @api blueprintName;
    /** A blueprint definition, for a parent component that builds one; laid over the stored one if both are given. */
    @api blueprint;
    /** A lookup on the blueprint's object to fix to this page's record. */
    @api parentField;
    /** Set by a record page. */
    @api recordId;
    @api pageSize = 10;
    @api title;
    /** Open rows here, not on their record pages: the panel passes on the list's `open` event. */
    @api openInPlace = false;
    /** A user whose access the list shows beside each row (the access lens; see reformList). */
    @api lensUserId;
    /** Interviews the list offers beside New, each { name, label }; the list's `offer` is passed on. */
    @api offers;

    entering = false;
    enteringId;
    // The record being entered for one of the form's lookups: { field, blueprint, useLabel, savedFirst }.
    // A record saved first (New in a lookup's table) is saved by its own form, not with this one.
    making;

    built;
    builtFrom;

    // The blueprint the children are given. It is built once per set of inputs, so the children are
    // not handed a new object on every render.
    get definition() {
        const from = JSON.stringify([this.blueprintName, this.blueprint, this.parentField, this.recordId]);
        if (from !== this.builtFrom) {
            const definition = this.blueprint ? JSON.parse(JSON.stringify(this.blueprint)) : {};
            if (this.blueprintName && !definition.name) {
                definition.name = this.blueprintName;
            }
            if (this.parentField && this.recordId) {
                definition.parameters = [...(definition.parameters || []), { name: this.parentField, fixedValue: this.recordId }];
            }
            this.built = definition;
            this.builtFrom = from;
        }
        return this.built;
    }

    get configured() {
        return !!this.blueprintName || !!this.blueprint;
    }

    handleOpen(event) {
        this.dispatchEvent(new CustomEvent('open', { detail: event.detail }));
    }

    handleNew() {
        this.enteringId = undefined;
        this.entering = true;
    }

    handleEdit(event) {
        this.enteringId = event.detail.recordId;
        this.entering = true;
    }

    /**
     * Whether a form open here holds something the user changed and has not saved: the record being
     * entered, or one being entered for a lookup of it. For a host about to draw over the panel.
     */
    @api
    get unsaved() {
        return [...this.template.querySelectorAll('c-reform-entry')].some((entry) => entry.unsaved === true);
    }

    /** Loads the list again, when the list is what is showing: for a host, when something else changed its records. */
    @api
    refresh() {
        const list = this.template.querySelector('c-reform-list');
        return list ? list.refresh() : Promise.resolve();
    }

    // Saved or cancelled: back to the list, which loads afresh.
    handleDone() {
        this.entering = false;
        this.enteringId = undefined;
        this.making = undefined;
    }

    // Saved: back to the list, and the host is told.
    handleSaved(event) {
        this.handleDone();
        this.dispatchEvent(new CustomEvent('saved', { detail: event.detail }));
    }

    handleDeleted(event) {
        this.dispatchEvent(new CustomEvent('deleted', { detail: event.detail }));
    }

    handleOffer(event) {
        this.dispatchEvent(new CustomEvent('offer', { detail: event.detail }));
    }

    get entryClass() {
        return this.making ? 'slds-hide' : '';
    }

    handleMake(event) {
        const { field, blueprint, label } = event.detail;
        const noun = (label || 'record').replace(/^New /, '').toLowerCase();
        this.making = { field, blueprint, useLabel: `Use this ${noun}` };
    }

    get makingSavedFirst() {
        return !!this.making && this.making.savedFirst === true;
    }

    handleNewPicked(event) {
        const { field, blueprint } = event.detail;
        this.making = { field, blueprint, savedFirst: true };
    }

    // The record made from a lookup's table is saved: the form's lookup takes it.
    handleMadeSaved(event) {
        const { recordId, name } = event.detail;
        this.template.querySelector('[data-id="entry"]').usePickedRecord(this.making.field, recordId, name);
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
        this.template.querySelector('[data-id="entry"]').useNewRecord(this.making.field, collected.values, collected.summary);
        this.making = undefined;
    }
}
