import { createElement } from 'lwc';
import ReformPanel from 'c/reformPanel';
import listPage from '@salesforce/apex/ReformApi.table';
import computeForm from '@salesforce/apex/ReformApi.form';

jest.mock('@salesforce/apex/ReformApi.table', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/ReformApi.form', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/ReformApi.remove', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/ReformApi.recordAccess', () => ({ default: jest.fn(() => Promise.resolve({})) }), { virtual: true });

const ACCOUNT_ID = '001000000000001AAA';

const TABLE = {
    label: 'Contact',
    pluralLabel: 'Contacts',
    problems: [],
    columns: [{ name: 'Name', label: 'Name', dataType: 'STRING', problems: [] }],
    rows: [{ Id: '003A', Name: 'Ada' }],
    total: 1,
    pageSize: 10,
    skip: 0,
    canCreate: true,
    canEdit: true,
    canDelete: true
};
const FORM = { label: 'Contact', recordId: null, problems: [], parts: [] };

async function flush() {
    for (let turn = 0; turn < 8; turn++) {
        // eslint-disable-next-line no-await-in-loop
        await Promise.resolve();
    }
}

async function mount(properties = {}) {
    const element = createElement('c-reform-panel', { is: ReformPanel });
    Object.assign(element, properties);
    document.body.appendChild(element);
    await flush();
    return element;
}

const listIn = (element) => element.shadowRoot.querySelector('c-reform-list');
const entryIn = (element) => element.shadowRoot.querySelector('c-reform-entry');

describe('c-reform-panel', () => {
    beforeEach(() => {
        listPage.mockResolvedValue(TABLE);
        computeForm.mockResolvedValue(FORM);
    });

    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
    });

    it('asks for a blueprint when it has none', async () => {
        const element = await mount();

        expect(element.shadowRoot.querySelector('[data-id="unconfigured"]')).not.toBeNull();
        expect(listIn(element)).toBeNull();
        expect(listPage).not.toHaveBeenCalled();
    });

    it('lists a stored blueprint by its name', async () => {
        const element = await mount({ blueprintName: 'people', title: 'People', pageSize: 5 });

        expect(element.shadowRoot.querySelector('[data-id="title"]').textContent).toBe('People');
        expect(listPage).toHaveBeenCalledWith({ blueprint: { name: 'people' }, pageSize: 5, skip: 0 });
    });

    it('becomes a related list when given the field that points at the page record', async () => {
        await mount({ blueprintName: 'people', parentField: 'AccountId', recordId: ACCOUNT_ID });

        expect(listPage.mock.calls[0][0].blueprint).toEqual({
            name: 'people',
            parameters: [{ name: 'AccountId', fixedValue: ACCOUNT_ID }]
        });
    });

    it('lays a definition it is handed over the stored blueprint, keeping its parameters', async () => {
        const blueprint = { sobjectName: 'Contact', parameters: [{ name: 'Title', fixedValue: 'CTO' }] };
        await mount({ blueprint, blueprintName: 'people', parentField: 'AccountId', recordId: ACCOUNT_ID });

        expect(listPage.mock.calls[0][0].blueprint).toEqual({
            sobjectName: 'Contact',
            name: 'people',
            parameters: [
                { name: 'Title', fixedValue: 'CTO' },
                { name: 'AccountId', fixedValue: ACCOUNT_ID }
            ]
        });
        expect(blueprint.parameters).toHaveLength(1);
    });

    it('opens rows in place when asked, passing on where to go', async () => {
        const element = await mount({ blueprintName: 'contacts', openInPlace: true });
        const opened = jest.fn();
        element.addEventListener('open', opened);

        expect(listIn(element).openInPlace).toBe(true);
        listIn(element).dispatchEvent(new CustomEvent('open', { detail: { recordId: '003A', openId: undefined, name: 'Ada' } }));

        expect(opened.mock.calls[0][0].detail).toEqual({ recordId: '003A', openId: undefined, name: 'Ada' });
    });

    it("passes the lens user to its list, so each row says that user's access", async () => {
        const element = await mount({ blueprintName: 'contacts', lensUserId: '005U' });
        expect(listIn(element).lensUserId).toBe('005U');
    });

    it('leaves rows to open on their record pages by default', async () => {
        const element = await mount({ blueprintName: 'contacts' });
        expect(listIn(element).openInPlace).toBe(false);
    });

    it('swaps the list for the form while a record is entered, and back when it is done', async () => {
        const element = await mount({ blueprintName: 'people' });

        listIn(element).dispatchEvent(new CustomEvent('new'));
        await flush();
        expect(listIn(element)).toBeNull();
        expect(entryIn(element).recordId).toBeUndefined();
        expect(computeForm).toHaveBeenLastCalledWith({ blueprint: { name: 'people' }, values: {}, save: false });

        entryIn(element).dispatchEvent(new CustomEvent('cancel'));
        await flush();
        expect(entryIn(element)).toBeNull();
        expect(listPage).toHaveBeenCalledTimes(2);

        listIn(element).dispatchEvent(new CustomEvent('edit', { detail: { recordId: '003A' } }));
        await flush();
        expect(entryIn(element).recordId).toBe('003A');
        expect(computeForm).toHaveBeenLastCalledWith({ blueprint: { name: 'people' }, values: { Id: '003A' }, save: false });

        entryIn(element).dispatchEvent(new CustomEvent('saved', { detail: { recordId: '003A' } }));
        await flush();
        expect(listIn(element)).not.toBeNull();
        expect(listPage).toHaveBeenCalledTimes(3);
    });

    it('tells its host when a record was saved or deleted, and not when the form was cancelled', async () => {
        const element = await mount({ blueprintName: 'people' });
        const saved = jest.fn();
        const deleted = jest.fn();
        element.addEventListener('saved', saved);
        element.addEventListener('deleted', deleted);

        listIn(element).dispatchEvent(new CustomEvent('new'));
        await flush();
        entryIn(element).dispatchEvent(new CustomEvent('cancel'));
        await flush();
        expect(saved).not.toHaveBeenCalled();

        listIn(element).dispatchEvent(new CustomEvent('new'));
        await flush();
        entryIn(element).dispatchEvent(new CustomEvent('saved', { detail: { recordId: '003B' } }));
        await flush();
        expect(saved.mock.calls[0][0].detail).toEqual({ recordId: '003B' });

        listIn(element).dispatchEvent(new CustomEvent('deleted', { detail: { recordId: '003A' } }));
        expect(deleted.mock.calls[0][0].detail).toEqual({ recordId: '003A' });
    });

    it('loads its list again when its host asks, and waits while a record is being entered', async () => {
        const element = await mount({ blueprintName: 'people' });
        expect(listPage).toHaveBeenCalledTimes(1);

        await element.refresh();
        expect(listPage).toHaveBeenCalledTimes(2);

        listIn(element).dispatchEvent(new CustomEvent('new'));
        await flush();
        await element.refresh();
        expect(listPage).toHaveBeenCalledTimes(2);
    });

    it('says whether a form open here holds something not saved', async () => {
        computeForm.mockResolvedValue({
            ...FORM,
            parts: [{ kind: 'FIELD', name: 'LastName', label: 'Last Name', dataType: 'STRING', value: null, width: 12, visible: true, problems: [] }]
        });
        const element = await mount({ blueprintName: 'people' });
        expect(element.unsaved).toBe(false);

        listIn(element).dispatchEvent(new CustomEvent('new'));
        await flush();
        expect(element.unsaved).toBe(false);

        entryIn(element).shadowRoot.querySelector('[data-field="LastName"]').dispatchEvent(new CustomEvent('change', { detail: { value: 'Lovelace' } }));
        expect(element.unsaved).toBe(true);

        entryIn(element).dispatchEvent(new CustomEvent('cancel'));
        await flush();
        expect(element.unsaved).toBe(false);
    });

    it("counts what is typed for a lookup's record, in its own form, as not saved", async () => {
        const typed = { kind: 'FIELD', name: 'Name', label: 'Name', dataType: 'STRING', value: null, width: 12, visible: true, problems: [] };
        const element = await mount({ blueprintName: 'people' });
        listIn(element).dispatchEvent(new CustomEvent('new'));
        await flush();

        computeForm.mockResolvedValue({ ...FORM, label: 'Account', parts: [typed] });
        element.shadowRoot
            .querySelector('[data-id="entry"]')
            .dispatchEvent(new CustomEvent('createrecord', { detail: { field: 'AccountId', blueprint: { name: 'new_company' }, label: 'New Account' } }));
        await flush();
        expect(element.unsaved).toBe(false);

        const made = element.shadowRoot.querySelector('[data-id="made-entry"]');
        made.shadowRoot.querySelector('[data-field="Name"]').dispatchEvent(new CustomEvent('change', { detail: { value: 'Acme' } }));
        expect(element.unsaved).toBe(true);
    });

    it("enters a record for one of the form's lookups in a form of its own, and hands it back", async () => {
        const element = await mount({ blueprintName: 'people' });
        listIn(element).dispatchEvent(new CustomEvent('new'));
        await flush();
        const outer = element.shadowRoot.querySelector('[data-id="entry"]');

        outer.dispatchEvent(new CustomEvent('createrecord', { detail: { field: 'AccountId', blueprint: { name: 'new_company' }, label: 'New Account' } }));
        await flush();
        const made = element.shadowRoot.querySelector('[data-id="made-entry"]');
        expect(made.blueprint).toEqual({ name: 'new_company' });
        expect(made.hideActions).toBe(true);
        expect(outer.parentElement.className).toContain('slds-hide');
        expect(element.shadowRoot.querySelector('[data-id="made-use"]').label).toBe('Use this account');

        element.shadowRoot.querySelector('[data-id="made-use"]').click();
        await flush();
        expect(element.shadowRoot.querySelector('[data-id="made-entry"]')).toBeNull();
        expect(outer.parentElement.className).not.toContain('slds-hide');

        await outer.save();
        expect(computeForm).toHaveBeenLastCalledWith({ blueprint: { name: 'people' }, values: { AccountId: { create: {} } }, save: true });
    });

    it('goes back to the form without the record when the user backs out of it', async () => {
        const element = await mount({ blueprintName: 'people' });
        listIn(element).dispatchEvent(new CustomEvent('new'));
        await flush();
        const outer = element.shadowRoot.querySelector('[data-id="entry"]');
        outer.dispatchEvent(new CustomEvent('createrecord', { detail: { field: 'AccountId', blueprint: { name: 'new_company' }, label: 'New Account' } }));
        await flush();

        element.shadowRoot.querySelector('[data-id="made-back"]').click();
        await flush();

        expect(element.shadowRoot.querySelector('[data-id="made-entry"]')).toBeNull();
        await outer.save();
        expect(computeForm).toHaveBeenLastCalledWith({ blueprint: { name: 'people' }, values: {}, save: true });
    });
    it("saves a record made from a lookup's table in a form of its own, and fills the lookup with it", async () => {
        const element = await mount({ blueprintName: 'people' });
        listIn(element).dispatchEvent(new CustomEvent('new'));
        await flush();
        const outer = element.shadowRoot.querySelector('[data-id="entry"]');

        outer.dispatchEvent(
            new CustomEvent('newrecord', {
                detail: { field: 'OwnerId', blueprint: { name: 'users', updateable: false, deleteable: false }, label: 'New User' }
            })
        );
        await flush();
        const made = element.shadowRoot.querySelector('[data-id="made-entry"]');
        expect(made.blueprint).toEqual({ name: 'users', updateable: false, deleteable: false });
        expect(made.hideActions).toBe(false);
        expect(element.shadowRoot.querySelector('[data-id="made-use"]')).toBeNull();
        expect(outer.parentElement.className).toContain('slds-hide');

        made.dispatchEvent(new CustomEvent('saved', { detail: { recordId: '005A', name: 'Ada Lovelace' } }));
        await flush();
        expect(element.shadowRoot.querySelector('[data-id="made-entry"]')).toBeNull();
        expect(outer.parentElement.className).not.toContain('slds-hide');

        await outer.save();
        expect(computeForm).toHaveBeenLastCalledWith({ blueprint: { name: 'people' }, values: { OwnerId: '005A' }, save: true });
    });

    it('goes back to the form when the user backs out of a record made from a table', async () => {
        const element = await mount({ blueprintName: 'people' });
        listIn(element).dispatchEvent(new CustomEvent('new'));
        await flush();
        const outer = element.shadowRoot.querySelector('[data-id="entry"]');
        outer.dispatchEvent(new CustomEvent('newrecord', { detail: { field: 'OwnerId', blueprint: { name: 'users' }, label: 'New User' } }));
        await flush();

        element.shadowRoot.querySelector('[data-id="made-entry"]').dispatchEvent(new CustomEvent('cancel'));
        await flush();

        expect(element.shadowRoot.querySelector('[data-id="made-entry"]')).toBeNull();
        expect(element.shadowRoot.querySelector('[data-id="entry"]')).not.toBeNull();
        await outer.save();
        expect(computeForm).toHaveBeenLastCalledWith({ blueprint: { name: 'people' }, values: {}, save: true });
    });
});
