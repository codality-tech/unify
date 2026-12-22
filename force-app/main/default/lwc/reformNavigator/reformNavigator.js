import { LightningElement, api } from 'lwc';
import LightningConfirm from 'lightning/confirm';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import loadStructure from '@salesforce/apex/ReformApi.structure';
import listPage from '@salesforce/apex/ReformApi.table';
import lensAllowed from '@salesforce/apex/ReformApi.lensAllowed';
import recordAccess from '@salesforce/apex/ReformApi.recordAccess';
import runAction from '@salesforce/apex/ReformApi.runAction';
import { lensOf, LENS_USERS } from 'c/reformLens';
import { read, fill, nameColumnFor, copied } from './structure';

// What the person is asked before a form's unsaved changes are drawn over.
const LEAVING = 'What you changed here is not saved, and leaving this place loses it. Leave?';
const RELOADING = 'What you changed here is not saved, and loading this place again loses it. Load it again?';
const runningOver = (label) => `${label} works on the record as it is stored, and what you changed here and have not saved is lost. Go on?`;

/**
 * A whole data model on one screen, drawn from a structure of Reform blueprints (see structure.js).
 *
 * It shows one place at a time: a record of one node, as plain values with an Edit button that opens
 * its form (where the person may change it); above it the records it
 * belongs to (its parents, one per edge up); beside it the records that belong to it (a list per
 * edge down, with New and Edit as the child's blueprint allows). Opening any of those moves here,
 * on this screen, and the trail at the top goes back to any step. With no record yet (an app
 * page), it starts with the start node's list.
 *
 * A record saved or deleted in one list loads the place's other lists again, and the button beside
 * the trail draws the whole place afresh, for what a job or another person changed.
 *
 * On a record page it starts at that record: at the start node given, or else at the first node
 * whose blueprint lists the record.
 *
 * The structure is given whole (`structure`, an object or JSON text) or stored on a blueprint
 * record and named (`structureName`). Every form and list is Reform's own, run as the user.
 *
 * For a holder of the Reform Access Lens permission, "See access as" takes an active user, and then
 * every list shows what that user can do with each row's record, and the record here says the same:
 * a sharing design checked on the real records, one place at a time.
 *
 * A node's actions are buttons on its record (structure.js): each runs an invocable action, Apex or
 * a flow, for the record here, after a question when the action asks one, and then the place is
 * drawn afresh, or the record the action made is opened. They run only from a stored structure. An
 * action with a `showWhen` rule is drawn only on a record that meets it, asked of the server each
 * time the place is drawn.
 *
 * An edge can offer an interview beside its list's New (an application of the structure): several
 * records entered on one screen and saved together (c-reform-application). It takes the place's
 * room while it is open, the trail stays, and once it is saved the navigator moves to what it made:
 * the record the list's row opens, as a click on that row would. One that starts at the record the
 * rows open takes values from the place's own fields, and is offered to whoever may make that
 * record, whether or not they may make the row. Only from a stored structure.
 *
 * A form here that holds something typed and not saved, the record's own or one a list has open, is
 * not drawn over without a question: moving on, loading the place again and running an action each
 * ask first. Leaving the page itself (another tab, the browser's own back) is out of its reach.
 */
export default class ReformNavigator extends LightningElement {
    /** The API name of a stored blueprint that holds the structure. */
    @api structureName;
    /** The structure itself, for a page or a parent component that has it; wins over the name. */
    @api structure;
    /** The node to start at; the structure's own start when empty. */
    @api startNode;
    @api pageSize = 10;
    @api title;
    /** Set by a record page. */
    @api recordId;

    shape;
    trail = [];
    // What was read for the place shown: the Ids of the records its edges up point at, by field.
    parents = {};
    // And for each of its node's actions that has a showWhen rule, whether this record meets it.
    offers = [];
    // For each node an interview starts at that is not its list's own, whether this person may make one.
    startable = {};
    notes = [];
    failure;
    busy = false;
    // Raised to draw the place afresh (after a save, a move, an action), so every form and list reloads.
    version = 0;
    // Each move gets a number; an answer to anything but the latest is dropped.
    latestMove = 0;
    // The access lens: whether this person may use it, the user chosen, and that user's level here.
    lensAvailable = false;
    lensUserId;
    hereLevel;
    hereAsked = 0;
    // The interview open at this place: { key, edgeIndex, application, parameters }.
    interview;

    async connectedCallback() {
        this.offerLens();
        this.busy = true;
        try {
            const given = this.structure;
            const hasGiven = given !== undefined && given !== null && given !== '';
            if (!hasGiven && !this.structureName) {
                this.failure = 'Choose a structure for this navigator.';
                return;
            }
            this.shape = read(hasGiven ? given : await loadStructure({ name: this.structureName }));
            await this.begin();
        } catch (error) {
            this.failure = messageOf(error);
        } finally {
            this.busy = false;
        }
    }

    //* Moving

    async begin() {
        const first = this.startNode && this.shape.nodes[this.startNode] ? this.startNode : this.shape.start;
        if (!first) {
            return;
        }
        if (this.recordId) {
            const node = await this.nodeHolding(this.recordId, first);
            if (node) {
                await this.arrive([], { node, recordId: this.recordId });
                return;
            }
            this.notes = ['This record is not in any place of the structure, so it starts at the beginning.'];
        }
        await this.arrive([], { node: first, recordId: undefined });
    }

    // The first node, the start node first, whose blueprint lists this record.
    async nodeHolding(recordId, first) {
        const aliases = [first, ...Object.keys(this.shape.nodes).filter((alias) => alias !== first)];
        for (const alias of aliases) {
            try {
                // eslint-disable-next-line no-await-in-loop
                const view = await listPage({ blueprint: this.reader(alias, recordId, []), pageSize: 1, skip: 0 });
                if (view && view.rows && view.rows.length) {
                    return alias;
                }
            } catch (error) {
                // A node that cannot list this record is not where it is; try the next.
            }
        }
        return undefined;
    }

    // Moves to a place: the trail before it, then the place, with what its edges up point at read.
    // With `keeping`, the place is read again but its forms and lists stay as they are drawn, and
    // the lists that are showing load again: for when a form here still holds something typed.
    async arrive(before, step, keeping = false) {
        const move = ++this.latestMove;
        this.busy = true;
        let parents = {};
        let offers = [];
        let startable = {};
        let name = step.name;
        try {
            if (step.recordId) {
                // Asked beside the read below; it answers for every rule and never rejects.
                const asked = this.offersAt(step);
                const starting = this.startableFrom(step);
                const fields = [...new Set(this.edgesUp(step.node).map((edge) => edge.field))];
                const view = await listPage({ blueprint: this.reader(step.node, step.recordId, fields), pageSize: 1, skip: 0 });
                const row = view && view.rows && view.rows[0];
                if (row) {
                    view.columns.forEach((column, index) => {
                        if (index < fields.length && !(column.problems || []).length) {
                            parents[fields[index]] = row[column.name];
                        }
                    });
                    name = name || firstValue(view.columns.slice(fields.length), row);
                }
                offers = await asked;
                startable = await starting;
            }
            if (move !== this.latestMove) {
                return;
            }
            this.failure = undefined;
        } catch (error) {
            if (move !== this.latestMove) {
                return;
            }
            parents = {};
            offers = [];
            startable = {};
            this.failure = messageOf(error);
        } finally {
            if (move === this.latestMove) {
                this.busy = false;
            }
        }
        this.trail = [...before, { node: step.node, recordId: step.recordId, name }];
        this.interview = undefined;
        this.parents = parents;
        this.offers = offers;
        this.startable = startable;
        if (keeping) {
            // After the next draw, so a list of what this belongs to asks with the lookup as it now is.
            await Promise.resolve();
            this.reloadLists();
        } else {
            this.version += 1;
        }
        this.readHere();
    }

    //* Unsaved changes

    // Whether a form here holds something typed and not saved: the record's own, or one a list has open.
    holdsUnsaved() {
        return [...this.template.querySelectorAll('c-reform-entry[data-id="form"], c-reform-panel, c-reform-application')].some(
            (holder) => holder.unsaved === true
        );
    }

    // Asked before anything that leaves this place or draws it again, since either loses what was
    // typed. With nothing unsaved the answer is yes, and nobody is asked.
    async mayLose(message) {
        if (!this.holdsUnsaved()) {
            return true;
        }
        return (await LightningConfirm.open({ label: 'Unsaved changes', message, theme: 'warning' })) === true;
    }

    //* Actions

    // The record here's actions: those with no showWhen rule, and those whose rule this record meets.
    get actions() {
        if (!this.atRecord) {
            return [];
        }
        return this.storedActions(this.here.node).filter((action) => !action.showWhen || this.offers.some((offer) => offer.label === action.label && offer.shown));
    }

    // A node's actions, from a stored structure only: the server reads them from it.
    storedActions(alias) {
        if (!this.structureName || this.hasGivenStructure) {
            return [];
        }
        return this.shape.nodes[alias].actions || [];
    }

    // Whether the record meets each showWhen rule of its node's actions. A rule is a filter, so the
    // server is asked for the record through the node's blueprint with the rule added: a row back
    // means it is met. The server drops a filter it cannot read and says so; then the button is not
    // drawn, and a note carries what the server said.
    offersAt(step) {
        return Promise.all(
            this.storedActions(step.node)
                .filter((action) => action.showWhen)
                .map(async (action) => {
                    try {
                        const blueprint = this.reader(step.node, step.recordId, []);
                        blueprint.filters = [...blueprint.filters, action.showWhen];
                        const view = await listPage({ blueprint, pageSize: 1, skip: 0 });
                        const unread = ((view && view.problems) || []).find((problem) => problem.includes(action.showWhen));
                        if (unread) {
                            return { label: action.label, shown: false, failure: unread };
                        }
                        return { label: action.label, shown: !!(view && view.rows && view.rows.length) };
                    } catch (error) {
                        return { label: action.label, shown: false, failure: messageOf(error) };
                    }
                })
        );
    }

    get hasActions() {
        return this.actions.length > 0;
    }

    // An action works on the record here, which an open interview has taken the room of.
    get showActions() {
        return this.hasActions && !this.interview;
    }

    get hasGivenStructure() {
        return this.structure !== undefined && this.structure !== null && this.structure !== '';
    }

    async handleAction(event) {
        const label = event.currentTarget.dataset.label;
        const action = this.actions.find((offered) => offered.label === label);
        if (!action) {
            return;
        }
        if (!(await this.mayLose(runningOver(action.label)))) {
            return;
        }
        if (action.confirm) {
            const confirmed = await LightningConfirm.open({ label: action.label, message: action.confirm, theme: 'warning' });
            if (!confirmed) {
                return;
            }
        }
        const step = this.here;
        this.busy = true;
        try {
            const outcome = await runAction({ structureName: this.structureName, node: step.node, label, recordId: step.recordId });
            this.dispatchEvent(new ShowToastEvent({ title: outcome.message, variant: outcome.succeeded ? 'success' : 'error' }));
            if (outcome.succeeded && outcome.openId) {
                await this.arrive(this.trail, { node: step.node, recordId: outcome.openId });
            } else {
                // What the action changed may move the record, as a save can.
                await this.arrive(this.trail.slice(0, -1), { ...step, name: undefined });
            }
        } catch (error) {
            this.failure = messageOf(error);
            this.busy = false;
        }
    }

    //* Interviews

    // The interviews an edge's list offers beside New: only from a stored structure, as actions.
    offersOf(edge) {
        if (!edge.application || !this.structureName || this.hasGivenStructure) {
            return [];
        }
        const application = this.shape.applications[edge.application];
        if (!application) {
            return [];
        }
        const offer = { name: application.name, label: application.label };
        // The list knows whether its own kind of record may be made, and not whether another may.
        return [edge.applicationFill ? { ...offer, allowed: this.startable[application.start] === true } : offer];
    }

    // The nodes interviews here start at through `fill`, each with whether this person may make its
    // record: what a list of that node says of its New. Asked beside the place's read; never rejects.
    async startableFrom(step) {
        const starts = !this.structureName || this.hasGivenStructure
            ? []
            : this.edgesDown(step.node)
                  .filter((edge) => edge.applicationFill)
                  .map((edge) => this.shape.applications[edge.application].start);
        const found = {};
        await Promise.all(
            [...new Set(starts)].map(async (alias) => {
                try {
                    const view = await listPage({ blueprint: this.reader(alias, step.recordId, []), pageSize: 1, skip: 0 });
                    found[alias] = !!view && view.canCreate === true;
                } catch (error) {
                    found[alias] = false;
                }
            })
        );
        return found;
    }

    // What an interview's start takes from this place: the lookup New would fill, or each field the
    // edge's `fill` names, read from the record here. A place with nothing there has nothing to give.
    async startParameters(edge) {
        if (!edge.applicationFill) {
            return [{ name: edge.field, fixedValue: this.here.recordId }];
        }
        const targets = Object.keys(edge.applicationFill);
        const sources = targets.map((field) => edge.applicationFill[field]);
        const view = await listPage({ blueprint: this.reader(edge.parent, this.here.recordId, sources), pageSize: 1, skip: 0 });
        const row = view && view.rows && view.rows[0];
        return targets.map((name, index) => {
            const column = row && view.columns[index];
            const value = column && !(column.problems || []).length ? row[column.name] : undefined;
            if (value === undefined || value === null || value === '') {
                throw new Error(`This ${this.labelOf(edge.parent)} has no ${sources[index]} that can be read, which ${name} is filled from.`);
            }
            return { name, fixedValue: value };
        });
    }

    // An interview chosen beside a list's New: it starts at the list's own kind of record, filed under
    // this record as New would file it, or at the record the list's rows open.
    async handleOffer(event) {
        const edge = this.shape.edges[Number(event.currentTarget.dataset.index)];
        const application = this.shape.applications[event.detail.name];
        if (!application || !(await this.mayLose(LEAVING))) {
            return;
        }
        const move = this.latestMove;
        try {
            const parameters = await this.startParameters(edge);
            if (move !== this.latestMove) {
                return;
            }
            this.failure = undefined;
            this.interview = { key: `${this.placeKey}:interview:${edge.index}`, edgeIndex: edge.index, application, parameters };
        } catch (error) {
            if (move === this.latestMove) {
                this.failure = messageOf(error);
            }
        }
    }

    handleInterviewCancel() {
        this.interview = undefined;
    }

    // Saved: on to the record the list's row for the start record opens (the record a link row
    // links to), or to the start record itself, as a click on that row would go.
    async handleInterviewSaved(event) {
        const edge = this.shape.edges[this.interview.edgeIndex];
        const startId = event.detail.startId;
        this.interview = undefined;
        let target = { node: edge.applicationFill ? edge.opens.node : edge.child, recordId: startId };
        if (edge.opens && !edge.applicationFill) {
            try {
                const blueprint = this.reader(edge.child, startId, []);
                if (edge.opens.path) {
                    blueprint.columns = [{ name: nameColumnFor(edge.opens.path), open: true }, ...blueprint.columns];
                }
                const view = await listPage({ blueprint, pageSize: 1, skip: 0 });
                const row = view && view.rows && view.rows[0];
                const column = view && (view.columns || []).find((each) => each.opens);
                if (row && column && row[column.opens]) {
                    target = { node: edge.opens.node, recordId: row[column.opens] };
                }
            } catch (error) {
                // The start record itself, then.
            }
        }
        await this.arrive(this.trail, target);
    }

    get interviewing() {
        return this.atRecord && !!this.interview;
    }

    get interviews() {
        return this.interview ? [this.interview] : [];
    }

    //* The access lens

    async offerLens() {
        try {
            this.lensAvailable = (await lensAllowed()) === true;
        } catch (error) {
            this.lensAvailable = false;
        }
    }

    handleLensUser(event) {
        this.lensUserId = (event.detail && event.detail.recordId) || undefined;
        this.readHere();
    }

    // The lens user's level on the record here; an answer for an earlier place or user is dropped.
    async readHere() {
        const asked = ++this.hereAsked;
        const recordId = this.here && this.here.recordId;
        const userId = this.lensUserId;
        this.hereLevel = undefined;
        if (!recordId || !userId) {
            return;
        }
        try {
            const levels = await recordAccess({ userId, recordIds: [recordId] });
            if (asked === this.hereAsked) {
                this.hereLevel = { level: (levels || {})[recordId] };
            }
        } catch (error) {
            if (asked === this.hereAsked) {
                this.hereLevel = { failure: messageOf(error) };
            }
        }
    }

    get lensUsers() {
        return LENS_USERS;
    }

    get hereAccess() {
        if (!this.atRecord || !this.lensUserId || !this.hereLevel) {
            return undefined;
        }
        if (this.hereLevel.failure) {
            return this.hereLevel.failure;
        }
        return `Their access to this record: ${lensOf(this.hereLevel.level).text}`;
    }

    // The node's blueprint, listing only this record, with these fields read first.
    reader(alias, recordId, fields) {
        const blueprint = copied(this.shape.nodes[alias].blueprint);
        blueprint.columns = [...fields.map((field) => ({ name: field })), ...(blueprint.columns || [])];
        blueprint.filters = [...(blueprint.filters || []), `Id = '${recordId}'`];
        return blueprint;
    }

    edgesUp(alias) {
        return this.shape.edges.filter((edge) => edge.child === alias && edge.only !== 'down');
    }

    edgesDown(alias) {
        return this.shape.edges.filter((edge) => edge.parent === alias && edge.only !== 'up');
    }

    // Each move reads its event before it asks about unsaved changes: the event is spent by the answer.
    async handleCrumb(event) {
        event.preventDefault();
        const index = Number(event.currentTarget.dataset.index);
        if (await this.mayLose(LEAVING)) {
            this.arrive(this.trail.slice(0, index), this.trail[index]);
        }
    }

    // A row of the start node's list: that node, at that record.
    async handleOpenFromStart(event) {
        const { recordId, name } = event.detail;
        if (await this.mayLose(LEAVING)) {
            this.arrive(this.trail, { node: this.here.node, recordId, name });
        }
    }

    // A row of a list down: the child, or the record a link row links to.
    async handleOpenDown(event) {
        const edge = this.shape.edges[Number(event.currentTarget.dataset.index)];
        const { recordId, openId, name } = event.detail;
        if (!(await this.mayLose(LEAVING))) {
            return;
        }
        if (edge.opens && openId) {
            this.arrive(this.trail, { node: edge.opens.node, recordId: openId, name });
        } else {
            this.arrive(this.trail, { node: edge.child, recordId, name });
        }
    }

    // The record this one belongs to.
    async handleOpenUp(event) {
        const edge = this.shape.edges[Number(event.currentTarget.dataset.index)];
        const { recordId, name } = event.detail;
        if (await this.mayLose(LEAVING)) {
            this.arrive(this.trail, { node: edge.parent, recordId, name });
        }
    }

    // After a save the record may belong somewhere else, so the place is read and drawn again. The
    // save is done, so there is nobody to ask: where a list's form is open with something typed, the
    // place is read again and that form is left as it is.
    handleSaved() {
        this.arrive(this.trail.slice(0, -1), { ...this.here, name: undefined }, this.holdsUnsaved());
    }

    // A record saved or deleted in one list may be what the others show (a share a trigger made, a
    // record that moved): the other lists of this place, and what it belongs to, load again. The
    // record's own form is left alone, so nothing typed there is lost.
    handleChildChanged(event) {
        this.reloadLists(event.currentTarget);
    }

    // The lists showing at this place load again, but for the one given. A panel whose form is open
    // waits: it loads its list when the form is done.
    reloadLists(except) {
        this.template.querySelectorAll('c-reform-panel[data-id="down"]').forEach((panel) => {
            if (panel !== except) {
                panel.refresh();
            }
        });
        this.template.querySelectorAll('c-reform-list[data-id="up"]').forEach((list) => list.refresh());
    }

    // The place drawn afresh, for what changed without a save here: a job's work, another person's.
    async handleRefresh() {
        if (await this.mayLose(RELOADING)) {
            this.arrive(this.trail.slice(0, -1), { ...this.here, name: undefined });
        }
    }

    //* What is drawn

    get here() {
        return this.trail[this.trail.length - 1];
    }

    get ready() {
        return !!this.shape && !!this.here;
    }

    get atStart() {
        return this.ready && !this.here.recordId;
    }

    get atRecord() {
        return this.ready && !!this.here.recordId;
    }

    get problems() {
        return this.shape ? this.shape.problems : [];
    }

    get hasProblems() {
        return this.problems.length > 0;
    }

    get hasNotes() {
        return this.drawnNotes.length > 0;
    }

    get placeKey() {
        return `${this.trail.length}:${this.here ? this.here.node : ''}:${this.here ? this.here.recordId : ''}:${this.version}`;
    }

    get crumbs() {
        const last = this.trail.length - 1;
        return this.trail.map((step, index) => {
            const label = this.labelOf(step.node);
            const name = step.recordId ? step.name : 'All';
            return {
                key: `${index}:${step.node}:${step.recordId}`,
                index,
                text: name ? `${label}: ${name}` : label,
                earlier: index < last
            };
        });
    }

    // The start node's list, with the start filter when this is where the trail begins.
    get startPanel() {
        const node = this.shape.nodes[this.here.node];
        const definition = copied(node.blueprint);
        if (this.shape.startFilter && this.trail.length === 1 && this.here.node === this.shape.start) {
            definition.filters = [...(definition.filters || []), this.shape.startFilter];
        }
        return [{ key: `${this.placeKey}:start`, definition }];
    }

    // The form of the record here, in a list of one so that a new place draws a new form.
    get forms() {
        return [{ key: `${this.placeKey}:form`, definition: copied(this.shape.nodes[this.here.node].blueprint), recordId: this.here.recordId }];
    }

    // The records this one belongs to: for each edge up whose lookup is filled, that one record.
    get upLists() {
        return this.edgesUp(this.here.node)
            .filter((edge) => this.parents[edge.field])
            .map((edge) => {
                const definition = copied(this.shape.nodes[edge.parent].blueprint);
                definition.filters = [...(definition.filters || []), `Id = '${this.parents[edge.field]}'`];
                // Opened, not changed here: its own place has its form.
                definition.createable = false;
                definition.updateable = false;
                definition.deleteable = false;
                return {
                    key: `${this.placeKey}:up:${edge.index}`,
                    index: edge.index,
                    title: edge.labelUp || this.labelOf(edge.parent),
                    definition
                };
            });
    }

    get hasUpLists() {
        return this.upLists.length > 0;
    }

    // The records that belong to this one: a list per edge down, filed under this record.
    get downPanels() {
        return this.edgesDown(this.here.node)
            .map((edge) => ({ edge, filled: edge.filter ? fill(edge.filter, this.idByNode) : { filter: null } }))
            .filter(({ edge, filled }) => !edge.filter || filled.filter !== null)
            .map(({ edge, filled }) => {
                const definition = copied(this.shape.nodes[edge.child].blueprint);
                definition.parameters = [...(definition.parameters || []), { name: edge.field, fixedValue: this.here.recordId }];
                if (filled.filter) {
                    definition.filters = [...(definition.filters || []), filled.filter];
                }
                if (edge.opens && edge.opens.path) {
                    const opening = { name: nameColumnFor(edge.opens.path), label: this.labelOf(edge.opens.node), open: true };
                    definition.columns = [opening, ...(definition.columns || [])];
                }
                ['createable', 'updateable', 'deleteable'].forEach((key) => {
                    if (edge[key] !== undefined) {
                        definition[key] = edge[key];
                    }
                });
                return { key: `${this.placeKey}:down:${edge.index}`, index: edge.index, title: edge.label, definition, offers: this.offersOf(edge) };
            });
    }

    // Edges down that are not shown because their filter names a node the trail has not been through.
    get drawnNotes() {
        if (!this.atRecord) {
            return this.notes;
        }
        const unstored = this.hasGivenStructure && (this.shape.nodes[this.here.node].actions || []).length
            ? ['Actions run only from a stored structure, so this one shows none.']
            : [];
        const unoffered = this.offers.filter((offer) => offer.failure).map((offer) => `${offer.label} is not offered: ${offer.failure}`);
        const hidden = this.edgesDown(this.here.node)
            .filter((edge) => edge.filter && fill(edge.filter, this.idByNode).filter === null)
            .map((edge) => {
                const missing = fill(edge.filter, this.idByNode).missing.join(', ');
                return `${edge.label || this.labelOf(edge.child)}: shown when you come here through ${missing}`;
            });
        return [...this.notes, ...unstored, ...unoffered, ...hidden];
    }

    // The latest record of each node on the trail, for {~alias.Id} in a filter.
    get idByNode() {
        const ids = {};
        this.trail.forEach((step) => {
            if (step.recordId) {
                ids[step.node] = step.recordId;
            }
        });
        return ids;
    }

    labelOf(alias) {
        const node = this.shape.nodes[alias];
        return (node && (node.label || node.blueprint.label)) || alias;
    }
}

function firstValue(columns, row) {
    for (const column of columns) {
        const value = row[column.name];
        if (value !== undefined && value !== null && value !== '' && !(column.problems || []).length) {
            return String(value);
        }
    }
    return undefined;
}

function messageOf(error) {
    if (error && error.body && error.body.message) {
        return error.body.message;
    }
    return (error && error.message) || 'Something went wrong';
}
