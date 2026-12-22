import { createElement } from 'lwc';
import LightningConfirm from 'lightning/confirm';
import { navigatedTo } from 'lightning/navigation';
import ReformList from 'c/reformList';
import listPage from '@salesforce/apex/ReformApi.table';
import removeRecord from '@salesforce/apex/ReformApi.remove';
import recordAccess from '@salesforce/apex/ReformApi.recordAccess';

jest.mock('@salesforce/apex/ReformApi.recordAccess', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/ReformApi.table', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/ReformApi.remove', () => ({ default: jest.fn() }), { virtual: true });
// The platform's stub navigates nowhere; this one remembers where it was asked to go.
jest.mock('lightning/navigation', () => {
    const Navigate = Symbol('Navigate');
    const navigatedTo = jest.fn();
    const NavigationMixin = (Base) =>
        class extends Base {
            [Navigate](reference) {
                navigatedTo(reference);
            }
        };
    NavigationMixin.Navigate = Navigate;
    return { NavigationMixin, navigatedTo };
});

const BLUEPRINT = { name: 'deals' };

function view(overrides = {}) {
    return {
        objectName: 'Opportunity',
        label: 'Deal',
        pluralLabel: 'Deals',
        problems: [],
        columns: [
            { name: 'Name', label: 'Name', dataType: 'STRING', problems: [] },
            { name: 'Account.Name', label: 'Account', dataType: 'STRING', problems: [] },
            { name: 'Probability', label: 'Probability', dataType: 'PERCENT', problems: [] },
            { name: 'CreatedDate', label: 'Created', dataType: 'DATETIME', problems: [] },
            { name: 'Nope', label: null, dataType: null, problems: ['Nope is not a field path on Opportunity'] }
        ],
        rows: [
            { Id: '006A', Name: 'First', 'Account.Name': 'Acme', Probability: 25, CreatedDate: '2030-01-15T10:00:00.000Z' },
            { Id: '006B', Name: 'Second', 'Account.Name': null, Probability: null, CreatedDate: '2030-01-16T10:00:00.000Z' }
        ],
        total: 12,
        pageSize: 2,
        skip: 0,
        canCreate: true,
        canEdit: true,
        canDelete: true,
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
    const element = createElement('c-reform-list', { is: ReformList });
    Object.assign(element, { blueprint: BLUEPRINT, pageSize: 2 }, properties);
    document.body.appendChild(element);
    await flush();
    return element;
}

function rowAction(element, name, row) {
    element.shadowRoot.querySelector('lightning-datatable').dispatchEvent(new CustomEvent('rowaction', { detail: { action: { name }, row } }));
}

describe('c-reform-list', () => {
    beforeEach(() => {
        listPage.mockResolvedValue(view());
        removeRecord.mockResolvedValue(undefined);
    });

    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
        jest.useRealTimers();
    });

    it('draws the columns the blueprint got right and reports the ones it did not', async () => {
        const element = await mount();
        const root = element.shadowRoot;
        const table = root.querySelector('lightning-datatable');

        expect(listPage).toHaveBeenCalledWith({ blueprint: BLUEPRINT, pageSize: 2, skip: 0 });
        expect(root.querySelector('[data-id="heading"]').textContent).toBe('Deals (12)');
        expect(table.columns.map((column) => [column.label, column.fieldName, column.type])).toEqual([
            ['Name', 'c0', 'text'],
            ['Account', 'c1', 'text'],
            ['Probability', 'c2', 'percent'],
            ['Created', 'c3', 'date'],
            [undefined, undefined, 'action']
        ]);
        expect(table.columns[4].typeAttributes.rowActions.map((action) => action.name)).toEqual(['open', 'edit', 'delete']);
        expect(table.data).toEqual([
            { Id: '006A', c0: 'First', c1: 'Acme', c2: 0.25, c3: '2030-01-15T10:00:00.000Z' },
            { Id: '006B', c0: 'Second', c1: null, c2: null, c3: '2030-01-16T10:00:00.000Z' }
        ]);
        expect([...root.querySelectorAll('[data-id="problem"]')].map((item) => item.textContent)).toEqual([
            'Column 5: Nope is not a field path on Opportunity'
        ]);
    });

    it('pages through the records', async () => {
        const element = await mount();
        const root = element.shadowRoot;

        expect(root.querySelector('[data-id="range"]').textContent).toBe('1–2 of 12');
        expect(root.querySelector('[data-id="previous"]').disabled).toBe(true);
        expect(root.querySelector('[data-id="next"]').disabled).toBe(false);

        listPage.mockResolvedValue(view({ skip: 2 }));
        root.querySelector('[data-id="next"]').click();
        await flush();

        expect(listPage).toHaveBeenLastCalledWith({ blueprint: BLUEPRINT, pageSize: 2, skip: 2 });
        expect(root.querySelector('[data-id="range"]').textContent).toBe('3–4 of 12');
        expect(root.querySelector('[data-id="previous"]').disabled).toBe(false);

        root.querySelector('[data-id="previous"]').click();
        await flush();
        expect(listPage).toHaveBeenLastCalledWith({ blueprint: BLUEPRINT, pageSize: 2, skip: 0 });
    });

    it('offers only what the blueprint and the user are allowed', async () => {
        listPage.mockResolvedValue(view({ canCreate: false, canEdit: false, canDelete: false, total: 2 }));
        const element = await mount();
        const root = element.shadowRoot;

        expect(root.querySelector('[data-id="new"]')).toBeNull();
        const actions = root.querySelector('lightning-datatable').columns.find((column) => column.type === 'action');
        expect(actions.typeAttributes.rowActions).toEqual([{ label: 'Open', name: 'open' }]);
        expect(root.querySelector('[data-id="range"]')).toBeNull();
    });

    it('opens a row on its record page', async () => {
        const element = await mount();

        rowAction(element, 'open', { Id: '006B' });

        expect(navigatedTo).toHaveBeenCalledWith({ type: 'standard__recordPage', attributes: { recordId: '006B', actionName: 'view' } });
    });

    it('links a column that opens a record, and opens a row there', async () => {
        listPage.mockResolvedValue(
            view({
                objectName: 'AccountContactRelation',
                columns: [
                    { name: 'Contact.Account.Name', label: 'Person', dataType: 'STRING', problems: [], opens: 'Contact.AccountId' },
                    { name: 'Roles', label: 'Roles', dataType: 'MULTIPICKLIST', problems: [] }
                ],
                rows: [
                    { Id: '07kA', 'Contact.Account.Name': 'Elena Rivera', 'Contact.AccountId': '001A', Roles: 'Client' },
                    { Id: '07kB', 'Contact.Account.Name': null, 'Contact.AccountId': null, Roles: null }
                ]
            })
        );
        const element = await mount();
        const table = element.shadowRoot.querySelector('lightning-datatable');

        expect(table.columns[0]).toEqual({ label: 'Person', fieldName: 'c0_link', type: 'url', typeAttributes: { label: { fieldName: 'c0' }, target: '_self' } });
        expect(table.data).toEqual([
            { Id: '07kA', c0: 'Elena Rivera', c0_link: '/001A', openId: '001A', c1: 'Client' },
            { Id: '07kB', c0: null, c0_link: undefined, c1: null }
        ]);

        rowAction(element, 'open', table.data[0]);
        expect(navigatedTo).toHaveBeenLastCalledWith({ type: 'standard__recordPage', attributes: { recordId: '001A', actionName: 'view' } });

        // A row whose lookup is empty opens itself.
        rowAction(element, 'open', table.data[1]);
        expect(navigatedTo).toHaveBeenLastCalledWith({ type: 'standard__recordPage', attributes: { recordId: '07kB', actionName: 'view' } });
    });

    it('draws only the first columns when limited, keeping the one a row opens by', async () => {
        listPage.mockResolvedValue(
            view({
                columns: [
                    { name: 'Code__c', label: 'Code', dataType: 'STRING', problems: [] },
                    { name: 'Level__c', label: 'Level', dataType: 'PICKLIST', problems: [] },
                    { name: 'Firm_Code__c', label: 'Firm', dataType: 'STRING', problems: [] },
                    { name: 'Parent.Name', label: 'Under', dataType: 'STRING', problems: [], opens: 'ParentId' }
                ],
                rows: [{ Id: '0ZbA', Code__c: 'ALPHA-ENSEMBLE', Level__c: 'Team', Firm_Code__c: 'ALPHA', 'Parent.Name': 'Alpha', ParentId: '0ZbP' }]
            })
        );
        const limited = await mount({ columnLimit: '2' });
        expect(limited.shadowRoot.querySelector('lightning-datatable').columns.map((column) => column.label)).toEqual(['Code', 'Level', undefined]);

        const inPlace = await mount({ columnLimit: 2, openInPlace: true });
        expect(inPlace.shadowRoot.querySelector('lightning-datatable').columns.map((column) => column.label)).toEqual(['Code', 'Level', 'Under', undefined]);

        const unlimited = await mount();
        expect(unlimited.shadowRoot.querySelector('lightning-datatable').columns).toHaveLength(5);
    });

    it('opens in place for a host that moves to the record', async () => {
        listPage.mockResolvedValue(
            view({
                columns: [
                    { name: 'Roles', label: 'Roles', dataType: 'MULTIPICKLIST', problems: [] },
                    { name: 'Contact.Account.Name', label: 'Person', dataType: 'STRING', problems: [], opens: 'Contact.AccountId' }
                ],
                rows: [{ Id: '07kA', Roles: 'Client', 'Contact.Account.Name': 'Elena Rivera', 'Contact.AccountId': '001A' }]
            })
        );
        const element = await mount({ openInPlace: true });
        const opened = jest.fn();
        element.addEventListener('open', opened);
        const table = element.shadowRoot.querySelector('lightning-datatable');

        // The column that opens a record is the one to click, even when it is not the first.
        expect(table.columns[0]).toEqual({ label: 'Roles', fieldName: 'c0', type: 'text' });
        expect(table.columns[1]).toEqual({
            label: 'Person',
            fieldName: 'c1',
            type: 'button',
            typeAttributes: { label: { fieldName: 'c1' }, name: 'open', variant: 'base' }
        });

        rowAction(element, 'open', table.data[0]);

        expect(opened).toHaveBeenCalledTimes(1);
        expect(opened.mock.calls[0][0].detail).toEqual({ recordId: '07kA', openId: '001A', name: 'Elena Rivera' });
        expect(navigatedTo).not.toHaveBeenCalled();
    });

    it('with no column that opens a record, the first is the one to click in place', async () => {
        const element = await mount({ openInPlace: true });
        const opened = jest.fn();
        element.addEventListener('open', opened);
        const table = element.shadowRoot.querySelector('lightning-datatable');

        expect(table.columns[0].type).toBe('button');
        expect(table.columns[1].type).toBe('text');
        rowAction(element, 'open', table.data[0]);

        expect(opened.mock.calls[0][0].detail).toEqual({ recordId: '006A', openId: undefined, name: 'First' });
    });

    it('asks its host for a new record or an edit', async () => {
        const element = await mount();
        const asked = jest.fn();
        element.addEventListener('new', asked);
        element.addEventListener('edit', asked);

        element.shadowRoot.querySelector('[data-id="new"]').click();
        rowAction(element, 'edit', { Id: '006B' });

        expect(asked.mock.calls.map(([event]) => [event.type, event.detail])).toEqual([
            ['new', null],
            ['edit', { recordId: '006B' }]
        ]);
    });

    it('deletes after the user confirms, then loads again and tells its host', async () => {
        LightningConfirm.open = jest.fn().mockResolvedValue(true);
        const element = await mount();
        const deleted = jest.fn();
        element.addEventListener('deleted', deleted);

        rowAction(element, 'delete', { Id: '006A' });
        await flush();

        expect(LightningConfirm.open).toHaveBeenCalledTimes(1);
        expect(removeRecord).toHaveBeenCalledWith({ blueprint: BLUEPRINT, recordId: '006A' });
        expect(listPage).toHaveBeenCalledTimes(2);
        expect(deleted.mock.calls[0][0].detail).toEqual({ recordId: '006A' });
    });

    it('leaves the record alone when the user does not confirm', async () => {
        LightningConfirm.open = jest.fn().mockResolvedValue(false);
        const element = await mount();
        const deleted = jest.fn();
        element.addEventListener('deleted', deleted);

        rowAction(element, 'delete', { Id: '006A' });
        await flush();

        expect(removeRecord).not.toHaveBeenCalled();
        expect(listPage).toHaveBeenCalledTimes(1);
        expect(deleted).not.toHaveBeenCalled();
    });

    it('says so when there is nothing to list', async () => {
        listPage.mockResolvedValue(view({ rows: [], total: 0 }));
        const element = await mount();
        const root = element.shadowRoot;

        expect(root.querySelector('lightning-datatable')).toBeNull();
        expect(root.querySelector('[data-id="empty"]')).not.toBeNull();
        expect(root.querySelector('[data-id="heading"]').textContent).toBe('Deals (0)');
    });

    it('shows the message the server gives when something fails', async () => {
        listPage.mockRejectedValue({ body: { message: 'There is no object named Nope__c' } });
        const element = await mount();

        expect(element.shadowRoot.querySelector('[data-id="failure"]').textContent).toBe('There is no object named Nope__c');
    });

    it('loads the current page again when asked', async () => {
        const element = await mount();
        await element.refresh();

        expect(listPage).toHaveBeenCalledTimes(2);
    });
    it("calls the row's Open what its host asks", async () => {
        const element = await mount({ openInPlace: true, openLabel: 'Choose' });
        const actions = element.shadowRoot.querySelector('lightning-datatable').columns.find((column) => column.type === 'action');

        expect(actions.typeAttributes.rowActions[0]).toEqual({ label: 'Choose', name: 'open' });
    });
    it('offers a search box unless its host leaves it out', async () => {
        const shown = await mount();
        expect(shown.shadowRoot.querySelector('[data-id="search"]').type).toBe('search');

        const hidden = await mount({ hideSearch: true });
        expect(hidden.shadowRoot.querySelector('[data-id="search"]')).toBeNull();
    });

    it('asks again with the term, after a pause, from the first page', async () => {
        jest.useFakeTimers();
        const element = await mount();
        listPage.mockResolvedValue(view({ skip: 2 }));
        element.shadowRoot.querySelector('[data-id="next"]').click();
        await flush();
        expect(listPage).toHaveBeenLastCalledWith({ blueprint: BLUEPRINT, pageSize: 2, skip: 2 });

        const box = element.shadowRoot.querySelector('[data-id="search"]');
        box.dispatchEvent(new CustomEvent('change', { detail: { value: 'Ad' } }));
        box.dispatchEvent(new CustomEvent('change', { detail: { value: 'Ada ' } }));
        expect(listPage).toHaveBeenCalledTimes(2);

        listPage.mockResolvedValue(view({ rows: [], total: 0 }));
        jest.advanceTimersByTime(350);
        await flush();

        expect(listPage).toHaveBeenCalledTimes(3);
        expect(listPage).toHaveBeenLastCalledWith({ blueprint: BLUEPRINT, pageSize: 2, skip: 0, search: 'Ada' });
        expect(element.shadowRoot.querySelector('[data-id="empty"]').textContent.trim()).toBe('Nothing matches the search.');

        // An empty box lists everything again.
        listPage.mockResolvedValue(view());
        box.dispatchEvent(new CustomEvent('change', { detail: { value: '' } }));
        jest.advanceTimersByTime(350);
        await flush();
        expect(listPage).toHaveBeenLastCalledWith({ blueprint: BLUEPRINT, pageSize: 2, skip: 0 });
    });

    describe('the access lens', () => {
        it('asks nothing and adds no column without a lens user', async () => {
            const element = await mount();
            expect(recordAccess).not.toHaveBeenCalled();
            expect(element.shadowRoot.querySelector('lightning-datatable').columns[0].label).toBe('Name');
        });

        it("says what the lens user can do with each row's record, and Not known where there is no answer", async () => {
            recordAccess.mockResolvedValue({ '006A': 'Edit' });
            const element = await mount({ lensUserId: '005U' });
            const table = element.shadowRoot.querySelector('lightning-datatable');

            expect(recordAccess).toHaveBeenCalledWith({ userId: '005U', recordIds: ['006A', '006B'] });
            expect(table.columns[0]).toEqual({
                label: 'Their access',
                fieldName: 'lensText',
                type: 'text',
                initialWidth: 170,
                cellAttributes: { iconName: { fieldName: 'lensIcon' }, class: { fieldName: 'lensTone' } }
            });
            expect(table.data.map((row) => [row.Id, row.lensText, row.lensIcon, row.lensTone])).toEqual([
                ['006A', 'Edit', 'utility:edit', 'slds-text-color_success'],
                ['006B', 'Not known', 'utility:question', 'slds-text-color_weak']
            ]);
        });

        it('asks about the record a row opens, not the junction row', async () => {
            listPage.mockResolvedValue(
                view({
                    columns: [{ name: 'Contact.Account.Name', label: 'Person', dataType: 'STRING', problems: [], opens: 'Contact.AccountId' }],
                    rows: [
                        { Id: '07kA', 'Contact.Account.Name': 'Elena Rivera', 'Contact.AccountId': '001A' },
                        { Id: '07kB', 'Contact.Account.Name': null, 'Contact.AccountId': null }
                    ]
                })
            );
            recordAccess.mockResolvedValue({ '001A': 'None', '07kB': 'Read' });
            const element = await mount({ lensUserId: '005U' });

            expect(recordAccess).toHaveBeenCalledWith({ userId: '005U', recordIds: ['001A', '07kB'] });
            expect(element.shadowRoot.querySelector('lightning-datatable').data.map((row) => row.lensText)).toEqual(["Can't see", 'Read']);
        });

        it('asks again for a new user, and an answer to the earlier question is dropped', async () => {
            let answerFirst;
            recordAccess.mockReturnValueOnce(new Promise((resolve) => (answerFirst = resolve)));
            recordAccess.mockResolvedValueOnce({ '006A': 'Read', '006B': 'Read' });
            const element = await mount({ lensUserId: '005U' });

            element.lensUserId = '005V';
            await flush();
            answerFirst({ '006A': 'All', '006B': 'All' });
            await flush();

            expect(recordAccess).toHaveBeenLastCalledWith({ userId: '005V', recordIds: ['006A', '006B'] });
            expect(element.shadowRoot.querySelector('lightning-datatable').data.map((row) => row.lensText)).toEqual(['Read', 'Read']);
        });

        it('asks again for every page', async () => {
            recordAccess.mockResolvedValue({});
            const element = await mount({ lensUserId: '005U' });
            listPage.mockResolvedValue(view({ skip: 2, rows: [{ Id: '006C', Name: 'Third' }] }));
            element.shadowRoot.querySelector('[data-id="next"]').click();
            await flush();
            expect(recordAccess).toHaveBeenLastCalledWith({ userId: '005U', recordIds: ['006C'] });
        });

        it("shows the server's message when the lens is refused, and the rows still", async () => {
            recordAccess.mockRejectedValue({ body: { message: "Seeing another user's access needs the Reform Access Lens permission" } });
            const element = await mount({ lensUserId: '005U' });
            const root = element.shadowRoot;

            expect(root.querySelector('[data-id="lens-failure"]').textContent).toBe("Seeing another user's access needs the Reform Access Lens permission");
            expect(root.querySelector('lightning-datatable').data.map((row) => row.lensText)).toEqual(['Not known', 'Not known']);
        });
    });
});

describe('c-reform-list offering interviews', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
    });

    it('draws each interview beside New, and says which one was chosen', async () => {
        listPage.mockResolvedValue(view());
        const element = createElement('c-reform-list', { is: ReformList });
        Object.assign(element, { blueprint: BLUEPRINT, offers: [{ name: 'onboard', label: 'Onboard a company' }] });
        document.body.appendChild(element);
        await flush();
        const heard = jest.fn();
        element.addEventListener('offer', heard);

        const offer = element.shadowRoot.querySelector('[data-id="offer"]');
        expect(offer.label).toBe('Onboard a company');
        offer.click();

        expect(heard).toHaveBeenCalledTimes(1);
        expect(heard.mock.calls[0][0].detail).toEqual({ name: 'onboard' });
    });

    it('goes by what an interview says of itself, not by New, when it starts at another kind of record', async () => {
        listPage.mockResolvedValue(view({ canCreate: false }));
        const element = createElement('c-reform-list', { is: ReformList });
        Object.assign(element, {
            blueprint: BLUEPRINT,
            offers: [
                { name: 'may', label: 'May', allowed: true },
                { name: 'mayNot', label: 'May not', allowed: false }
            ]
        });
        document.body.appendChild(element);
        await flush();

        expect(element.shadowRoot.querySelector('[data-id="new"]')).toBeNull();
        expect([...element.shadowRoot.querySelectorAll('[data-id="offer"]')].map((offer) => offer.label)).toEqual(['May']);
    });

    it('offers none where New is not offered', async () => {
        listPage.mockResolvedValue(view({ canCreate: false }));
        const element = createElement('c-reform-list', { is: ReformList });
        Object.assign(element, { blueprint: BLUEPRINT, offers: [{ name: 'onboard', label: 'Onboard a company' }] });
        document.body.appendChild(element);
        await flush();

        expect(element.shadowRoot.querySelector('[data-id="offer"]')).toBeNull();
    });
});
