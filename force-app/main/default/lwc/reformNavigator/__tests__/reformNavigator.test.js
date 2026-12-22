import { createElement } from 'lwc';
import ReformNavigator from 'c/reformNavigator';
import loadStructure from '@salesforce/apex/ReformApi.structure';
import listPage from '@salesforce/apex/ReformApi.table';
import computeForm from '@salesforce/apex/ReformApi.form';
import computeNamedForm from '@salesforce/apex/ReformApi.formWithNames';
import lensAllowed from '@salesforce/apex/ReformApi.lensAllowed';
import recordAccess from '@salesforce/apex/ReformApi.recordAccess';
import runAction from '@salesforce/apex/ReformApi.runAction';
import LightningConfirm from 'lightning/confirm';

jest.mock('@salesforce/apex/ReformApi.structure', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/ReformApi.table', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/ReformApi.form', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/ReformApi.formWithNames', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/ReformApi.remove', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/ReformApi.lensAllowed', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/ReformApi.recordAccess', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/ReformApi.runAction', () => ({ default: jest.fn() }), { virtual: true });

// Units under units, members, the households a team services (through a link row), and a
// household's accounts in two kinds; a person's accounts only in the household they came from.
const STRUCTURE = {
    start: 'unit',
    startFilter: 'ParentBranchUnitId = null',
    nodes: {
        unit: { blueprint: 'units', label: 'Unit' },
        member: { blueprint: 'unit_members', label: 'Member' },
        served: { blueprint: 'unit_households', label: 'Service' },
        household: { blueprint: 'households', label: 'Household' },
        person: { blueprint: 'people', label: 'Person' },
        account: { blueprint: 'accounts', label: 'Account' },
        retirement: { blueprint: { name: 'accounts', recordTypeDeveloperName: 'Retirement' }, label: 'Retirement account' }
    },
    edges: [
        { parent: 'unit', child: 'unit', field: 'ParentBranchUnitId', label: 'Units under it' },
        { parent: 'unit', child: 'member', field: 'BranchUnitId', label: 'Members' },
        { parent: 'unit', child: 'served', field: 'BranchUnitId', label: 'Households it services', opens: { node: 'household', path: 'AccountId' } },
        { parent: 'household', child: 'person', field: 'Primary_Group__c', only: 'up' },
        { parent: 'household', child: 'account', field: 'Primary_Group__c', label: 'Accounts' },
        { parent: 'household', child: 'retirement', field: 'Primary_Group__c', label: 'Retirement accounts' },
        { parent: 'person', child: 'account', field: 'Primary_Owner__c', label: 'Owns here', filter: 'Primary_Group__c = {~household.Id}', createable: false }
    ]
};

// The org, as far as these tests need it: records by Id, each listed by one blueprint.
const RECORDS = {
    U1: { blueprint: 'units', Name: 'Alpha', ParentBranchUnitId: null },
    U2: { blueprint: 'units', Name: 'Alpha Planning', ParentBranchUnitId: 'U1' },
    C1: { blueprint: 'unit_households', BranchUnitId: 'U2', AccountId: 'H1', 'Account.Name': 'Rivera Household' },
    H1: { blueprint: 'households', Name: 'Rivera Household' },
    P1: { blueprint: 'people', Name: 'Elena Rivera', Primary_Group__c: 'H1' },
    F1: { blueprint: 'accounts', Name: 'Elena IRA', Primary_Group__c: 'H1', Primary_Owner__c: 'P1' }
};

// The table a blueprint asks for: its record (Id = '...') and its fixed values filter; the sent
// columns come first and a stored Name column after, as the server lays a definition over one.
function table({ blueprint }) {
    const only = (blueprint.filters || []).map((filter) => /^Id = '(.+)'$/.exec(filter)).find(Boolean);
    const fixed = (blueprint.parameters || []).filter((parameter) => parameter.fixedValue !== undefined);
    const columns = [
        ...(blueprint.columns || []).map((column) => ({
            name: column.name,
            label: column.label || column.name,
            dataType: 'STRING',
            problems: [],
            opens: column.open ? `${column.name.split('.').slice(0, -1).join('.')}Id` : undefined
        })),
        { name: 'Name', label: 'Name', dataType: 'STRING', problems: [] }
    ];
    const rows = Object.keys(RECORDS)
        .filter((id) => RECORDS[id].blueprint === blueprint.name)
        .filter((id) => !only || only[1] === id)
        .filter((id) => fixed.every((parameter) => RECORDS[id][parameter.name] === parameter.fixedValue))
        .map((id) => {
            const row = { Id: id };
            columns.forEach((column) => {
                row[column.name] = RECORDS[id][column.name] === undefined ? null : RECORDS[id][column.name];
                if (column.opens) {
                    row[column.opens] = RECORDS[id][column.opens];
                }
            });
            return row;
        });
    return Promise.resolve({
        label: blueprint.name,
        pluralLabel: blueprint.name,
        problems: [],
        columns,
        rows,
        total: rows.length,
        pageSize: 10,
        skip: 0,
        canCreate: true,
        canEdit: true,
        canDelete: true
    });
}

async function flush() {
    for (let turn = 0; turn < 12; turn++) {
        // eslint-disable-next-line no-await-in-loop
        await Promise.resolve();
    }
}

async function mount(properties) {
    const element = createElement('c-reform-navigator', { is: ReformNavigator });
    Object.assign(element, properties);
    document.body.appendChild(element);
    await flush();
    return element;
}

const all = (element, selector) => [...element.shadowRoot.querySelectorAll(selector)];
const crumbs = (element) => all(element, '[data-id="crumb"], [data-id="here"]').map((crumb) => crumb.textContent);
const downPanels = (element) => all(element, 'c-reform-panel[data-id="down"]');
const panelTitled = (element, title) => downPanels(element).find((panel) => panel.title === title);
const upLists = (element) => all(element, 'c-reform-list[data-id="up"]');
const form = (element) => element.shadowRoot.querySelector('c-reform-entry[data-id="form"]');

async function open(target, detail) {
    target.dispatchEvent(new CustomEvent('open', { detail }));
    await flush();
}

// A place's record as its form is given it, and one field of a form a list opens.
const NAMED = {
    label: 'Unit',
    recordId: 'U2',
    canEdit: true,
    problems: [],
    parts: [{ kind: 'FIELD', name: 'Name', label: 'Name', dataType: 'STRING', value: 'Alpha Planning', width: 12, visible: true, problems: [] }]
};
const MEMBER_FORM = {
    label: 'Member',
    recordId: null,
    problems: [],
    parts: [{ kind: 'FIELD', name: 'Role__c', label: 'Role', dataType: 'STRING', value: null, width: 12, visible: true, problems: [] }]
};
const type = (entry, field, value) => entry.shadowRoot.querySelector(`[data-field="${field}"]`).dispatchEvent(new CustomEvent('change', { detail: { value } }));

// At Alpha Planning, with its form open by Edit.
async function editing() {
    computeNamedForm.mockResolvedValue(NAMED);
    const element = await mount({ structureName: 'explore' });
    await open(element.shadowRoot.querySelector('c-reform-panel[data-id="start"]'), { recordId: 'U2', name: 'Alpha Planning' });
    form(element).shadowRoot.querySelector('[data-id="edit"]').click();
    await flush();
    return element;
}

// The same, with the name changed and not saved.
async function typing() {
    const element = await editing();
    type(form(element), 'Name', 'Renamed');
    return element;
}

// At Alpha Planning, with a new member's form open in its list and something typed into it.
async function typingAMember() {
    computeForm.mockResolvedValue(MEMBER_FORM);
    const element = await mount({ structureName: 'explore' });
    await open(element.shadowRoot.querySelector('c-reform-panel[data-id="start"]'), { recordId: 'U2', name: 'Alpha Planning' });
    const members = panelTitled(element, 'Members');
    members.shadowRoot.querySelector('c-reform-list').dispatchEvent(new CustomEvent('new'));
    await flush();
    type(members.shadowRoot.querySelector('c-reform-entry'), 'Role__c', 'Advisor');
    return element;
}

const LEAVING = { label: 'Unsaved changes', message: 'What you changed here is not saved, and leaving this place loses it. Leave?', theme: 'warning' };
const RELOADING = {
    label: 'Unsaved changes',
    message: 'What you changed here is not saved, and loading this place again loses it. Load it again?',
    theme: 'warning'
};

// The calls that read the record a place shows: one row, by Id (not the lists of what it belongs to,
// which cannot make records).
const reads = () =>
    listPage.mock.calls
        .map(([request]) => request)
        .filter((request) => request.pageSize === 1 && request.blueprint.createable !== false && (request.blueprint.filters || []).some((filter) => filter.startsWith('Id =')));

describe('c-reform-navigator', () => {
    beforeEach(() => {
        loadStructure.mockResolvedValue(JSON.stringify(STRUCTURE));
        listPage.mockImplementation(table);
        computeForm.mockResolvedValue({ label: 'Record', recordId: null, problems: [], parts: [] });
        // The record here is shown as values first, and that form is asked for with names.
        computeNamedForm.mockResolvedValue({ label: 'Record', recordId: null, problems: [], parts: [] });
        lensAllowed.mockResolvedValue(false);
        recordAccess.mockResolvedValue({});
    });

    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
    });

    it('starts with the start list, filtered where the trail begins', async () => {
        const element = await mount({ structureName: 'explore', title: 'Explore' });

        expect(loadStructure).toHaveBeenCalledWith({ name: 'explore' });
        expect(crumbs(element)).toEqual(['Unit: All']);
        const start = element.shadowRoot.querySelector('c-reform-panel[data-id="start"]');
        expect(start.blueprint).toEqual({ name: 'units', filters: ['ParentBranchUnitId = null'] });
        expect(start.openInPlace).toBe(true);
        expect(form(element)).toBeNull();
    });

    it('opens a record in place: its form, what it belongs to, and what belongs to it', async () => {
        const element = await mount({ structureName: 'explore' });

        await open(element.shadowRoot.querySelector('c-reform-panel[data-id="start"]'), { recordId: 'U2', name: 'Alpha Planning' });

        expect(crumbs(element)).toEqual(['Unit: All', 'Unit: Alpha Planning']);
        expect(reads()[0].blueprint).toEqual({ name: 'units', columns: [{ name: 'ParentBranchUnitId' }], filters: ["Id = 'U2'"] });
        expect(form(element).recordId).toBe('U2');
        expect(form(element).blueprint).toEqual({ name: 'units' });
        expect(form(element).viewFirst).toBe(true);

        // Units under units: the same edge goes up to the parent unit and down to the units under it.
        const ups = upLists(element);
        expect(ups.length).toBe(1);
        expect(ups[0].blueprint).toEqual({ name: 'units', filters: ["Id = 'U1'"], createable: false, updateable: false, deleteable: false });
        expect(ups[0].hideSearch).toBe(true);
        expect(all(element, '[data-id="up-title"]').map((title) => title.textContent)).toEqual(['Unit']);

        expect(downPanels(element).map((panel) => panel.title)).toEqual(['Units under it', 'Members', 'Households it services']);
        expect(panelTitled(element, 'Units under it').blueprint).toEqual({
            name: 'units',
            parameters: [{ name: 'ParentBranchUnitId', fixedValue: 'U2' }]
        });
        // A link row's list leads with the record it links to, marked open.
        expect(panelTitled(element, 'Households it services').blueprint.columns).toEqual([{ name: 'Account.Name', label: 'Household', open: true }]);
        expect(downPanels(element).every((panel) => panel.openInPlace)).toBe(true);
    });

    it('goes up to the record this one belongs to', async () => {
        const element = await mount({ structureName: 'explore' });
        await open(element.shadowRoot.querySelector('c-reform-panel[data-id="start"]'), { recordId: 'U2', name: 'Alpha Planning' });

        await open(upLists(element)[0], { recordId: 'U1', name: 'Alpha' });

        expect(crumbs(element)).toEqual(['Unit: All', 'Unit: Alpha Planning', 'Unit: Alpha']);
        expect(form(element).recordId).toBe('U1');
        expect(upLists(element).length).toBe(0);
    });

    it('lands a link row on the record it links to, and draws each kind of child as a list of its own', async () => {
        const element = await mount({ structureName: 'explore' });
        await open(element.shadowRoot.querySelector('c-reform-panel[data-id="start"]'), { recordId: 'U2', name: 'Alpha Planning' });

        await open(panelTitled(element, 'Households it services'), { recordId: 'C1', openId: 'H1', name: 'Rivera Household' });

        expect(crumbs(element)).toEqual(['Unit: All', 'Unit: Alpha Planning', 'Household: Rivera Household']);
        expect(form(element).recordId).toBe('H1');
        expect(downPanels(element).map((panel) => panel.title)).toEqual(['Accounts', 'Retirement accounts']);
        expect(panelTitled(element, 'Retirement accounts').blueprint).toEqual({
            name: 'accounts',
            recordTypeDeveloperName: 'Retirement',
            parameters: [{ name: 'Primary_Group__c', fixedValue: 'H1' }]
        });
    });

    it('opens a link row itself when it links to nothing', async () => {
        const element = await mount({ structureName: 'explore' });
        await open(element.shadowRoot.querySelector('c-reform-panel[data-id="start"]'), { recordId: 'U2', name: 'Alpha Planning' });

        await open(panelTitled(element, 'Households it services'), { recordId: 'C1', openId: undefined, name: undefined });

        expect(crumbs(element)[2]).toBe('Service');
        expect(form(element).recordId).toBe('C1');
    });

    it('fills a filter from the trail, and goes back to any step of it', async () => {
        const element = await mount({ structureName: 'explore' });
        await open(element.shadowRoot.querySelector('c-reform-panel[data-id="start"]'), { recordId: 'U2', name: 'Alpha Planning' });
        await open(panelTitled(element, 'Households it services'), { recordId: 'C1', openId: 'H1', name: 'Rivera Household' });
        await open(panelTitled(element, 'Accounts'), { recordId: 'F1', name: 'Elena IRA' });

        // An account belongs to its household and to its primary owner.
        expect(upLists(element).map((list) => list.blueprint.name)).toEqual(['households', 'people']);
        await open(upLists(element)[1], { recordId: 'P1', name: 'Elena Rivera' });

        expect(crumbs(element)).toEqual(['Unit: All', 'Unit: Alpha Planning', 'Household: Rivera Household', 'Account: Elena IRA', 'Person: Elena Rivera']);
        // The person's household is above them only one way: no list of the household's people.
        expect(upLists(element).map((list) => list.blueprint.name)).toEqual(['households']);
        expect(panelTitled(element, 'Owns here').blueprint).toEqual({
            name: 'accounts',
            parameters: [{ name: 'Primary_Owner__c', fixedValue: 'P1' }],
            filters: ["Primary_Group__c = 'H1'"],
            createable: false
        });

        all(element, '[data-id="crumb"]')[1].click();
        await flush();

        expect(crumbs(element)).toEqual(['Unit: All', 'Unit: Alpha Planning']);
        expect(form(element).recordId).toBe('U2');

        all(element, '[data-id="crumb"]')[0].click();
        await flush();

        expect(crumbs(element)).toEqual(['Unit: All']);
        expect(element.shadowRoot.querySelector('c-reform-panel[data-id="start"]')).not.toBeNull();
    });

    it('on a record page starts at the record, in the node that lists it, from a structure it is given', async () => {
        const element = await mount({ structure: STRUCTURE, recordId: 'P1' });

        expect(loadStructure).not.toHaveBeenCalled();
        expect(crumbs(element)).toEqual(['Person: Elena Rivera']);
        expect(form(element).recordId).toBe('P1');
        // The household is not on the trail, so the list that needs it waits, and says why.
        expect(panelTitled(element, 'Owns here')).toBeUndefined();
        expect(all(element, '[data-id="note"]').map((note) => note.textContent)).toEqual(['Owns here: shown when you come here through household']);
        expect(upLists(element).map((list) => list.blueprint.name)).toEqual(['households']);
    });

    it('starts at the node it is told to', async () => {
        const element = await mount({ structure: JSON.stringify(STRUCTURE), startNode: 'household' });

        expect(crumbs(element)).toEqual(['Household: All']);
        expect(element.shadowRoot.querySelector('c-reform-panel[data-id="start"]').blueprint).toEqual({ name: 'households' });
    });

    it('reads the record again after a save, so what it belongs to is current', async () => {
        const element = await mount({ structureName: 'explore' });
        await open(element.shadowRoot.querySelector('c-reform-panel[data-id="start"]'), { recordId: 'U2', name: 'Alpha Planning' });
        const before = reads().length;

        form(element).dispatchEvent(new CustomEvent('saved', { detail: { recordId: 'U2' } }));
        await flush();

        expect(reads().length).toBe(before + 1);
        expect(crumbs(element)).toEqual(['Unit: All', 'Unit: Alpha Planning']);
    });

    it('loads the other lists again when a record is saved or deleted in one, and leaves the form alone', async () => {
        const element = await mount({ structureName: 'explore' });
        await open(element.shadowRoot.querySelector('c-reform-panel[data-id="start"]'), { recordId: 'U2', name: 'Alpha Planning' });
        const shown = form(element);
        const members = panelTitled(element, 'Members');
        const others = downPanels(element).filter((panel) => panel !== members);
        const refreshed = [...others, ...upLists(element)].map((list) => jest.spyOn(list, 'refresh'));
        const own = jest.spyOn(members, 'refresh');
        const readsBefore = reads().length;

        members.dispatchEvent(new CustomEvent('saved', { detail: { recordId: 'M1' } }));
        await flush();

        expect(refreshed.length).toBe(3);
        refreshed.forEach((refresh) => expect(refresh).toHaveBeenCalledTimes(1));
        expect(own).not.toHaveBeenCalled();
        expect(form(element)).toBe(shown);
        expect(reads().length).toBe(readsBefore);

        members.dispatchEvent(new CustomEvent('deleted', { detail: { recordId: 'M1' } }));
        await flush();

        refreshed.forEach((refresh) => expect(refresh).toHaveBeenCalledTimes(2));
    });

    it('draws the place afresh when asked, at a record and at the start', async () => {
        const element = await mount({ structureName: 'explore' });
        const startBefore = listPage.mock.calls.length;

        element.shadowRoot.querySelector('[data-id="refresh"]').click();
        await flush();

        expect(listPage.mock.calls.length).toBeGreaterThan(startBefore);
        expect(crumbs(element)).toEqual(['Unit: All']);

        await open(element.shadowRoot.querySelector('c-reform-panel[data-id="start"]'), { recordId: 'U2', name: 'Alpha Planning' });
        const shown = form(element);
        const readsBefore = reads().length;

        element.shadowRoot.querySelector('[data-id="refresh"]').click();
        await flush();

        expect(reads().length).toBe(readsBefore + 1);
        expect(form(element)).not.toBe(shown);
        expect(crumbs(element)).toEqual(['Unit: All', 'Unit: Alpha Planning']);
    });

    it('shows the mistakes in a structure and works with the rest', async () => {
        loadStructure.mockResolvedValue(JSON.stringify({ ...STRUCTURE, edges: [...STRUCTURE.edges, { parent: 'unit', child: 'ghost', field: 'X__c' }] }));
        const element = await mount({ structureName: 'explore' });

        expect(all(element, '[data-id="problem"]').map((problem) => problem.textContent)).toEqual(['Edge 8: child ghost is not a node']);
        expect(crumbs(element)).toEqual(['Unit: All']);
    });

    it('asks for a structure when it has none, and shows a failure to load one', async () => {
        const unset = await mount({});
        expect(unset.shadowRoot.querySelector('[data-id="failure"]').textContent).toBe('Choose a structure for this navigator.');

        loadStructure.mockRejectedValue({ body: { message: 'There is no stored blueprint named nope' } });
        const missing = await mount({ structureName: 'nope' });
        expect(missing.shadowRoot.querySelector('[data-id="failure"]').textContent).toBe('There is no stored blueprint named nope');
    });

    describe('with something typed and not saved', () => {
        const crumb = (element) => element.shadowRoot.querySelector('[data-id="crumb"]');

        it('asks before going back along the trail, and stays when the answer is no', async () => {
            LightningConfirm.open = jest.fn().mockResolvedValue(false);
            const element = await typing();
            const shown = form(element);

            crumb(element).click();
            await flush();

            expect(LightningConfirm.open).toHaveBeenCalledWith(LEAVING);
            expect(crumbs(element)).toEqual(['Unit: All', 'Unit: Alpha Planning']);
            expect(form(element)).toBe(shown);
            expect(shown.unsaved).toBe(true);
        });

        it('moves on when the answer is yes', async () => {
            LightningConfirm.open = jest.fn().mockResolvedValue(true);
            const element = await typing();

            crumb(element).click();
            await flush();

            expect(LightningConfirm.open).toHaveBeenCalledTimes(1);
            expect(crumbs(element)).toEqual(['Unit: All']);
        });

        it('asks nothing when the form is only open, or a value was typed back', async () => {
            LightningConfirm.open = jest.fn().mockResolvedValue(false);
            const element = await editing();
            type(form(element), 'Name', 'Renamed');
            type(form(element), 'Name', 'Alpha Planning');

            crumb(element).click();
            await flush();

            expect(LightningConfirm.open).not.toHaveBeenCalled();
            expect(crumbs(element)).toEqual(['Unit: All']);
        });

        it('asks before opening a record from a list, down or up', async () => {
            LightningConfirm.open = jest.fn().mockResolvedValue(false);
            const element = await typing();

            await open(panelTitled(element, 'Units under it'), { recordId: 'U1', name: 'Alpha' });
            await open(upLists(element)[0], { recordId: 'U1', name: 'Alpha' });

            expect(LightningConfirm.open).toHaveBeenCalledTimes(2);
            expect(LightningConfirm.open).toHaveBeenLastCalledWith(LEAVING);
            expect(crumbs(element)).toEqual(['Unit: All', 'Unit: Alpha Planning']);

            LightningConfirm.open.mockResolvedValue(true);
            await open(upLists(element)[0], { recordId: 'U1', name: 'Alpha' });
            expect(crumbs(element)).toEqual(['Unit: All', 'Unit: Alpha Planning', 'Unit: Alpha']);
        });

        it('asks before loading the place again', async () => {
            LightningConfirm.open = jest.fn().mockResolvedValue(false);
            const element = await typing();
            const shown = form(element);
            const readsBefore = reads().length;

            element.shadowRoot.querySelector('[data-id="refresh"]').click();
            await flush();

            expect(LightningConfirm.open).toHaveBeenCalledWith(RELOADING);
            expect(reads().length).toBe(readsBefore);
            expect(form(element)).toBe(shown);

            LightningConfirm.open.mockResolvedValue(true);
            element.shadowRoot.querySelector('[data-id="refresh"]').click();
            await flush();
            expect(reads().length).toBe(readsBefore + 1);
            expect(form(element)).not.toBe(shown);
        });

        it("asks for a list's open form as for the record's own, at a record and at the start", async () => {
            LightningConfirm.open = jest.fn().mockResolvedValue(false);
            const element = await typingAMember();
            const members = panelTitled(element, 'Members');

            crumb(element).click();
            await flush();

            expect(LightningConfirm.open).toHaveBeenCalledWith(LEAVING);
            expect(panelTitled(element, 'Members')).toBe(members);
            expect(members.unsaved).toBe(true);

            LightningConfirm.open.mockResolvedValue(true);
            crumb(element).click();
            await flush();
            expect(crumbs(element)).toEqual(['Unit: All']);

            // The start list's New, with something typed, and the place loaded again.
            LightningConfirm.open = jest.fn().mockResolvedValue(false);
            const start = element.shadowRoot.querySelector('c-reform-panel[data-id="start"]');
            start.shadowRoot.querySelector('c-reform-list').dispatchEvent(new CustomEvent('new'));
            await flush();
            type(start.shadowRoot.querySelector('c-reform-entry'), 'Role__c', 'Advisor');
            element.shadowRoot.querySelector('[data-id="refresh"]').click();
            await flush();
            expect(LightningConfirm.open).toHaveBeenCalledWith(RELOADING);
            expect(element.shadowRoot.querySelector('c-reform-panel[data-id="start"]')).toBe(start);
        });

        it("leaves a list's open form as it is when the record's own form is saved, and reads the place again", async () => {
            LightningConfirm.open = jest.fn();
            const element = await typingAMember();
            const shown = form(element);
            const members = panelTitled(element, 'Members');
            const others = [...downPanels(element).filter((panel) => panel !== members), ...upLists(element)].map((list) => jest.spyOn(list, 'refresh'));
            const readsBefore = reads().length;

            shown.dispatchEvent(new CustomEvent('saved', { detail: { recordId: 'U2' } }));
            await flush();

            expect(LightningConfirm.open).not.toHaveBeenCalled();
            expect(reads().length).toBe(readsBefore + 1);
            expect(form(element)).toBe(shown);
            expect(panelTitled(element, 'Members')).toBe(members);
            expect(members.unsaved).toBe(true);
            expect(others.length).toBe(3);
            others.forEach((refresh) => expect(refresh).toHaveBeenCalledTimes(1));
            expect(crumbs(element)).toEqual(['Unit: All', 'Unit: Alpha Planning']);
        });

        it("leaves a list's open form as it is when the record's own form is cancelled", async () => {
            const element = await typingAMember();
            const members = panelTitled(element, 'Members');

            form(element).dispatchEvent(new CustomEvent('cancel'));
            await flush();

            expect(panelTitled(element, 'Members')).toBe(members);
            expect(members.unsaved).toBe(true);
        });
    });

    describe('the access lens', () => {
        const picker = (element) => element.shadowRoot.querySelector('lightning-record-picker[data-id="lens-user"]');
        const here = (element) => element.shadowRoot.querySelector('[data-id="lens-here"]');
        async function choose(element, recordId) {
            picker(element).dispatchEvent(new CustomEvent('change', { detail: { recordId } }));
            await flush();
        }

        it('is not offered without the permission', async () => {
            const element = await mount({ structureName: 'explore' });
            expect(element.shadowRoot.querySelector('[data-id="lens-bar"]')).toBeNull();
        });

        it('offers active users to see access as, and gives every list the one chosen', async () => {
            lensAllowed.mockResolvedValue(true);
            recordAccess.mockResolvedValue({ U2: 'Read' });
            const element = await mount({ structureName: 'explore' });

            expect(picker(element).objectApiName).toBe('User');
            expect(picker(element).filter).toEqual({ criteria: [{ fieldPath: 'IsActive', operator: 'eq', value: true }] });
            await choose(element, '005U');
            expect(element.shadowRoot.querySelector('c-reform-panel[data-id="start"]').lensUserId).toBe('005U');

            await open(element.shadowRoot.querySelector('c-reform-panel[data-id="start"]'), { recordId: 'U2', name: 'Alpha Planning' });

            expect(upLists(element).every((list) => list.lensUserId === '005U')).toBe(true);
            expect(downPanels(element).every((panel) => panel.lensUserId === '005U')).toBe(true);
            expect(recordAccess).toHaveBeenCalledWith({ userId: '005U', recordIds: ['U2'] });
            expect(here(element).textContent).toBe('Their access to this record: Read');
        });

        it('says Not known for a record with no answer, and is cleared with the user', async () => {
            lensAllowed.mockResolvedValue(true);
            const element = await mount({ structureName: 'explore' });
            await open(element.shadowRoot.querySelector('c-reform-panel[data-id="start"]'), { recordId: 'U2', name: 'Alpha Planning' });

            await choose(element, '005U');
            expect(here(element).textContent).toBe('Their access to this record: Not known');

            await choose(element, null);
            expect(here(element)).toBeNull();
            expect(downPanels(element).every((panel) => panel.lensUserId === undefined)).toBe(true);
        });
    });

    describe("a node's actions", () => {
        const WITH_ACTIONS = {
            ...STRUCTURE,
            nodes: {
                ...STRUCTURE.nodes,
                unit: {
                    ...STRUCTURE.nodes.unit,
                    actions: [
                        { label: 'Copy', type: 'apex', namespace: 'unif', name: 'CloneAction', confirm: 'Copy this unit?' },
                        { label: 'Submit', type: 'flow', name: 'Submit_Unit' }
                    ]
                }
            }
        };
        const buttons = (element) => all(element, 'lightning-button[data-id="action"]');
        const button = (element, label) => buttons(element).find((found) => found.label === label);
        async function atAlphaPlanning(properties) {
            const element = await mount(properties);
            await open(element.shadowRoot.querySelector('c-reform-panel[data-id="start"]'), { recordId: 'U2', name: 'Alpha Planning' });
            return element;
        }

        beforeEach(() => {
            loadStructure.mockResolvedValue(JSON.stringify(WITH_ACTIONS));
        });

        it('are buttons on the record, not on the start list', async () => {
            const element = await mount({ structureName: 'explore' });
            expect(buttons(element)).toEqual([]);
            await open(element.shadowRoot.querySelector('c-reform-panel[data-id="start"]'), { recordId: 'U2', name: 'Alpha Planning' });
            expect(buttons(element).map((found) => found.label)).toEqual(['Copy', 'Submit']);
        });

        it('run for the record here, and the place is drawn afresh', async () => {
            runAction.mockResolvedValue({ succeeded: true, message: 'Submit: done', openId: null });
            const element = await atAlphaPlanning({ structureName: 'explore' });
            const readsBefore = reads().length;

            button(element, 'Submit').click();
            await flush();

            expect(runAction).toHaveBeenCalledWith({ structureName: 'explore', node: 'unit', label: 'Submit', recordId: 'U2' });
            expect(reads().length).toBe(readsBefore + 1);
            expect(crumbs(element)).toEqual(['Unit: All', 'Unit: Alpha Planning']);
        });

        it('ask their question first, and open the record an action made', async () => {
            LightningConfirm.open = jest.fn().mockResolvedValue(true);
            runAction.mockResolvedValue({ succeeded: true, message: 'Copy: done', openId: 'U1' });
            const element = await atAlphaPlanning({ structureName: 'explore' });

            button(element, 'Copy').click();
            await flush();

            expect(LightningConfirm.open).toHaveBeenCalledWith({ label: 'Copy', message: 'Copy this unit?', theme: 'warning' });
            expect(crumbs(element)).toEqual(['Unit: All', 'Unit: Alpha Planning', 'Unit: Alpha']);
        });

        it('do not run when the question is answered no', async () => {
            LightningConfirm.open = jest.fn().mockResolvedValue(false);
            const element = await atAlphaPlanning({ structureName: 'explore' });
            button(element, 'Copy').click();
            await flush();
            expect(runAction).not.toHaveBeenCalled();
        });

        it('ask first about anything typed and not saved, since they work on the stored record', async () => {
            const lost = {
                label: 'Unsaved changes',
                message: 'Copy works on the record as it is stored, and what you changed here and have not saved is lost. Go on?',
                theme: 'warning'
            };
            LightningConfirm.open = jest.fn().mockResolvedValue(false);
            runAction.mockResolvedValue({ succeeded: true, message: 'Copy: done', openId: null });
            const element = await typing();

            button(element, 'Copy').click();
            await flush();
            expect(LightningConfirm.open).toHaveBeenCalledTimes(1);
            expect(LightningConfirm.open).toHaveBeenCalledWith(lost);
            expect(runAction).not.toHaveBeenCalled();
            expect(form(element).unsaved).toBe(true);

            // Yes to that, and then the action's own question.
            LightningConfirm.open = jest.fn().mockResolvedValue(true);
            button(element, 'Copy').click();
            await flush();
            expect(LightningConfirm.open.mock.calls.map(([asked]) => asked.label)).toEqual(['Unsaved changes', 'Copy']);
            expect(runAction).toHaveBeenCalledTimes(1);
        });

        it("show the server's refusal", async () => {
            runAction.mockRejectedValue({ body: { message: 'That record does not exist, or you cannot see it' } });
            const element = await atAlphaPlanning({ structureName: 'explore' });
            button(element, 'Submit').click();
            await flush();
            expect(element.shadowRoot.querySelector('[data-id="failure"]').textContent).toBe('That record does not exist, or you cannot see it');
        });

        it('are not offered from a structure given whole, and a note says why', async () => {
            const element = await atAlphaPlanning({ structure: WITH_ACTIONS });
            expect(buttons(element)).toEqual([]);
            expect(all(element, '[data-id="note"]').map((note) => note.textContent)).toContain('Actions run only from a stored structure, so this one shows none.');
        });

        describe('with a showWhen rule', () => {
            const RULE = "Status__c = 'Draft'";
            const RULED = {
                ...STRUCTURE,
                nodes: {
                    ...STRUCTURE.nodes,
                    unit: {
                        ...STRUCTURE.nodes.unit,
                        actions: [
                            { label: 'Submit', type: 'flow', name: 'Submit_Unit', showWhen: RULE },
                            { label: 'Copy', type: 'apex', namespace: 'unif', name: 'CloneAction' }
                        ]
                    }
                }
            };
            // What the server answers to the rule: the record while it is a draft, no row once it is not.
            let draft;
            let problems;
            const ruleReads = () => listPage.mock.calls.map(([request]) => request).filter((request) => (request.blueprint.filters || []).includes(RULE));
            const labels = (element) => buttons(element).map((found) => found.label);

            beforeEach(() => {
                draft = true;
                problems = [];
                loadStructure.mockResolvedValue(JSON.stringify(RULED));
                listPage.mockImplementation(async (request) => {
                    const view = await table(request);
                    if (!(request.blueprint.filters || []).includes(RULE)) {
                        return view;
                    }
                    // A rule the server cannot read is dropped, so the row comes back, with a problem.
                    return problems.length ? { ...view, problems } : draft ? view : { ...view, rows: [], total: 0 };
                });
            });

            it('is asked of the server as one more filter on the record, and a row back draws the button', async () => {
                const element = await atAlphaPlanning({ structureName: 'explore' });

                expect(ruleReads().map((request) => request.blueprint)).toEqual([{ name: 'units', columns: [], filters: ["Id = 'U2'", RULE] }]);
                expect(ruleReads()[0].pageSize).toBe(1);
                expect(labels(element)).toEqual(['Submit', 'Copy']);
            });

            it('draws no button on a record that does not meet it', async () => {
                draft = false;
                const element = await atAlphaPlanning({ structureName: 'explore' });
                expect(labels(element)).toEqual(['Copy']);
                expect(all(element, '[data-id="note"]')).toEqual([]);
            });

            it('is asked again when the action has run, so a button that did its work goes', async () => {
                runAction.mockImplementation(async () => {
                    draft = false;
                    return { succeeded: true, message: 'Submit: done', openId: null };
                });
                const element = await atAlphaPlanning({ structureName: 'explore' });

                button(element, 'Submit').click();
                await flush();

                expect(ruleReads().length).toBe(2);
                expect(labels(element)).toEqual(['Copy']);
            });

            it('draws no button when the server cannot read the rule, and a note says what it said', async () => {
                problems = [`Cannot read the filter rule "${RULE}": No such column 'Status__c'`];
                const element = await atAlphaPlanning({ structureName: 'explore' });

                expect(labels(element)).toEqual(['Copy']);
                expect(all(element, '[data-id="note"]').map((note) => note.textContent)).toEqual([
                    `Submit is not offered: Cannot read the filter rule "${RULE}": No such column 'Status__c'`
                ]);
            });

            it('draws no button when the rule cannot be asked', async () => {
                listPage.mockImplementation((request) =>
                    (request.blueprint.filters || []).includes(RULE) ? Promise.reject({ body: { message: 'You cannot see units' } }) : table(request)
                );
                const element = await atAlphaPlanning({ structureName: 'explore' });

                expect(labels(element)).toEqual(['Copy']);
                expect(all(element, '[data-id="note"]').map((note) => note.textContent)).toEqual(['Submit is not offered: You cannot see units']);
            });

            it('is not asked from a structure given whole, which shows no actions', async () => {
                const element = await atAlphaPlanning({ structure: RULED });
                expect(ruleReads()).toEqual([]);
                expect(labels(element)).toEqual([]);
            });
        });
    });
});

describe('c-reform-navigator offering an interview', () => {
    // The list of a unit's service rows offers an interview that starts at a service row.
    const OFFERING = {
        ...STRUCTURE,
        edges: STRUCTURE.edges.map((edge) => (edge.child === 'served' ? { ...edge, application: 'onboard' } : edge)),
        applications: { onboard: { label: 'Take on a service', start: 'served', steps: [] } }
    };

    beforeEach(() => {
        listPage.mockImplementation(table);
        computeForm.mockResolvedValue({ label: 'Record', recordId: null, problems: [], parts: [] });
        computeNamedForm.mockResolvedValue({ label: 'Record', recordId: null, problems: [], parts: [] });
        lensAllowed.mockResolvedValue(false);
        recordAccess.mockResolvedValue({});
    });

    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
    });

    async function atAlphaPlanning(structure, properties = { structureName: 'explore' }) {
        loadStructure.mockResolvedValue(JSON.stringify(structure));
        const element = await mount(properties);
        await open(element.shadowRoot.querySelector('c-reform-panel[data-id="start"]'), { recordId: 'U2', name: 'Alpha Planning' });
        return element;
    }

    const interview = (element) => element.shadowRoot.querySelector('c-reform-application[data-id="interview"]');

    it('offers it on the list whose edge names it, and opens it there, filed under the place', async () => {
        const element = await atAlphaPlanning(OFFERING);

        const served = panelTitled(element, 'Households it services');
        expect(served.offers).toEqual([{ name: 'onboard', label: 'Take on a service' }]);
        expect(panelTitled(element, 'Members').offers).toEqual([]);

        served.dispatchEvent(new CustomEvent('offer', { detail: { name: 'onboard' } }));
        await flush();

        const opened = interview(element);
        expect(opened.application.name).toBe('onboard');
        expect(opened.structureName).toBe('explore');
        expect(opened.parameters).toEqual([{ name: 'BranchUnitId', fixedValue: 'U2' }]);
        expect(downPanels(element)).toHaveLength(0);
        expect(crumbs(element)).toEqual(['Unit: All', 'Unit: Alpha Planning']);
    });

    it('moves to what the interview made, as the list\'s row would open it', async () => {
        const element = await atAlphaPlanning(OFFERING);
        panelTitled(element, 'Households it services').dispatchEvent(new CustomEvent('offer', { detail: { name: 'onboard' } }));
        await flush();

        interview(element).dispatchEvent(new CustomEvent('saved', { detail: { startId: 'C1' } }));
        await flush();

        expect(interview(element)).toBeNull();
        expect(crumbs(element)).toEqual(['Unit: All', 'Unit: Alpha Planning', 'Household: Rivera Household']);
    });

    it('goes back to the place when the interview is cancelled', async () => {
        const element = await atAlphaPlanning(OFFERING);
        panelTitled(element, 'Households it services').dispatchEvent(new CustomEvent('offer', { detail: { name: 'onboard' } }));
        await flush();

        interview(element).dispatchEvent(new CustomEvent('cancel'));
        await flush();

        expect(interview(element)).toBeNull();
        expect(panelTitled(element, 'Households it services')).toBeTruthy();
    });

    // The same list offers one that starts at the household its rows open, given the unit's name.
    const OPENING = {
        ...STRUCTURE,
        edges: STRUCTURE.edges.map((edge) => (edge.child === 'served' ? { ...edge, application: { name: 'onboard', fill: { Territory_Code__c: 'Name' } } } : edge)),
        applications: { onboard: { label: 'Onboard a household', start: 'household', steps: [] } }
    };
    const makingHouseholds = (canCreate) => (request) => {
        const answer = (view) => ({ ...view, canCreate: request.blueprint.name === 'households' ? canCreate : false });
        return Promise.resolve(table(request)).then(answer);
    };

    it('offers one that starts at what the rows open to whoever may make that, row or no row', async () => {
        listPage.mockImplementation(makingHouseholds(true));
        const element = await atAlphaPlanning(OPENING);
        const served = panelTitled(element, 'Households it services');
        expect(served.offers).toEqual([{ name: 'onboard', label: 'Onboard a household', allowed: true }]);

        served.dispatchEvent(new CustomEvent('offer', { detail: { name: 'onboard' } }));
        await flush();
        expect(interview(element).parameters).toEqual([{ name: 'Territory_Code__c', fixedValue: 'Alpha Planning' }]);

        interview(element).dispatchEvent(new CustomEvent('saved', { detail: { startId: 'H1' } }));
        await flush();
        expect(crumbs(element)).toEqual(['Unit: All', 'Unit: Alpha Planning', 'Household: Rivera Household']);
    });

    it('does not allow it to whoever may not make the start', async () => {
        listPage.mockImplementation(makingHouseholds(false));
        const element = await atAlphaPlanning(OPENING);
        expect(panelTitled(element, 'Households it services').offers[0].allowed).toBe(false);
    });

    it('does not open it at a place with nothing to give the start, and says so', async () => {
        const structure = JSON.parse(JSON.stringify(OPENING));
        structure.edges.find((edge) => edge.application).application.fill = { Territory_Code__c: 'Code__c' };
        listPage.mockImplementation(makingHouseholds(true));
        const element = await atAlphaPlanning(structure);
        panelTitled(element, 'Households it services').dispatchEvent(new CustomEvent('offer', { detail: { name: 'onboard' } }));
        await flush();

        expect(interview(element)).toBeNull();
        expect(element.shadowRoot.querySelector('[data-id="failure"]').textContent).toBe(
            'This Unit has no Code__c that can be read, which Territory_Code__c is filled from.'
        );
    });

    it('offers none from a structure given whole, since only a stored one is saved from', async () => {
        loadStructure.mockResolvedValue(JSON.stringify(OFFERING));
        const element = await mount({ structure: OFFERING });
        await open(element.shadowRoot.querySelector('c-reform-panel[data-id="start"]'), { recordId: 'U2', name: 'Alpha Planning' });

        expect(panelTitled(element, 'Households it services').offers).toEqual([]);
    });
});
