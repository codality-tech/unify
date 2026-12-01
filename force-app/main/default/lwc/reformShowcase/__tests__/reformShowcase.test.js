import { createElement } from 'lwc';
import ReformShowcase from 'c/reformShowcase';
import listPage from '@salesforce/apex/ReformApi.table';

jest.mock('@salesforce/apex/ReformApi.table', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/ReformApi.form', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/ReformApi.remove', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/ReformApi.formWithNames', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/ReformApi.structure', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/ReformApi.lensAllowed', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/ReformApi.recordAccess', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/ReformApi.runAction', () => ({ default: jest.fn() }), { virtual: true });

async function flush() {
    for (let turn = 0; turn < 8; turn++) {
        // eslint-disable-next-line no-await-in-loop
        await Promise.resolve();
    }
}

describe('c-reform-showcase', () => {
    beforeEach(() => {
        listPage.mockResolvedValue({ label: 'Record', pluralLabel: 'Records', problems: [], columns: [], rows: [], total: 0, pageSize: 5, skip: 0 });
    });

    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
    });

    it('shows one sample at a time and builds a new panel for the one chosen', async () => {
        const element = createElement('c-reform-showcase', { is: ReformShowcase });
        document.body.appendChild(element);
        await flush();
        const chooser = element.shadowRoot.querySelector('lightning-radio-group');
        const firstPanel = element.shadowRoot.querySelector('c-reform-panel');

        expect(chooser.options.map((option) => option.value)).toEqual(['accounts', 'contacts', 'deals', 'navigator']);
        expect(firstPanel.blueprint.sobjectName).toBe('Account');
        expect(listPage.mock.calls[0][0]).toMatchObject({ pageSize: 5, skip: 0 });

        chooser.dispatchEvent(new CustomEvent('change', { detail: { value: 'deals' } }));
        await flush();

        const panels = element.shadowRoot.querySelectorAll('c-reform-panel');
        expect(panels).toHaveLength(1);
        expect(panels[0]).not.toBe(firstPanel);
        expect(panels[0].blueprint.sobjectName).toBe('Opportunity');
        expect(listPage.mock.calls[1][0].blueprint.filters).toEqual(['IsClosed = false']);
    });

    it('shows the navigator with a structure given whole, starting at its list of accounts', async () => {
        const element = createElement('c-reform-showcase', { is: ReformShowcase });
        document.body.appendChild(element);
        await flush();

        element.shadowRoot.querySelector('lightning-radio-group').dispatchEvent(new CustomEvent('change', { detail: { value: 'navigator' } }));
        await flush();

        expect(element.shadowRoot.querySelector('c-reform-panel')).toBeNull();
        const navigator = element.shadowRoot.querySelector('c-reform-navigator');
        expect(navigator.structure.start).toBe('account');
        expect(Object.keys(navigator.structure.nodes)).toEqual(['account', 'contact', 'deal']);
        expect(navigator.structure.edges.map((edge) => `${edge.child} under ${edge.parent}`)).toEqual(['account under account', 'contact under account', 'deal under account']);
        expect(listPage.mock.calls[1][0].blueprint.sobjectName).toBe('Account');
    });
});
