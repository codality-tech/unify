import { LightningElement, api } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import LightningConfirm from 'lightning/confirm';
import listPage from '@salesforce/apex/ReformApi.table';
import removeRecord from '@salesforce/apex/ReformApi.remove';
import recordAccess from '@salesforce/apex/ReformApi.recordAccess';
import { lensOf } from 'c/reformLens';

const COLUMN_TYPES = {
    CURRENCY: 'currency',
    DOUBLE: 'number',
    INTEGER: 'number',
    LONG: 'number',
    PERCENT: 'percent',
    BOOLEAN: 'boolean',
    DATE: 'date-local',
    DATETIME: 'date',
    EMAIL: 'email',
    PHONE: 'phone',
    URL: 'url'
};
const DATETIME_FORMAT = { year: 'numeric', month: 'short', day: '2-digit', hour: '2-digit', minute: '2-digit' };
// How long to wait after a key in the search box before asking the server, so typing is not a request per key.
const SEARCH_DELAY = 300;

/**
 * A table drawn from a Reform blueprint: its columns, the records its filters allow, a page at a
 * time. Offers New, Edit and Delete only where the blueprint and the user's permissions allow them.
 *
 * Each row can be opened on its record page, so a list on a record page leads down to the next one.
 * A column the blueprint marks `open` is a link to the record its path reaches, and the row's Open
 * goes there too: a list of junction rows leads to the records they link, not to the rows. With
 * openInPlace, nothing leaves the page: the first column that opens a record (or the first column)
 * is a button, and Open fires `open` for the host to move to the record.
 * Fires `new` when the user asks for a new record and `edit` with { recordId } for an existing one.
 * Deleting is done here, after the user confirms, and fires `deleted` with { recordId }, so a host
 * that shows other lists can load them again.
 *
 * A search box above the table narrows it to the records the server's search finds for the term
 * (two characters or more), within the blueprint's own filters. hideSearch leaves it out.
 *
 * Given a lens user, the first column says what that user can do with each row's record: the record
 * the row opens, when it opens another (a junction row is controlled by its parent, so its own
 * access says little). It is asked again for every page, search and user, and an answer to an
 * earlier question is dropped.
 */
export default class ReformList extends NavigationMixin(LightningElement) {
    /** The blueprint: a definition, { name } of a stored one, or both. */
    @api blueprint;
    /** Records per page. */
    @api pageSize = 10;
    /**
     * Open a row here, not on its record page: the list fires `open` with { recordId, openId, name }
     * (the row, the record its open column links to, and the name shown) for a host that moves to it.
     */
    @api openInPlace = false;
    /**
     * At most this many columns, the first ones, for a narrow place: the record a navigator shows
     * above the one it is on. Opening in place, the column a person clicks is always kept.
     */
    @api columnLimit;
    /** What the row's Open action is called: "Choose" for a list a lookup's record is picked from. */
    @api openLabel = 'Open';
    /** Leave the search box out, for a narrow place such as a navigator's record above. */
    @api hideSearch = false;
    /**
     * Interviews offered beside New, each { name, label }: choosing one fires `offer` with { name }.
     * Drawn only where New is, since an interview begins with a record of the list's own kind; one
     * that begins with another kind says for itself whether it may be made (`allowed`).
     */
    @api offers;

    /**
     * A user to see the rows as (the access lens): each row says what they can do with its record.
     * Needs the Reform Access Lens permission.
     */
    @api
    get lensUserId() {
        return this.lensUser;
    }
    set lensUserId(value) {
        const changed = (value || undefined) !== this.lensUser;
        this.lensUser = value || undefined;
        if (changed && this.view) {
            this.loadLens();
        }
    }

    view;
    busy = false;
    failure;
    lensUser;
    // The lens's answer for the rows shown: level by record Id.
    lens = {};
    lensFailure;
    lensAsked = 0;
    skip = 0;
    // The term the table is narrowed by, once the user stops typing.
    searchTerm = '';
    searchTimer;

    connectedCallback() {
        this.load();
    }

    disconnectedCallback() {
        window.clearTimeout(this.searchTimer);
    }

    /** Puts the cursor in the search box, for a host that opens the list to choose from it. */
    @api
    focusSearch() {
        const box = this.template.querySelector('[data-id="search"]');
        if (box) {
            box.focus();
        }
    }

    /** Loads the current page again. */
    @api
    refresh() {
        return this.load();
    }

    async load() {
        this.busy = true;
        try {
            // A page size set in markup arrives as text.
            const pageSize = Number(this.pageSize) || undefined;
            const search = this.searchTerm || undefined;
            this.view = await listPage({ blueprint: this.blueprint, pageSize, skip: this.skip, search });
            this.failure = undefined;
        } catch (error) {
            this.failure = messageOf(error);
        } finally {
            this.busy = false;
        }
        await this.loadLens();
    }

    // What the lens user can do with the rows shown. Nothing is asked without a user or rows.
    async loadLens() {
        const asked = ++this.lensAsked;
        const userId = this.lensUser;
        const recordIds = userId ? [...new Set(this.rows.map((row) => row.openId || row.Id))] : [];
        if (!recordIds.length) {
            this.lens = {};
            this.lensFailure = undefined;
            return;
        }
        try {
            const levels = await recordAccess({ userId, recordIds });
            if (asked === this.lensAsked) {
                this.lens = levels || {};
                this.lensFailure = undefined;
            }
        } catch (error) {
            if (asked === this.lensAsked) {
                this.lens = {};
                this.lensFailure = messageOf(error);
            }
        }
    }

    // Columns the blueprint got right. Each takes a safe key, since a path such as Account.Name
    // has a dot in it.
    get usableColumns() {
        if (!this.view) {
            return [];
        }
        return this.view.columns
            .filter((column) => !(column.problems || []).length)
            .map((column, index) => ({ ...column, key: `c${index}` }));
    }

    // Opening in place, the column a person clicks: the first that opens a record, else the first.
    get linkKey() {
        const columns = this.usableColumns;
        const opening = columns.find((column) => column.opens);
        return (opening || columns[0] || {}).key;
    }

    // The columns drawn: all that are usable, or the first few when the list is limited.
    get shownColumns() {
        const columns = this.usableColumns;
        const limit = Number(this.columnLimit) || 0;
        if (limit <= 0) {
            return columns;
        }
        const linkKey = this.openInPlace ? this.linkKey : undefined;
        return columns.filter((column, index) => index < limit || column.key === linkKey);
    }

    get columns() {
        const linkKey = this.openInPlace ? this.linkKey : undefined;
        const drawn = this.shownColumns.map((column) => {
            if (column.key === linkKey) {
                // Clicking the name opens the row in place, as the row's Open does.
                return {
                    label: column.label,
                    fieldName: column.key,
                    type: 'button',
                    typeAttributes: { label: { fieldName: column.key }, name: 'open', variant: 'base' }
                };
            }
            if (column.opens && !this.openInPlace) {
                // A link to the record the column opens, showing the column's value.
                return {
                    label: column.label,
                    fieldName: `${column.key}_link`,
                    type: 'url',
                    typeAttributes: { label: { fieldName: column.key }, target: '_self' }
                };
            }
            const type = COLUMN_TYPES[column.dataType] || 'text';
            const definition = { label: column.label, fieldName: column.key, type };
            if (column.dataType === 'DATETIME') {
                definition.typeAttributes = DATETIME_FORMAT;
            }
            return definition;
        });
        const actions = [{ label: this.openLabel || 'Open', name: 'open' }];
        if (this.view && this.view.canEdit) {
            actions.push({ label: 'Edit', name: 'edit' });
        }
        if (this.view && this.view.canDelete) {
            actions.push({ label: 'Delete', name: 'delete' });
        }
        drawn.push({ type: 'action', typeAttributes: { rowActions: actions } });
        if (this.lensUser) {
            drawn.unshift({
                label: 'Their access',
                fieldName: 'lensText',
                type: 'text',
                initialWidth: 170,
                cellAttributes: { iconName: { fieldName: 'lensIcon' }, class: { fieldName: 'lensTone' } }
            });
        }
        return drawn;
    }

    get rows() {
        if (!this.view) {
            return [];
        }
        const columns = this.usableColumns;
        return this.view.rows.map((row) => {
            const drawn = { Id: row.Id };
            columns.forEach((column) => {
                const value = row[column.name];
                // The platform stores 25 for 25%; the table's percent type wants 0.25.
                drawn[column.key] = column.dataType === 'PERCENT' && typeof value === 'number' ? value / 100 : value;
                if (column.opens) {
                    const target = row[column.opens];
                    drawn[`${column.key}_link`] = target ? `/${target}` : undefined;
                    // The first column that opens a record decides where the row's Open goes.
                    if (target && !drawn.openId) {
                        drawn.openId = target;
                    }
                }
            });
            if (this.lensUser) {
                const shown = lensOf(this.lens[drawn.openId || drawn.Id]);
                drawn.lensText = shown.text;
                drawn.lensIcon = shown.icon;
                drawn.lensTone = shown.tone;
            }
            return drawn;
        });
    }

    get problems() {
        if (!this.view) {
            return [];
        }
        const found = [...(this.view.problems || [])];
        this.view.columns.forEach((column, index) => {
            (column.problems || []).forEach((problem) => found.push(`Column ${index + 1}: ${problem}`));
        });
        return found;
    }

    get hasProblems() {
        return this.problems.length > 0;
    }

    get heading() {
        return this.view ? `${this.view.pluralLabel} (${this.view.total})` : '';
    }

    get isEmpty() {
        return !!this.view && this.view.total === 0;
    }

    get hasRows() {
        return !!this.view && this.view.rows.length > 0;
    }

    get canCreate() {
        return !!this.view && this.view.canCreate;
    }

    get range() {
        if (!this.hasRows) {
            return '';
        }
        return `${this.view.skip + 1}–${this.view.skip + this.view.rows.length} of ${this.view.total}`;
    }

    get onFirstPage() {
        return this.skip === 0;
    }

    get onLastPage() {
        return !this.view || this.view.skip + this.view.rows.length >= this.view.total;
    }

    get showPaging() {
        return !!this.view && this.view.total > this.view.pageSize;
    }

    get showSearch() {
        return !this.hideSearch;
    }

    get emptyText() {
        return this.searchTerm ? 'Nothing matches the search.' : 'Nothing to show yet.';
    }

    // A new term goes back to the first page, after a pause in the typing.
    handleSearch(event) {
        const term = ((event.detail && event.detail.value) || '').trim();
        window.clearTimeout(this.searchTimer);
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        this.searchTimer = window.setTimeout(() => {
            if (term === this.searchTerm) {
                return;
            }
            this.searchTerm = term;
            this.skip = 0;
            this.load();
        }, SEARCH_DELAY);
    }

    handleNew() {
        this.dispatchEvent(new CustomEvent('new'));
    }

    get offered() {
        const offers = this.view && Array.isArray(this.offers) ? this.offers : [];
        return offers.filter((offer) => (offer.allowed === undefined ? this.canCreate : offer.allowed));
    }

    handleOffer(event) {
        this.dispatchEvent(new CustomEvent('offer', { detail: { name: event.currentTarget.dataset.name } }));
    }

    handlePrevious() {
        this.skip = Math.max(0, this.skip - this.view.pageSize);
        this.load();
    }

    handleNext() {
        this.skip += this.view.pageSize;
        this.load();
    }

    async handleRowAction(event) {
        const { action, row } = event.detail;
        if (action.name === 'open' && this.openInPlace) {
            const name = this.linkKey ? row[this.linkKey] : undefined;
            this.dispatchEvent(new CustomEvent('open', { detail: { recordId: row.Id, openId: row.openId, name } }));
        } else if (action.name === 'open') {
            // A row of a junction object opens the record its open column links to, not itself.
            const recordId = row.openId || row.Id;
            this[NavigationMixin.Navigate]({ type: 'standard__recordPage', attributes: { recordId, actionName: 'view' } });
        } else if (action.name === 'edit') {
            this.dispatchEvent(new CustomEvent('edit', { detail: { recordId: row.Id } }));
        } else if (action.name === 'delete') {
            await this.remove(row.Id);
        }
    }

    async remove(recordId) {
        const confirmed = await LightningConfirm.open({
            label: `Delete ${this.view.label}`,
            message: 'It will go to the Recycle Bin.',
            theme: 'warning'
        });
        if (!confirmed) {
            return;
        }
        this.busy = true;
        try {
            await removeRecord({ blueprint: this.blueprint, recordId });
            this.dispatchEvent(new ShowToastEvent({ title: `${this.view.label} deleted`, variant: 'success' }));
            this.dispatchEvent(new CustomEvent('deleted', { detail: { recordId } }));
            // Deleting the last row of a page leaves nothing to show there.
            if (this.view.rows.length === 1 && this.skip > 0) {
                this.skip = Math.max(0, this.skip - this.view.pageSize);
            }
            await this.load();
        } catch (error) {
            this.failure = messageOf(error);
            this.busy = false;
        }
    }
}

function messageOf(error) {
    if (error && error.body && error.body.message) {
        return error.body.message;
    }
    return (error && error.message) || 'Something went wrong';
}
