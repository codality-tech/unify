import { createElement } from 'lwc';
import ReformScaffold from 'c/reformScaffold';
import scaffold from '@salesforce/apex/ReformApi.scaffold';
import saveStructure from '@salesforce/apex/ReformApi.saveStructure';

jest.mock('@salesforce/apex/ReformApi.scaffold', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/ReformApi.saveStructure', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/ReformApi.table', () => ({ default: jest.fn(() => Promise.resolve(undefined)) }), { virtual: true });
jest.mock('@salesforce/apex/ReformApi.structure', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/ReformApi.lensAllowed', () => ({ default: jest.fn(() => Promise.resolve(false)) }), { virtual: true });
jest.mock('@salesforce/apex/ReformApi.recordAccess', () => ({ default: jest.fn(() => Promise.resolve({})) }), { virtual: true });

const ACCOUNTS = JSON.stringify({
    start: 'Account',
    nodes: { Account: { label: 'Account', blueprint: { sobjectName: 'Account', columns: [{ name: 'Name' }] } } },
    edges: []
});

async function flush() {
    for (let turn = 0; turn < 8; turn++) {
        // eslint-disable-next-line no-await-in-loop
        await Promise.resolve();
    }
}

async function mount(properties = {}) {
    const element = createElement('c-reform-scaffold', { is: ReformScaffold });
    Object.assign(element, properties);
    document.body.appendChild(element);
    await flush();
    return element;
}

const find = (element, id) => element.shadowRoot.querySelector(`[data-id="${id}"]`);

function type(element, id, value) {
    find(element, id).dispatchEvent(new CustomEvent('change', { detail: { value } }));
}

describe('c-reform-scaffold', () => {
    beforeEach(() => {
        scaffold.mockResolvedValue(ACCOUNTS);
        saveStructure.mockResolvedValue('a00X');
    });

    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
    });

    it('draws the object it is given as soon as it is on the page', async () => {
        const element = await mount({ objectName: 'Account' });

        expect(scaffold).toHaveBeenCalledWith({ objectName: 'Account', steps: 1 });
        const navigator = find(element, 'navigator');
        expect(navigator.structure).toBe(ACCOUNTS);
        expect(find(element, 'title').textContent).toBe('Any object on one screen');
    });

    it('waits for an object to be named, then draws it as far out as asked', async () => {
        const element = await mount();
        expect(scaffold).not.toHaveBeenCalled();
        expect(find(element, 'navigator')).toBeNull();

        find(element, 'draw').click();
        await flush();
        expect(find(element, 'failure').textContent).toBe('Name an object to draw.');

        type(element, 'object', ' Invoice__c ');
        type(element, 'steps', '2');
        find(element, 'draw').click();
        await flush();

        expect(scaffold).toHaveBeenCalledWith({ objectName: 'Invoice__c', steps: 2 });
        expect(find(element, 'failure')).toBeNull();
        expect(find(element, 'navigator').structure).toBe(ACCOUNTS);
    });

    it("shows the server's message for an object it cannot draw", async () => {
        scaffold.mockRejectedValue({ body: { message: 'There is no object named Nope__c that you can see' } });
        const element = await mount({ objectName: 'Nope__c' });

        expect(find(element, 'failure').textContent).toBe('There is no object named Nope__c that you can see');
        expect(find(element, 'navigator')).toBeNull();
    });

    it('saves what it drew under the name given', async () => {
        const element = await mount({ objectName: 'Account' });
        const toasted = jest.fn();
        element.addEventListener('lightning__showtoast', toasted);

        find(element, 'save').click();
        await flush();
        expect(saveStructure).not.toHaveBeenCalled();
        expect(find(element, 'failure').textContent).toBe('Give the structure an API name to save it under.');

        type(element, 'save-name', 'accounts_around');
        find(element, 'save').click();
        await flush();

        expect(saveStructure).toHaveBeenCalledWith({ apiName: 'accounts_around', objectName: 'Account', structure: ACCOUNTS });
        expect(toasted.mock.calls[0][0].detail.title).toBe('Saved as accounts_around');
    });

    it("shows the server's refusal to save under a name taken", async () => {
        saveStructure.mockRejectedValue({ body: { message: 'A blueprint named accounts_around is already stored' } });
        const element = await mount({ objectName: 'Account' });
        type(element, 'save-name', 'accounts_around');
        find(element, 'save').click();
        await flush();

        expect(find(element, 'failure').textContent).toBe('A blueprint named accounts_around is already stored');
    });
});
