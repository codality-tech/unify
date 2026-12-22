/**
 * A navigator's structure: the places it can show and the ways between them.
 *
 * A place is a node: a blueprint, given as a stored blueprint's name or as a definition (which may
 * name a stored one to lay itself over). A way is an edge: a lookup on the child's records that
 * points at the parent's. Every edge goes both ways: down from a parent record to the children that
 * point at it, and up from a child record to the parent it points at.
 *
 *   {
 *     "start": "unit",
 *     "startFilter": "ParentBranchUnitId = null",
 *     "nodes": {
 *       "unit": { "blueprint": "units", "label": "Unit" },
 *       "member": { "blueprint": "unit_members" },
 *       "household": { "blueprint": { "name": "households", "pluralLabel": "Households" } }
 *     },
 *     "edges": [
 *       { "parent": "unit", "child": "unit", "field": "ParentBranchUnitId", "label": "Units under it" },
 *       { "parent": "unit", "child": "member", "field": "BranchUnitId" },
 *       { "parent": "unit", "child": "served", "field": "BranchUnitId", "opens": "household" },
 *       { "parent": "household", "child": "account", "field": "Primary_Group__c",
 *         "filter": "Primary_Owner__r.Primary_Group__c = {~household.Id}", "only": "down" }
 *     ]
 *   }
 *
 * - An edge's `opens` is for a child that is a link row (a membership, a customer row): opening a
 *   row goes to the record the row links to, as that node. `{ "node": "person", "path":
 *   "Contact.AccountId" }` also says where on the row that record's Id is; with only a node, the
 *   child blueprint's own column marked open says it.
 * - An edge's `filter` is a rule over the child's records, and `{~alias.Id}` in it is the Id of the
 *   record of that node on the trail, the latest one. An edge whose filter names a node the trail
 *   has not been through is not shown.
 * - `only`: "down" or "up", for an edge that should show one way.
 * - `createable`, `updateable` and `deleteable` on an edge are laid over the child's blueprint there.
 * - `label` names the list down, and `labelUp` the record up (the parent node's label when empty).
 *
 * `applications` declares interviews: several records entered on one screen and saved together
 * (ReformApplication on the server says what each key means). An edge's `application` offers one
 * beside its list's New. Named alone, the interview starts at the edge's child, filed under the
 * place as New files a record. On an edge that `opens` another node it can start there instead, at
 * the record a link row links to: { "name": "onboard", "fill": { "Territory_Code__c": "Code__c" } }, where
 * `fill` gives fields of the start the values of the place's own fields, since no lookup of the
 * start points at the place. They run only from a stored structure, which the server reads them from.
 *
 * A node can carry `actions`: buttons on its record that run an invocable action, Apex or a flow,
 * for that record ({ "label", "type": "apex" | "flow", "name", "namespace", "recordInput",
 * "inputs", "openOutput", "confirm", "showWhen" }; ReformActions on the server says what each
 * means). They run only from a stored structure, which the server reads them from. `showWhen` is
 * the navigator's own: a filter over the node's records ("Status__c = 'Draft'"), and the button is
 * drawn only on a record that meets it.
 *
 * The nested form says the same from the first blueprint down: a blueprint holds `related` (its
 * children: { field, blueprint }) and `lookups` (its parents: { field, blueprint }), and those
 * blueprints hold their own. A blueprint met again by its name is the same node, so a blueprint
 * can be its own child (units under units).
 *
 * read() never throws: a mistake becomes a problem that says where it is, and the rest still works.
 */

const KEYS_OF_A_NODE = ['related', 'lookups', 'alias'];
const DEEPEST = 50;
// {~household.Id}, and as older structures wrote it, {~household.rec.Id} or {~household}.
const REFERENCE = /\{~\s*([A-Za-z0-9_-]+)((?:\.[A-Za-z0-9_]+)*)\s*\}/g;

/** The structure in nodes and edges, from either form, as an object or as JSON text. */
export function read(written) {
    const problems = [];
    let source = written;
    if (typeof source === 'string') {
        try {
            source = JSON.parse(source);
        } catch (error) {
            return empty([`The structure is not valid JSON: ${error.message}`]);
        }
    }
    if (!source || typeof source !== 'object' || Array.isArray(source)) {
        return empty(['The structure must be a JSON object: nodes and edges, or a blueprint with related and lookups']);
    }
    const flat = source.nodes ? source : fromNested(source, problems);
    return checked(flat, problems);
}

/**
 * The filter with each {~alias.Id} replaced by that node's record Id on the trail, quoted, or null
 * with the nodes it is missing when the trail has not been through them all.
 */
export function fill(filter, idByNode) {
    const missing = [];
    const filled = filter.replace(REFERENCE, (whole, alias, path) => {
        const id = idByNode[alias];
        const allowed = path === '' || path === '.Id' || path === '.rec.Id';
        if (!allowed) {
            missing.push(`${alias}${path} (only .Id can be used)`);
            return whole;
        }
        if (!id) {
            missing.push(alias);
            return whole;
        }
        return `'${id}'`;
    });
    return missing.length ? { filter: null, missing } : { filter: filled, missing };
}

/**
 * A column that names the record a path's Id points at, to mark open: Contact.AccountId is shown as
 * Contact.Account.Name, Primary_Owner__c as Primary_Owner__r.Name.
 */
export function nameColumnFor(path) {
    const steps = path.split('.');
    const last = steps.pop();
    if (/__c$/i.test(last)) {
        steps.push(last.replace(/__c$/i, '__r'));
    } else if (/Id$/.test(last) && last.length > 2) {
        steps.push(last.slice(0, -2));
    } else if (last !== 'Id') {
        steps.push(last);
    }
    steps.push('Name');
    return steps.join('.');
}

/** A deep copy: every place a structure is drawn gets its own blueprint to add to. */
export function copied(value) {
    return value === undefined ? undefined : JSON.parse(JSON.stringify(value));
}

//* The nested form

function fromNested(root, problems) {
    const nodes = {};
    const edges = [];
    let made = 0;

    const aliasOf = (blueprint) => {
        if (typeof blueprint === 'string') {
            return blueprint.trim();
        }
        if (blueprint.alias) {
            return String(blueprint.alias);
        }
        if (blueprint.name) {
            return String(blueprint.name);
        }
        made += 1;
        return `node${made}`;
    };

    const relationsOf = (blueprint, side) => {
        const listed = blueprint[side];
        if (listed === undefined || listed === null) {
            return [];
        }
        if (!Array.isArray(listed)) {
            problems.push(`${side} of ${aliasOf(blueprint)} must be a list`);
            return [];
        }
        return listed;
    };

    const visit = (blueprint, depth) => {
        const alias = aliasOf(blueprint);
        if (nodes[alias]) {
            return alias;
        }
        const definition = typeof blueprint === 'string' ? { name: alias } : withoutNodeKeys(blueprint);
        nodes[alias] = { blueprint: definition };
        if (typeof blueprint === 'string') {
            return alias;
        }
        if (depth > DEEPEST) {
            problems.push(`The structure is deeper than ${DEEPEST} at ${alias}`);
            return alias;
        }
        for (const [side, place] of [
            ['related', 'child'],
            ['lookups', 'parent']
        ]) {
            relationsOf(blueprint, side).forEach((relation, index) => {
                if (!relation || !relation.blueprint) {
                    problems.push(`${side} ${index + 1} of ${alias} has no blueprint`);
                    return;
                }
                const other = visit(relation.blueprint, depth + 1);
                const edge = { ...relation };
                delete edge.blueprint;
                edge.parent = place === 'child' ? alias : other;
                edge.child = place === 'child' ? other : alias;
                edges.push(edge);
            });
        }
        return alias;
    };

    const start = visit(root, 0);
    return { start, startFilter: root.startFilter, nodes, edges };
}

function withoutNodeKeys(blueprint) {
    const definition = copied(blueprint);
    KEYS_OF_A_NODE.forEach((key) => delete definition[key]);
    return definition;
}

//* Checking

function checked(flat, problems) {
    const nodes = {};
    const written = flat.nodes && typeof flat.nodes === 'object' && !Array.isArray(flat.nodes) ? flat.nodes : {};
    if (written !== flat.nodes) {
        problems.push('nodes must be an object, each key a node');
    }
    Object.keys(written).forEach((alias) => {
        const node = written[alias];
        const blueprint = typeof node === 'string' ? node : node && node.blueprint;
        if (typeof blueprint === 'string' && blueprint.trim()) {
            nodes[alias] = { alias, label: node.label, blueprint: { name: blueprint.trim() }, actions: actionsOf(alias, node, problems) };
        } else if (blueprint && typeof blueprint === 'object' && !Array.isArray(blueprint)) {
            nodes[alias] = { alias, label: node.label, blueprint: withoutNodeKeys(blueprint), actions: actionsOf(alias, node, problems) };
        } else {
            problems.push(`Node ${alias} has no blueprint`);
        }
    });

    const applications = applicationsOf(flat.applications, nodes, problems);
    const edges = [];
    const listed = flat.edges === undefined ? [] : flat.edges;
    if (!Array.isArray(listed)) {
        problems.push('edges must be a list');
    } else {
        listed.forEach((edge, index) => {
            const found = edgeProblems(edge, nodes);
            if (found.length) {
                found.forEach((problem) => problems.push(`Edge ${index + 1}: ${problem}`));
                return;
            }
            const opens = typeof edge.opens === 'string' ? { node: edge.opens } : edge.opens;
            edges.push({ ...edge, opens: opens || undefined, ...offered(edge, index, applications, problems), index: edges.length });
        });
    }

    const aliases = Object.keys(nodes);
    let start = flat.start;
    if (start && !nodes[start]) {
        problems.push(`start names ${start}, which is not a node`);
        start = undefined;
    }
    return { nodes, edges, start: start || aliases[0], startFilter: flat.startFilter || undefined, applications, problems };
}

//* Interviews

// The interviews a structure declares, by name, each with its steps in order (the start first). An
// interview with a mistake is left out, and the mistake becomes a problem. What a step says about
// fields is checked on the server, which knows the schema (ReformBlueprints.problems).
function applicationsOf(written, nodes, problems) {
    if (written === undefined || written === null) {
        return {};
    }
    if (typeof written !== 'object' || Array.isArray(written)) {
        problems.push('applications must be an object, each key an application');
        return {};
    }
    const usable = {};
    Object.keys(written).forEach((name) => {
        const declared = written[name];
        const about = `Application ${name}`;
        if (!declared || typeof declared !== 'object' || !nodes[declared.start]) {
            problems.push(`${about}: start must name a node`);
            return;
        }
        const listed = declared.steps === undefined || declared.steps === null ? [] : declared.steps;
        if (!Array.isArray(listed)) {
            problems.push(`${about}: steps must be a list`);
            return;
        }
        const steps = [{ name: declared.start, node: declared.start, choose: {}, least: 0 }];
        const found = listed.map((step, index) => stepProblem(step, `${about}, step ${index + 1}`, nodes, steps)).filter((problem) => problem);
        if (found.length) {
            found.forEach((problem) => problems.push(problem));
            return;
        }
        usable[name] = { name, label: typeof declared.label === 'string' && declared.label.trim() ? declared.label : name, start: declared.start, steps };
    });
    return usable;
}

// What is wrong with one step, or nothing, when it is added to the steps before it.
function stepProblem(step, place, nodes, steps) {
    if (!step || typeof step !== 'object' || !nodes[step.node]) {
        return `${place}: node must name a node`;
    }
    const name = step.name || step.node;
    if (steps.some((earlier) => earlier.name === name)) {
        return `${place}: another step is called ${name} already; give this one a name`;
    }
    const under = referenceTo(step.under, steps);
    if (!under) {
        return `${place}: under must name a step declared before this one`;
    }
    const choose = {};
    const chosen = step.choose && typeof step.choose === 'object' && !Array.isArray(step.choose) ? step.choose : {};
    const unknown = Object.keys(chosen).find((field) => !referenceTo(chosen[field], steps));
    if (unknown) {
        return `${place}: ${unknown} chooses from ${chosen[unknown]}, which is not a step declared before this one`;
    }
    Object.keys(chosen).forEach((field) => {
        choose[field] = referenceTo(chosen[field], steps);
    });
    const least = Number(step.least) || 0;
    steps.push({ name, node: step.node, label: step.label, under, field: step.field || undefined, least: least > 0 ? Math.floor(least) : 0, choose });
    return undefined;
}

// "person" or "role.ContactId": a step declared before, and one of its lookups.
function referenceTo(written, steps) {
    if (typeof written !== 'string' || !written.trim()) {
        return undefined;
    }
    const [step, lookup] = written.trim().split('.');
    return steps.some((each) => each.name === step) ? { written: written.trim(), step, lookup: lookup || undefined } : undefined;
}

// The interview an edge offers beside its list's New: one that starts at the edge's child, or, with
// `fill`, at the node the edge opens.
function offered(edge, index, applications, problems) {
    const none = { application: undefined, applicationFill: undefined };
    if (!edge.application) {
        return none;
    }
    const { name, fill: filled } = typeof edge.application === 'object' ? edge.application : { name: edge.application };
    const place = `Edge ${index + 1} offers the application ${name}`;
    const application = applications[name];
    if (!application) {
        problems.push(`${place}, which is not one that can be used`);
        return none;
    }
    if (filled === undefined || filled === null) {
        if (application.start !== edge.child) {
            problems.push(`${place}, which starts at ${application.start}, not at the edge's child ${edge.child}`);
            return none;
        }
        return { application: name, applicationFill: undefined };
    }
    const opens = typeof edge.opens === 'string' ? edge.opens : edge.opens && edge.opens.node;
    if (application.start !== opens) {
        problems.push(`${place} with fill, which starts at ${application.start}, not at the node the edge opens`);
        return none;
    }
    const fields = typeof filled === 'object' && !Array.isArray(filled) ? Object.keys(filled) : [];
    if (!fields.length || fields.some((field) => typeof filled[field] !== 'string' || !filled[field].trim())) {
        problems.push(`${place}: fill must be an object, each key a field of ${application.start} and each value a field of ${edge.parent}`);
        return none;
    }
    return { application: name, applicationFill: { ...filled } };
}

const ACTION_TYPES = ['apex', 'flow'];

// A node's actions that can run; each that cannot becomes a problem that says why.
function actionsOf(alias, node, problems) {
    const listed = node && typeof node === 'object' ? node.actions : undefined;
    if (listed === undefined || listed === null) {
        return [];
    }
    if (!Array.isArray(listed)) {
        problems.push(`Node ${alias}: actions must be a list`);
        return [];
    }
    const usable = [];
    listed.forEach((action, index) => {
        const where = `Node ${alias}, action ${index + 1}`;
        if (!action || typeof action !== 'object' || typeof action.label !== 'string' || !action.label.trim()) {
            problems.push(`${where} has no label`);
        } else if (!ACTION_TYPES.includes(String(action.type).toLowerCase()) || typeof action.name !== 'string' || !action.name.trim()) {
            problems.push(`${where} (${action.label}) needs a type, apex or flow, and a name`);
        } else if (usable.some((other) => other.label === action.label)) {
            problems.push(`${where}: another action is already called ${action.label}`);
        } else if (action.showWhen !== undefined && action.showWhen !== null && (typeof action.showWhen !== 'string' || !action.showWhen.trim())) {
            problems.push(`${where} (${action.label}): showWhen must be a filter, such as Status__c = 'Draft'`);
        } else {
            usable.push({ label: action.label, confirm: action.confirm || undefined, showWhen: action.showWhen ? action.showWhen.trim() : undefined });
        }
    });
    return usable;
}

function edgeProblems(edge, nodes) {
    if (!edge || typeof edge !== 'object') {
        return ['must be an object'];
    }
    const found = [];
    ['parent', 'child'].forEach((end) => {
        if (!edge[end]) {
            found.push(`has no ${end}`);
        } else if (!nodes[edge[end]]) {
            found.push(`${end} ${edge[end]} is not a node`);
        }
    });
    if (!edge.field) {
        found.push('has no field');
    }
    const opens = typeof edge.opens === 'string' ? { node: edge.opens } : edge.opens;
    if (opens && !nodes[opens.node]) {
        found.push(`opens ${opens.node}, which is not a node`);
    }
    if (edge.only && edge.only !== 'up' && edge.only !== 'down') {
        found.push('only must be "up" or "down"');
    }
    return found;
}

function empty(problems) {
    return { nodes: {}, edges: [], start: undefined, startFilter: undefined, applications: {}, problems };
}
