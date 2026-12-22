import { createElement } from 'lwc';
import ReformEntry from 'c/reformEntry';
import computeForm from '@salesforce/apex/ReformApi.form';
import computeNamedForm from '@salesforce/apex/ReformApi.formWithNames';
import listPage from '@salesforce/apex/ReformApi.table';
import { getPicklistValuesByRecordType } from 'lightning/uiObjectInfoApi';

jest.mock('@salesforce/apex/ReformApi.form', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/ReformApi.formWithNames', () => ({ default: jest.fn() }), { virtual: true });
// The table a lookup's record is chosen from is Reform's own list.
jest.mock('@salesforce/apex/ReformApi.table', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/ReformApi.remove', () => ({ default: jest.fn() }), { virtual: true });

const BLUEPRINT = { sobjectName: 'Opportunity' };
const DEAL_ID = '006000000000001AAA';

function part(overrides) {
    return { kind: 'FIELD', width: 12, visible: true, problems: [], required: false, readOnly: false, reactive: false, ...overrides };
}

function view(overrides = {}) {
    return {
        objectName: 'Opportunity',
        label: 'Deal',
        recordId: null,
        saved: false,
        problems: [],
        parts: [
            part({ name: 'Name', label: 'Name', dataType: 'STRING', value: null, required: true }),
            part({ name: 'Amount', label: 'Amount', dataType: 'CURRENCY', value: null, reactive: true, width: 6 }),
            part({ name: 'NextStep', label: 'Next Step', dataType: 'STRING', value: 'Call', visible: false }),
            part({
                name: 'StageName',
                label: 'Stage',
                dataType: 'PICKLIST',
                value: 'Prospecting',
                options: [{ label: 'Prospecting', value: 'Prospecting' }]
            }),
            part({ name: 'AccountId', label: 'Account', dataType: 'REFERENCE', lookupTo: 'Account', value: null, reactive: true }),
            part({ name: 'IsPrivate', label: 'Private', dataType: 'BOOLEAN', value: true }),
            part({ name: 'Description', label: 'Description', dataType: 'TEXTAREA', value: 'Notes' }),
            part({ kind: 'HEADING', content: 'About the deal' }),
            part({ kind: 'RICH_TEXT', content: '<b>Acme</b>' }),
            part({ kind: 'SPACER' })
        ],
        ...overrides
    };
}

async function flush() {
    for (let turn = 0; turn < 6; turn++) {
        // eslint-disable-next-line no-await-in-loop
        await Promise.resolve();
    }
}

async function mount(properties = {}) {
    const element = createElement('c-reform-entry', { is: ReformEntry });
    Object.assign(element, { blueprint: BLUEPRINT }, properties);
    document.body.appendChild(element);
    await flush();
    return element;
}

function inputFor(element, field) {
    return element.shadowRoot.querySelector(`[data-field="${field}"]`);
}

const COMPANIES = {
    label: 'Account',
    pluralLabel: 'Accounts',
    problems: [],
    columns: [{ name: 'Name', label: 'Account', dataType: 'STRING', problems: [], opens: 'Id' }],
    rows: [{ Id: '001000000000002AAA', Name: 'Acme' }],
    total: 1,
    pageSize: 5,
    skip: 0,
    canCreate: true,
    canEdit: false,
    canDelete: false
};

// The deal form with an account lookup that offers a table of companies to choose from.
function withPick(overrides = {}) {
    const offered = view();
    offered.parts[4] = part({
        name: 'AccountId',
        label: 'Account',
        dataType: 'REFERENCE',
        lookupTo: 'Account',
        value: null,
        pickBlueprint: 'companies',
        ...overrides
    });
    return offered;
}

function choose(element, recordId, name) {
    element.shadowRoot.querySelector('[data-id="pick-list"]').dispatchEvent(new CustomEvent('open', { detail: { recordId, openId: recordId, name } }));
}

function change(input, detail) {
    input.dispatchEvent(new CustomEvent('change', { detail }));
}

describe('c-reform-entry', () => {
    beforeEach(() => {
        computeForm.mockResolvedValue(view());
        listPage.mockResolvedValue(COMPANIES);
    });

    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
        jest.useRealTimers();
    });

    it('asks the server for the form and draws each visible part with a control for its type', async () => {
        const element = await mount();
        const root = element.shadowRoot;

        expect(computeForm).toHaveBeenCalledWith({ blueprint: BLUEPRINT, values: {}, save: false });
        expect(root.querySelector('[data-id="title"]').textContent).toBe('New Deal');

        const name = inputFor(element, 'Name');
        expect(name.tagName).toBe('LIGHTNING-INPUT');
        expect(name.type).toBe('text');
        expect(name.required).toBe(true);

        const amount = inputFor(element, 'Amount');
        expect(amount.type).toBe('number');
        expect(amount.formatter).toBe('currency');
        expect(amount.parentElement.className).toContain('slds-medium-size_6-of-12');

        expect(inputFor(element, 'NextStep')).toBeNull();

        const stage = inputFor(element, 'StageName');
        expect(stage.tagName).toBe('LIGHTNING-COMBOBOX');
        expect(stage.value).toBe('Prospecting');
        expect(stage.options).toEqual([{ label: 'Prospecting', value: 'Prospecting' }]);

        const account = inputFor(element, 'AccountId');
        expect(account.tagName).toBe('LIGHTNING-RECORD-PICKER');
        expect(account.objectApiName).toBe('Account');

        const isPrivate = inputFor(element, 'IsPrivate');
        expect(isPrivate.type).toBe('checkbox');
        expect(isPrivate.checked).toBe(true);

        expect(inputFor(element, 'Description').tagName).toBe('LIGHTNING-TEXTAREA');
        expect(root.querySelector('[data-id="heading"]').textContent).toBe('About the deal');
        expect(root.querySelector('[data-id="rich-text"]').value).toBe('<b>Acme</b>');
        expect(root.querySelector('[data-id="save"]')).not.toBeNull();
    });

    it('asks again, after a pause, when a field the blueprint depends on changes', async () => {
        jest.useFakeTimers();
        const element = await mount();

        change(inputFor(element, 'Amount'), { value: '2500' });
        expect(computeForm).toHaveBeenCalledTimes(1);

        jest.advanceTimersByTime(400);
        await flush();

        expect(computeForm).toHaveBeenCalledTimes(2);
        expect(computeForm).toHaveBeenLastCalledWith({ blueprint: BLUEPRINT, values: { Amount: 2500 }, save: false });
    });

    it('keeps other changes to itself until they are needed', async () => {
        jest.useFakeTimers();
        const element = await mount();

        change(inputFor(element, 'Name'), { value: 'Big deal' });
        jest.advanceTimersByTime(1000);
        await flush();
        expect(computeForm).toHaveBeenCalledTimes(1);

        change(inputFor(element, 'AccountId'), { recordId: '001000000000001AAA' });
        jest.advanceTimersByTime(400);
        await flush();
        expect(computeForm).toHaveBeenLastCalledWith({
            blueprint: BLUEPRINT,
            values: { Name: 'Big deal', AccountId: '001000000000001AAA' },
            save: false
        });
    });

    it('sends each kind of value as the server expects it', async () => {
        jest.useFakeTimers();
        const element = await mount();
        const isPrivate = inputFor(element, 'IsPrivate');

        change(inputFor(element, 'Name'), { value: '' });
        isPrivate.checked = false;
        change(isPrivate, {});
        change(inputFor(element, 'AccountId'), { recordId: null });
        change(inputFor(element, 'Amount'), { value: '12.5' });
        jest.advanceTimersByTime(400);
        await flush();

        expect(computeForm).toHaveBeenLastCalledWith({
            blueprint: BLUEPRINT,
            values: { Name: null, IsPrivate: false, AccountId: null, Amount: 12.5 },
            save: false
        });
    });

    it('saves what changed, shows the saved record and tells its host', async () => {
        computeForm.mockResolvedValue(view({ recordId: DEAL_ID }));
        const element = await mount({ recordId: DEAL_ID });
        const saved = jest.fn();
        const toast = jest.fn();
        element.addEventListener('saved', saved);
        element.addEventListener('lightning__showtoast', toast);
        expect(element.shadowRoot.querySelector('[data-id="title"]').textContent).toBe('Edit Deal');
        expect(computeForm).toHaveBeenLastCalledWith({ blueprint: BLUEPRINT, values: { Id: DEAL_ID }, save: false });

        change(inputFor(element, 'Name'), { value: 'Renamed' });
        element.shadowRoot.querySelector('[data-id="save"]').click();
        await flush();

        expect(computeForm).toHaveBeenLastCalledWith({ blueprint: BLUEPRINT, values: { Name: 'Renamed', Id: DEAL_ID }, save: true });
        expect(saved).toHaveBeenCalledTimes(1);
        expect(saved.mock.calls[0][0].detail).toEqual({ recordId: DEAL_ID });
        expect(toast.mock.calls[0][0].detail.title).toBe('Deal saved');
    });

    it('can be saved by its host, which may hide the buttons', async () => {
        computeForm.mockResolvedValue(view({ recordId: DEAL_ID }));
        const element = await mount({ hideActions: true });
        expect(element.shadowRoot.querySelector('[data-id="save"]')).toBeNull();

        await expect(element.save()).resolves.toBe(DEAL_ID);
        expect(computeForm).toHaveBeenLastCalledWith({ blueprint: BLUEPRINT, values: {}, save: true });
    });

    it('shows the message the server gives when something fails', async () => {
        const element = await mount();
        computeForm.mockRejectedValue({ body: { message: 'Required: Name' } });
        const saved = jest.fn();
        element.addEventListener('saved', saved);

        element.shadowRoot.querySelector('[data-id="save"]').click();
        await flush();

        expect(element.shadowRoot.querySelector('[data-id="failure"]').textContent).toBe('Required: Name');
        expect(saved).not.toHaveBeenCalled();
    });

    it('lists the mistakes in a blueprint, saying where they are', async () => {
        computeForm.mockResolvedValue(
            view({
                problems: ['Opportunity has no record type Nope'],
                parts: [part({ kind: 'FIELD', visible: false, problems: ['Opportunity has no field named Nope__c'] })]
            })
        );
        const element = await mount();

        const listed = [...element.shadowRoot.querySelectorAll('[data-id="problem"]')].map((item) => item.textContent);
        expect(listed).toEqual(['Opportunity has no record type Nope', 'Element 1: Opportunity has no field named Nope__c']);
    });

    it('loads again when it is given another record', async () => {
        const element = await mount();
        element.recordId = DEAL_ID;
        await flush();

        expect(computeForm).toHaveBeenCalledTimes(2);
        expect(computeForm).toHaveBeenLastCalledWith({ blueprint: BLUEPRINT, values: { Id: DEAL_ID }, save: false });
    });

    it('offers to make the record a lookup points at, and saves it with the form', async () => {
        const offered = view();
        offered.parts[4] = part({
            name: 'AccountId',
            label: 'Account',
            dataType: 'REFERENCE',
            lookupTo: 'Account',
            value: null,
            createBlueprint: 'new_company',
            createLabel: 'New Account'
        });
        computeForm.mockResolvedValue(offered);
        const element = await mount();
        const asked = jest.fn();
        element.addEventListener('createrecord', asked);

        const make = element.shadowRoot.querySelector('[data-id="make"]');
        expect(make.label).toBe('New Account');
        make.click();
        expect(asked.mock.calls[0][0].detail).toEqual({ field: 'AccountId', blueprint: { name: 'new_company' }, label: 'New Account' });

        element.useNewRecord('AccountId', { Name: 'Acme' }, 'Acme');
        await flush();
        expect(element.shadowRoot.querySelector('lightning-record-picker')).toBeNull();
        expect(element.shadowRoot.querySelector('[data-id="made"]').label).toBe('Acme');

        await element.save();
        expect(computeForm).toHaveBeenLastCalledWith({ blueprint: BLUEPRINT, values: { AccountId: { create: { Name: 'Acme' } } }, save: true });
    });

    it('goes back to picking when the record to make is removed', async () => {
        const offered = view();
        offered.parts[4] = part({ name: 'AccountId', label: 'Account', dataType: 'REFERENCE', lookupTo: 'Account', value: null, createBlueprint: 'x', createLabel: 'New Account' });
        computeForm.mockResolvedValue(offered);
        const element = await mount();
        element.useNewRecord('AccountId', { Name: 'Acme' }, 'Acme');
        await flush();

        element.shadowRoot.querySelector('[data-id="made"]').dispatchEvent(new CustomEvent('remove'));
        await flush();

        expect(element.shadowRoot.querySelector('[data-id="made"]')).toBeNull();
        expect(element.shadowRoot.querySelector('lightning-record-picker')).not.toBeNull();
        await element.save();
        expect(computeForm).toHaveBeenLastCalledWith({ blueprint: BLUEPRINT, values: {}, save: true });
    });

    it('does not offer to make a record for a lookup the user cannot change', async () => {
        const offered = view();
        offered.parts[4] = part({ name: 'AccountId', label: 'Account', dataType: 'REFERENCE', lookupTo: 'Account', readOnly: true, createBlueprint: 'x', createLabel: 'New Account' });
        computeForm.mockResolvedValue(offered);
        const element = await mount();

        expect(element.shadowRoot.querySelector('[data-id="make"]')).toBeNull();
    });

    it('hands over what was entered, and a name for it, without saving', async () => {
        const element = await mount();
        expect(element.collect()).toEqual({ values: {}, summary: 'New Deal' });

        change(inputFor(element, 'Name'), { value: 'Ada' });
        await flush();
        expect(element.collect()).toEqual({ values: { Name: 'Ada' }, summary: 'Ada' });
        expect(computeForm).not.toHaveBeenCalledWith(expect.objectContaining({ save: true }));

        inputFor(element, 'Name').reportValidity = () => false;
        expect(element.collect()).toBeUndefined();
    });

    it('tells its host when the user backs out', async () => {
        const element = await mount();
        const cancelled = jest.fn();
        element.addEventListener('cancel', cancelled);

        element.shadowRoot.querySelector('[data-id="cancel"]').click();

        expect(cancelled).toHaveBeenCalledTimes(1);
    });
    it("offers a table to choose a lookup's record from only where the blueprint names one", async () => {
        const plain = await mount();
        expect(plain.shadowRoot.querySelector('[data-id="pick"]')).toBeNull();

        computeForm.mockResolvedValue(withPick({ readOnly: true }));
        const locked = await mount();
        expect(locked.shadowRoot.querySelector('[data-id="pick"]')).toBeNull();

        computeForm.mockResolvedValue(withPick());
        const offered = await mount();
        expect(offered.shadowRoot.querySelector('[data-id="pick"]').label).toBe('Choose from a list');
        expect(offered.shadowRoot.querySelector('c-reform-list')).toBeNull();
        expect(listPage).not.toHaveBeenCalled();
    });

    it('draws the table under the lookup, and a row chosen fills it and closes the table', async () => {
        computeForm.mockResolvedValue(withPick());
        const element = await mount();

        element.shadowRoot.querySelector('[data-id="pick"]').click();
        await flush();
        const list = element.shadowRoot.querySelector('[data-id="pick-list"]');
        expect(list.blueprint).toEqual({ name: 'companies', updateable: false, deleteable: false });
        expect(Number(list.pageSize)).toBe(5);
        expect(list.openInPlace).toBe(true);
        expect(list.openLabel).toBe('Choose');
        expect(list.hideSearch).toBe(false);
        expect(list.shadowRoot.querySelector('[data-id="search"]')).not.toBeNull();
        expect(listPage).toHaveBeenCalledWith({ blueprint: { name: 'companies', updateable: false, deleteable: false }, pageSize: 5, skip: 0 });

        choose(element, '001000000000002AAA', 'Acme');
        await flush();

        expect(element.shadowRoot.querySelector('c-reform-list')).toBeNull();
        expect(element.shadowRoot.querySelector('lightning-record-picker')).toBeNull();
        expect(element.shadowRoot.querySelector('[data-id="picked"]').label).toBe('Acme');
        await element.save();
        expect(computeForm).toHaveBeenLastCalledWith({ blueprint: BLUEPRINT, values: { AccountId: '001000000000002AAA' }, save: true });
    });

    it('asks again at once when the record chosen is one the blueprint depends on', async () => {
        computeForm.mockResolvedValue(withPick({ reactive: true }));
        const element = await mount();
        element.shadowRoot.querySelector('[data-id="pick"]').click();
        await flush();

        choose(element, '001000000000002AAA', 'Acme');
        await flush();

        expect(computeForm).toHaveBeenLastCalledWith({ blueprint: BLUEPRINT, values: { AccountId: '001000000000002AAA' }, save: false });
    });

    it('closes the table without choosing, and goes back to picking when the choice is removed', async () => {
        computeForm.mockResolvedValue(withPick());
        const element = await mount();
        element.shadowRoot.querySelector('[data-id="pick"]').click();
        await flush();

        element.shadowRoot.querySelector('[data-id="pick-close"]').click();
        await flush();
        expect(element.shadowRoot.querySelector('c-reform-list')).toBeNull();
        expect(element.shadowRoot.querySelector('[data-id="picked"]')).toBeNull();

        element.shadowRoot.querySelector('[data-id="pick"]').click();
        await flush();
        choose(element, '001000000000002AAA', 'Acme');
        await flush();
        element.shadowRoot.querySelector('[data-id="picked"]').dispatchEvent(new CustomEvent('remove'));
        await flush();

        expect(element.shadowRoot.querySelector('lightning-record-picker')).not.toBeNull();
        await element.save();
        expect(computeForm).toHaveBeenLastCalledWith({ blueprint: BLUEPRINT, values: {}, save: true });
    });

    it("asks its host for a new record from the table's New, and takes it back once saved", async () => {
        computeForm.mockResolvedValue(withPick());
        const element = await mount();
        const asked = jest.fn();
        element.addEventListener('newrecord', asked);
        element.shadowRoot.querySelector('[data-id="pick"]').click();
        await flush();

        element.shadowRoot.querySelector('[data-id="pick-list"]').dispatchEvent(new CustomEvent('new'));
        await flush();

        expect(asked.mock.calls[0][0].detail).toEqual({
            field: 'AccountId',
            blueprint: { name: 'companies', updateable: false, deleteable: false },
            label: 'New Account'
        });
        expect(element.shadowRoot.querySelector('c-reform-list')).toBeNull();

        element.usePickedRecord('AccountId', '001000000000003AAA', 'Globex');
        await flush();
        expect(element.shadowRoot.querySelector('[data-id="picked"]').label).toBe('Globex');
        await element.save();
        expect(computeForm).toHaveBeenLastCalledWith({ blueprint: BLUEPRINT, values: { AccountId: '001000000000003AAA' }, save: true });
    });

    it('names what it saved, from the first two text values', async () => {
        const saved = view({ recordId: DEAL_ID });
        saved.parts[0] = part({ name: 'Name', label: 'Name', dataType: 'STRING', value: 'Big deal' });
        computeForm.mockResolvedValue(saved);
        const element = await mount();
        const heard = jest.fn();
        element.addEventListener('saved', heard);

        await element.save();

        expect(heard.mock.calls[0][0].detail).toEqual({ recordId: DEAL_ID, name: 'Big deal' });
    });

    it("offers the values of the record's record type, and keeps a value the record holds", async () => {
        computeForm.mockResolvedValue(view({ recordId: DEAL_ID, recordTypeId: '012000000000005AAA' }));
        const element = await mount();

        expect(getPicklistValuesByRecordType.getLastConfig()).toEqual({ objectApiName: 'Opportunity', recordTypeId: '012000000000005AAA' });
        getPicklistValuesByRecordType.emit({
            picklistFieldValues: {
                StageName: { values: [{ label: 'Qualify', value: 'Qualify', attributes: null, validFor: [] }] }
            }
        });
        await flush();

        expect(inputFor(element, 'StageName').options).toEqual([
            { label: 'Qualify', value: 'Qualify' },
            { label: 'Prospecting', value: 'Prospecting' }
        ]);
    });

    it("offers the server's values when the server names no record type", async () => {
        const element = await mount();

        expect(inputFor(element, 'StageName').options).toEqual([{ label: 'Prospecting', value: 'Prospecting' }]);
    });

    it("drops the last record type's values when the next record names none", async () => {
        computeForm.mockResolvedValue(view({ recordId: DEAL_ID, recordTypeId: '012000000000005AAA' }));
        const element = await mount();
        getPicklistValuesByRecordType.emit({
            picklistFieldValues: { StageName: { values: [{ label: 'Qualify', value: 'Qualify', attributes: null, validFor: [] }] } }
        });
        await flush();

        computeForm.mockResolvedValue(view({ recordId: '006000000000002AAA' }));
        element.recordId = '006000000000002AAA';
        await flush();

        expect(inputFor(element, 'StageName').options).toEqual([{ label: 'Prospecting', value: 'Prospecting' }]);
    });

    it('follows the record type the user chooses', async () => {
        const typed = view({ recordTypeId: '012000000000005AAA' });
        typed.parts.push(part({ name: 'RecordTypeId', label: 'Record Type', dataType: 'STRING', value: '012000000000005AAA' }));
        computeForm.mockResolvedValue(typed);
        const element = await mount();

        change(inputFor(element, 'RecordTypeId'), { value: '012000000000006AAA' });
        await flush();

        expect(getPicklistValuesByRecordType.getLastConfig()).toEqual({ objectApiName: 'Opportunity', recordTypeId: '012000000000006AAA' });
    });

    it("keeps the server's values when the UI API cannot answer", async () => {
        computeForm.mockResolvedValue(view({ recordTypeId: '012000000000005AAA' }));
        const element = await mount();

        getPicklistValuesByRecordType.error();
        await flush();

        expect(inputFor(element, 'StageName').options).toEqual([{ label: 'Prospecting', value: 'Prospecting' }]);
    });
    describe('a stored record', () => {
        // A deal as the server holds it.
        const stored = (overrides = {}) =>
            view({
                recordId: DEAL_ID,
                canEdit: true,
                parts: [
                    part({ name: 'Name', label: 'Name', dataType: 'STRING', value: 'Acme deal', required: true }),
                    part({ name: 'Amount', label: 'Amount', dataType: 'CURRENCY', value: 100, reactive: true }),
                    part({ name: 'Tags__c', label: 'Tags', dataType: 'MULTIPICKLIST', value: 'Hot;New', options: [{ label: 'Hot', value: 'Hot' }, { label: 'New', value: 'New' }] }),
                    part({ name: 'IsPrivate', label: 'Private', dataType: 'BOOLEAN', value: false }),
                    part({ name: 'Description', label: 'Description', dataType: 'TEXTAREA', value: null })
                ],
                ...overrides
            });
        const save = (element) => element.shadowRoot.querySelector('[data-id="save"]');

        beforeEach(() => {
            computeForm.mockResolvedValue(stored());
        });

        it('keeps Save back until a value differs from what is stored', async () => {
            const element = await mount({ recordId: DEAL_ID });
            expect(save(element).disabled).toBe(true);

            change(inputFor(element, 'Name'), { value: 'Acme deal' });
            change(inputFor(element, 'Amount'), { value: '100' });
            change(inputFor(element, 'Tags__c'), { value: ['New', 'Hot'] });
            change(inputFor(element, 'Description'), { value: '' });
            await flush();
            expect(save(element).disabled).toBe(true);

            change(inputFor(element, 'Name'), { value: 'acme deal' });
            await flush();
            expect(save(element).disabled).toBe(false);

            change(inputFor(element, 'Name'), { value: 'Acme deal' });
            await flush();
            expect(save(element).disabled).toBe(true);
        });

        it('does not save while Save is held back', async () => {
            const element = await mount({ recordId: DEAL_ID });
            save(element).click();
            await flush();
            expect(computeForm).toHaveBeenCalledTimes(1);
        });

        it('sends only what differs, and keeps on screen what was typed', async () => {
            const element = await mount({ recordId: DEAL_ID });
            const isPrivate = inputFor(element, 'IsPrivate');

            change(inputFor(element, 'Name'), { value: 'Renamed' });
            change(inputFor(element, 'Name'), { value: 'Acme deal' });
            isPrivate.checked = true;
            change(isPrivate, {});
            await flush();
            expect(inputFor(element, 'Name').value).toBe('Acme deal');

            save(element).click();
            await flush();
            expect(computeForm).toHaveBeenLastCalledWith({ blueprint: BLUEPRINT, values: { IsPrivate: true, Id: DEAL_ID }, save: true });
        });

        it('measures against what is stored, not against what a recompute sent back', async () => {
            jest.useFakeTimers();
            const element = await mount({ recordId: DEAL_ID });

            // The amount is reactive: the server answers with the form as it would be at 250.
            computeForm.mockResolvedValue(stored({ parts: stored().parts.map((each) => (each.name === 'Amount' ? { ...each, value: 250 } : each)) }));
            change(inputFor(element, 'Amount'), { value: '250' });
            jest.advanceTimersByTime(400);
            await flush();
            expect(computeForm).toHaveBeenLastCalledWith({ blueprint: BLUEPRINT, values: { Amount: 250, Id: DEAL_ID }, save: false });
            expect(save(element).disabled).toBe(false);

            // Typed back to what is stored: nothing differs, and nothing is sent.
            computeForm.mockResolvedValue(stored());
            change(inputFor(element, 'Amount'), { value: '100' });
            jest.advanceTimersByTime(400);
            await flush();
            expect(computeForm).toHaveBeenLastCalledWith({ blueprint: BLUEPRINT, values: { Id: DEAL_ID }, save: false });
            expect(save(element).disabled).toBe(true);
        });

        it("leaves a new record's Save alone", async () => {
            computeForm.mockResolvedValue(view());
            const element = await mount();
            expect(save(element).disabled).toBe(false);
        });

        it('says it holds unsaved changes only while something differs from what is stored', async () => {
            const element = await mount({ recordId: DEAL_ID });
            expect(element.unsaved).toBe(false);

            change(inputFor(element, 'Name'), { value: 'Acme deal' });
            expect(element.unsaved).toBe(false);

            change(inputFor(element, 'Name'), { value: 'Renamed' });
            expect(element.unsaved).toBe(true);

            change(inputFor(element, 'Name'), { value: 'Acme deal' });
            expect(element.unsaved).toBe(false);

            change(inputFor(element, 'Name'), { value: 'Renamed' });
            save(element).click();
            await flush();
            expect(element.unsaved).toBe(false);
        });

        it("counts what is typed into a new record as unsaved, and not a default typed back", async () => {
            computeForm.mockResolvedValue(view());
            const element = await mount();
            expect(element.unsaved).toBe(false);

            change(inputFor(element, 'Description'), { value: 'Notes' });
            expect(element.unsaved).toBe(false);

            change(inputFor(element, 'Name'), { value: 'Acme' });
            expect(element.unsaved).toBe(true);
        });
    });

    describe('shown as values first', () => {
        const ACCOUNT_ID = '001000000000001AAA';
        const stored = (overrides = {}) =>
            view({
                recordId: DEAL_ID,
                canEdit: true,
                parts: [
                    part({ name: 'Name', label: 'Name', dataType: 'STRING', value: 'Acme deal', required: true }),
                    part({ name: 'Amount', label: 'Amount', dataType: 'CURRENCY', value: 100 }),
                    part({ name: 'StageName', label: 'Stage', dataType: 'PICKLIST', value: 'won', options: [{ label: 'Closed Won', value: 'won' }] }),
                    part({ name: 'Tags__c', label: 'Tags', dataType: 'MULTIPICKLIST', value: 'hot;new', options: [{ label: 'Hot', value: 'hot' }, { label: 'New', value: 'new' }] }),
                    part({ name: 'AccountId', label: 'Account', dataType: 'REFERENCE', lookupTo: 'Account', value: ACCOUNT_ID, valueName: 'Acme' }),
                    part({ name: 'IsPrivate', label: 'Private', dataType: 'BOOLEAN', value: true }),
                    part({ name: 'CloseDate', label: 'Close Date', dataType: 'DATE', value: '2030-01-31' }),
                    part({ name: 'Description', label: 'Description', dataType: 'TEXTAREA', value: null }),
                    part({ kind: 'HEADING', content: 'About the deal' })
                ],
                ...overrides
            });
        const read = (element, field) => element.shadowRoot.querySelector(`[data-id="read"][data-field="${field}"]`);
        const textOf = (element, field) => read(element, field).querySelector('[data-id="read-text"]').textContent;
        const button = (element, id) => element.shadowRoot.querySelector(`[data-id="${id}"]`);

        beforeEach(() => {
            computeNamedForm.mockResolvedValue(stored());
        });

        it('shows a stored record as plain values under its label, each lookup by its name', async () => {
            const element = await mount({ recordId: DEAL_ID, viewFirst: true });

            expect(computeNamedForm).toHaveBeenCalledWith({ blueprint: BLUEPRINT, values: { Id: DEAL_ID }, save: false });
            expect(computeForm).not.toHaveBeenCalled();
            expect(button(element, 'title').textContent).toBe('Deal');
            expect(textOf(element, 'Name')).toBe('Acme deal');
            expect(textOf(element, 'StageName')).toBe('Closed Won');
            expect(textOf(element, 'Tags__c')).toBe('Hot; New');
            expect(textOf(element, 'AccountId')).toBe('Acme');
            expect(textOf(element, 'Description')).toBe('');
            expect(read(element, 'Amount').querySelector('lightning-formatted-number').value).toBe(100);
            expect(read(element, 'Amount').querySelector('lightning-formatted-number').formatStyle).toBe('currency');
            expect(read(element, 'CloseDate').querySelector('lightning-formatted-date-time').value).toBe('2030-01-31');
            const isPrivate = read(element, 'IsPrivate').querySelector('lightning-input');
            expect(isPrivate.checked).toBe(true);
            expect(isPrivate.disabled).toBe(true);
            expect(element.shadowRoot.querySelector('[data-id="heading"]').textContent).toBe('About the deal');

            expect(element.shadowRoot.querySelectorAll('lightning-combobox, lightning-record-picker, lightning-textarea, lightning-dual-listbox').length).toBe(0);
            expect(button(element, 'save')).toBeNull();
            expect(button(element, 'cancel')).toBeNull();
            expect(button(element, 'edit')).not.toBeNull();
        });

        it('offers no Edit where the server says the record cannot be saved', async () => {
            computeNamedForm.mockResolvedValue(stored({ canEdit: false }));
            const element = await mount({ recordId: DEAL_ID, viewFirst: true });
            expect(button(element, 'edit')).toBeNull();
            expect(textOf(element, 'Name')).toBe('Acme deal');
        });

        it('shows a lookup the server could not name in a picker that cannot be changed', async () => {
            computeNamedForm.mockResolvedValue(stored({ parts: [part({ name: 'AccountId', label: 'Account', dataType: 'REFERENCE', lookupTo: 'Account', value: ACCOUNT_ID })] }));
            const element = await mount({ recordId: DEAL_ID, viewFirst: true });

            const picker = read(element, 'AccountId').querySelector('lightning-record-picker');
            expect(picker.value).toBe(ACCOUNT_ID);
            expect(picker.disabled).toBe(true);
        });

        it('opens the form on Edit, and goes back to the stored values on Cancel', async () => {
            const element = await mount({ recordId: DEAL_ID, viewFirst: true });
            const cancelled = jest.fn();
            element.addEventListener('cancel', cancelled);

            button(element, 'edit').click();
            await flush();
            expect(button(element, 'title').textContent).toBe('Edit Deal');
            expect(inputFor(element, 'Name').tagName).toBe('LIGHTNING-INPUT');
            expect(button(element, 'edit')).toBeNull();
            expect(button(element, 'save').disabled).toBe(true);
            // The form open with nothing typed holds nothing to lose.
            expect(element.unsaved).toBe(false);

            change(inputFor(element, 'Name'), { value: 'Renamed' });
            await flush();
            expect(button(element, 'save').disabled).toBe(false);
            expect(element.unsaved).toBe(true);

            button(element, 'cancel').click();
            await flush();
            expect(element.unsaved).toBe(false);
            expect(cancelled).toHaveBeenCalledTimes(1);
            expect(button(element, 'title').textContent).toBe('Deal');
            expect(textOf(element, 'Name')).toBe('Acme deal');
            // What was typed is forgotten, and the form is asked for again as it is stored.
            expect(computeNamedForm).toHaveBeenLastCalledWith({ blueprint: BLUEPRINT, values: { Id: DEAL_ID }, save: false });
        });

        it('goes back to the values after a save', async () => {
            const element = await mount({ recordId: DEAL_ID, viewFirst: true });
            button(element, 'edit').click();
            await flush();
            change(inputFor(element, 'Name'), { value: 'Renamed' });
            await flush();

            computeNamedForm.mockResolvedValue(stored({ saved: true, parts: stored().parts.map((each) => (each.name === 'Name' ? { ...each, value: 'Renamed' } : each)) }));
            button(element, 'save').click();
            await flush();

            expect(computeNamedForm).toHaveBeenLastCalledWith({ blueprint: BLUEPRINT, values: { Name: 'Renamed', Id: DEAL_ID }, save: true });
            expect(button(element, 'title').textContent).toBe('Deal');
            expect(textOf(element, 'Name')).toBe('Renamed');
            expect(button(element, 'edit')).not.toBeNull();
        });

        it("still lists a blueprint's mistakes above the values", async () => {
            computeNamedForm.mockResolvedValue(
                stored({ parts: [...stored().parts, part({ kind: 'FIELD', visible: false, problems: ['Opportunity has no field named Nope__c'] })] })
            );
            const element = await mount({ recordId: DEAL_ID, viewFirst: true });

            const listed = [...element.shadowRoot.querySelectorAll('[data-id="problem"]')].map((item) => item.textContent);
            expect(listed).toEqual(['Element 10: Opportunity has no field named Nope__c']);
            expect(textOf(element, 'Name')).toBe('Acme deal');
        });

        it("opens a new record's form at once", async () => {
            computeNamedForm.mockResolvedValue(view({ canEdit: true }));
            const element = await mount({ viewFirst: true });
            expect(button(element, 'title').textContent).toBe('New Deal');
            expect(inputFor(element, 'Name').tagName).toBe('LIGHTNING-INPUT');
            expect(button(element, 'edit')).toBeNull();
            expect(button(element, 'save').disabled).toBe(false);
        });

        it('shows the next record as values, whatever was open before', async () => {
            const element = await mount({ recordId: DEAL_ID, viewFirst: true });
            button(element, 'edit').click();
            await flush();

            element.recordId = '006000000000002AAA';
            await flush();
            expect(button(element, 'title').textContent).toBe('Deal');
            expect(button(element, 'save')).toBeNull();
        });
    });
});

describe('c-reform-entry in an interview', () => {
    // A ticket whose contact is chosen among the people entered elsewhere on the screen, or made here.
    const TICKET = {
        objectName: 'Case',
        label: 'Ticket',
        recordId: null,
        saved: false,
        problems: [],
        parts: [
            part({ name: 'Subject', label: 'Subject', dataType: 'STRING', value: null }),
            part({
                name: 'ContactId',
                label: 'Contact',
                dataType: 'REFERENCE',
                lookupTo: 'Contact',
                value: null,
                required: true,
                createBlueprint: 'people',
                createLabel: 'New Person'
            })
        ]
    };
    const PEOPLE = [
        { value: 'r2', label: 'Ada Lovelace (Contact 1)' },
        { value: 'r3', label: 'Contact 2' }
    ];

    beforeEach(() => {
        computeForm.mockReset();
        computeForm.mockResolvedValue(TICKET);
    });

    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
    });

    it('draws a chosen lookup as a choice of the records entered, and holds the key of the one chosen', async () => {
        const element = await mount({ blueprint: { name: 'tickets' }, hideActions: true, choices: { ContactId: PEOPLE } });
        const changed = jest.fn();
        element.addEventListener('entrychange', changed);

        const choice = element.shadowRoot.querySelector('[data-id="choice"]');
        expect(choice.options).toEqual(PEOPLE);
        expect(element.shadowRoot.querySelector('lightning-record-picker[data-field="ContactId"]')).toBeNull();
        expect(element.shadowRoot.querySelector('[data-id="make"]').label).toBe('New Person');

        choice.dispatchEvent(new CustomEvent('change', { detail: { value: 'r2' } }));
        await flush();

        expect(changed).toHaveBeenCalled();
        expect(element.collect().values).toEqual({ ContactId: { chosen: 'r2' } });
        expect(element.describe('ContactId')).toEqual({ holds: true, name: undefined });
        expect(element.unsaved).toBe(true);
    });

    it('drops a choice whose record is no longer on the screen', async () => {
        const element = await mount({ blueprint: { name: 'tickets' }, hideActions: true, choices: { ContactId: PEOPLE } });
        element.shadowRoot.querySelector('[data-id="choice"]').dispatchEvent(new CustomEvent('change', { detail: { value: 'r3' } }));
        await flush();

        element.choices = { ContactId: [PEOPLE[0]] };
        await flush();

        expect(element.collect().values).toEqual({});
        expect(element.describe('ContactId').holds).toBe(false);
    });

    it('names what a lookup holds when a record is made there, and the form by what was typed', async () => {
        const element = await mount({ blueprint: { name: 'tickets' }, hideActions: true });
        element.useNewRecord('ContactId', { LastName: 'Lovelace' }, 'Ada Lovelace');
        inputFor(element, 'Subject').dispatchEvent(new CustomEvent('change', { detail: { value: 'Welcome call' } }));
        await flush();

        expect(element.describe('ContactId')).toEqual({ holds: true, name: 'Ada Lovelace' });
        expect(element.describe()).toEqual({ holds: true, name: 'Welcome call' });
    });

    it('shows what the server refused for its record', async () => {
        const element = await mount({ blueprint: { name: 'tickets' }, hideActions: true });

        element.showRefusal('Required: Contact');
        await flush();
        expect(element.shadowRoot.querySelector('[data-id="failure"]').textContent).toBe('Required: Contact');

        element.showRefusal(undefined);
        await flush();
        expect(element.shadowRoot.querySelector('[data-id="failure"]')).toBeNull();
    });
});
