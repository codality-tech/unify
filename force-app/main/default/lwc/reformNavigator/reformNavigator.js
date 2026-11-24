import { LightningElement, api } from 'lwc';
import loadStructure from '@salesforce/apex/ReformApi.structure';
import listPage from '@salesforce/apex/ReformApi.table';
import { read, fill, nameColumnFor, copied } from './structure';

/**
 * A whole data model on one screen, drawn from a structure of Reform blueprints (see structure.js).
 *
 * It shows one place at a time: a record of one node, with its form; above it the records it
 * belongs to (its parents, one per edge up); beside it the records that belong to it (a list per
 * edge down, with New and Edit as the child's blueprint allows). Opening any of those moves here,
 * on this screen, and the trail at the top goes back to any step. With no record yet (an app
 * page), it starts with the start node's list.
 *
 * On a record page it starts at that record: at the start node given, or else at the first node
 * whose blueprint lists the record.
 *
 * The structure is given whole (`structure`, an object or JSON text) or stored on a blueprint
 * record and named (`structureName`). Every form and list is Reform's own, run as the user.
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
    notes = [];
    failure;
    busy = false;
    // Raised to draw the place afresh (after a save or a cancel), so every form and list reloads.
    version = 0;
    // Each move gets a number; an answer to anything but the latest is dropped.
    latestMove = 0;

    async connectedCallback() {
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
    async arrive(before, step) {
        const move = ++this.latestMove;
        this.busy = true;
        let parents = {};
        let name = step.name;
        try {
            if (step.recordId) {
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
            this.failure = messageOf(error);
        } finally {
            if (move === this.latestMove) {
                this.busy = false;
            }
        }
        this.trail = [...before, { node: step.node, recordId: step.recordId, name }];
        this.parents = parents;
        this.version += 1;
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

    handleCrumb(event) {
        event.preventDefault();
        const index = Number(event.currentTarget.dataset.index);
        this.arrive(this.trail.slice(0, index), this.trail[index]);
    }

    // A row of the start node's list: that node, at that record.
    handleOpenFromStart(event) {
        const { recordId, name } = event.detail;
        this.arrive(this.trail, { node: this.here.node, recordId, name });
    }

    // A row of a list down: the child, or the record a link row links to.
    handleOpenDown(event) {
        const edge = this.shape.edges[Number(event.currentTarget.dataset.index)];
        const { recordId, openId, name } = event.detail;
        if (edge.opens && openId) {
            this.arrive(this.trail, { node: edge.opens.node, recordId: openId, name });
        } else {
            this.arrive(this.trail, { node: edge.child, recordId, name });
        }
    }

    // The record this one belongs to.
    handleOpenUp(event) {
        const edge = this.shape.edges[Number(event.currentTarget.dataset.index)];
        const { recordId, name } = event.detail;
        this.arrive(this.trail, { node: edge.parent, recordId, name });
    }

    // After a save the record may belong somewhere else; after a cancel the form starts over.
    handleSaved() {
        this.arrive(this.trail.slice(0, -1), { ...this.here, name: undefined });
    }

    handleCancel() {
        this.version += 1;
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
                return { key: `${this.placeKey}:down:${edge.index}`, index: edge.index, title: edge.label, definition };
            });
    }

    // Edges down that are not shown because their filter names a node the trail has not been through.
    get drawnNotes() {
        if (!this.atRecord) {
            return this.notes;
        }
        const hidden = this.edgesDown(this.here.node)
            .filter((edge) => edge.filter && fill(edge.filter, this.idByNode).filter === null)
            .map((edge) => {
                const missing = fill(edge.filter, this.idByNode).missing.join(', ');
                return `${edge.label || this.labelOf(edge.child)}: shown when you come here through ${missing}`;
            });
        return [...this.notes, ...hidden];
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
