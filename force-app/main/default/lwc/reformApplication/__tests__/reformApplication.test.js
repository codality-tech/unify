import { createElement } from 'lwc';
import LightningConfirm from 'lightning/confirm';
import ReformApplication from 'c/reformApplication';
import computeForm from '@salesforce/apex/ReformApi.form';
import { getRecords } from 'lightning/uiRecordApi';
import saveApplication from '@salesforce/apex/ReformApi.saveApplication';
import { read } from '../../reformNavigator/structure';

jest.mock('@salesforce/apex/ReformApi.form', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/ReformApi.formWithNames', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/ReformApi.table', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/ReformApi.remove', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/ReformApi.saveApplication', () => ({ default: jest.fn() }), { virtual: true });

// A company a team takes on (an engagement row, which names the company), the company's contacts
// (each a person, new or picked), and its tickets, whose contact is chosen among those people.
const SHAPE = read({
    nodes: {
        team: { blueprint: 'teams' },
        engagement: { blueprint: 'engagements', label: 'Engagement' },
        relation: { blueprint: 'relations', label: 'Contact' },
        ticket: { blueprint: 'tickets', label: 'Ticket' }
    },
    edges: [{ parent: 'team', child: 'engagement', field: 'Team__c', application: 'onboard' }],
    applications: {
        onboard: {
            label: 'Onboard a company',
            start: 'engagement',
            steps: [
                { node: 'relation', under: 'engagement.AccountId', field: 'AccountId', label: 'People', least: 1 },
                { node: 'ticket', under: 'engagement.AccountId', label: 'Tickets', choose: { ContactId: 'relation.ContactId' } }
            ]
        }
    }
});

function part(overrides) {
    return { kind: 'FIELD', width: 12, visible: true, problems: [], required: false, readOnly: false, reactive: false, value: null, ...overrides };
}

const FORMS = {
    engagements: {
        label: 'Engagement',
        parts: [part({ name: 'AccountId', label: 'Company', dataType: 'REFERENCE', lookupTo: 'Account', required: true, createBlueprint: 'companies', createLabel: 'New Company' })]
    },
    companies: { label: 'Company', parts: [part({ name: 'Name', label: 'Company name', dataType: 'STRING', required: true })] },
    relations: {
        label: 'Contact',
        parts: [part({ name: 'ContactId', label: 'Person', dataType: 'REFERENCE', lookupTo: 'Contact', required: true, createBlueprint: 'people', createLabel: 'New Person' })]
    },
    people: {
        label: 'Person',
        parts: [part({ name: 'FirstName', label: 'First Name', dataType: 'STRING' }), part({ name: 'LastName', label: 'Last Name', dataType: 'STRING' })]
    },
    tickets: {
        label: 'Ticket',
        parts: [
            part({ name: 'Subject', label: 'Subject', dataType: 'STRING' }),
            part({ name: 'ContactId', label: 'Contact', dataType: 'REFERENCE', lookupTo: 'Contact', required: true })
        ]
    }
};

function formFor({ blueprint }) {
    const form = FORMS[blueprint.name];
    return Promise.resolve({ objectName: blueprint.name, recordId: null, saved: false, problems: [], canEdit: true, ...JSON.parse(JSON.stringify(form)) });
}

async function flush() {
    for (let turn = 0; turn < 12; turn++) {
        // eslint-disable-next-line no-await-in-loop
        await Promise.resolve();
    }
}

async function mount() {
    const element = createElement('c-reform-application', { is: ReformApplication });
    Object.assign(element, {
        structureName: 'explore',
        application: SHAPE.applications.onboard,
        nodes: SHAPE.nodes,
        parameters: [{ name: 'Team__c', fixedValue: 'T1' }]
    });
    document.body.appendChild(element);
    await flush();
    return element;
}

const all = (element, selector) => [...element.shadowRoot.querySelectorAll(selector)];
const entries = (element) => all(element, 'c-reform-entry:not([data-id="made-entry"])');
const entryOf = (element, blueprintName) => entries(element).filter((entry) => entry.blueprint.name === blueprintName);
const inside = (entry, selector) => entry.shadowRoot.querySelector(selector);

async function add(element, step) {
    all(element, '[data-id="add"]')
        .find((button) => button.dataset.step === step)
        .click();
    await flush();
}

async function type(entry, field, value) {
    inside(entry, `[data-field="${field}"]`).dispatchEvent(new CustomEvent('change', { detail: { value } }));
    await flush();
}

// "New ..." at a lookup, the new record's values, then Use.
async function make(element, entry, values) {
    inside(entry, '[data-id="make"]').click();
    await flush();
    const made = element.shadowRoot.querySelector('[data-id="made-entry"]');
    for (const field of Object.keys(values)) {
        // eslint-disable-next-line no-await-in-loop
        await type(made, field, values[field]);
    }
    element.shadowRoot.querySelector('[data-id="made-use"]').click();
    await flush();
}

describe('c-reform-application', () => {
    beforeEach(() => {
        computeForm.mockImplementation(formFor);
        saveApplication.mockResolvedValue({ saved: true, startId: 'C9', refused: {} });
    });

    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
    });

    it('starts with the start record, filed under the place, and offers each step under it', async () => {
        const element = await mount();

        expect(element.shadowRoot.querySelector('[data-id="title"]').textContent).toBe('Onboard a company');
        const start = entries(element);
        expect(start).toHaveLength(1);
        expect(start[0].blueprint).toEqual({ name: 'engagements', parameters: [{ name: 'Team__c', fixedValue: 'T1' }] });
        expect(all(element, '[data-id="step"]').map((step) => step.dataset.step)).toEqual(['relation', 'ticket']);
        expect(element.shadowRoot.querySelector('[data-id="remove"]')).toBeNull();
        expect(element.unsaved).toBe(false);
    });

    it('adds a step\'s form with the lookup the interview fills hidden, and removes it again', async () => {
        const element = await mount();

        await add(element, 'relation');
        const [member] = entryOf(element, 'relations');
        expect(member.blueprint.parameters).toEqual([{ name: 'AccountId', hidden: true, required: false }]);
        expect(element.unsaved).toBe(true);

        element.shadowRoot.querySelector('[data-id="remove"]').click();
        await flush();
        expect(entryOf(element, 'relations')).toHaveLength(0);
    });

    it('offers the people entered as contacts as a ticket\'s contact, by name once they have one', async () => {
        const element = await mount();
        await add(element, 'relation');
        await add(element, 'relation');
        await add(element, 'ticket');
        const [first] = entryOf(element, 'relations');

        await make(element, first, { FirstName: 'Ada', LastName: 'Lovelace' });

        const [ticket] = entryOf(element, 'tickets');
        const choice = inside(ticket, '[data-id="choice"]');
        // The second contact holds no person yet, so it is not offered.
        expect(choice.options).toEqual([{ value: 'r2', label: 'Ada Lovelace (Contact 1)' }]);
    });

    it('offers a person found with the search by their name too', async () => {
        const element = await mount();
        await add(element, 'relation');
        await add(element, 'ticket');
        const [first] = entryOf(element, 'relations');

        inside(first, 'lightning-record-picker[data-field="ContactId"]').dispatchEvent(
            new CustomEvent('change', { detail: { recordId: '003000000000001AAA' } })
        );
        await flush();
        expect(getRecords.getLastConfig()).toEqual({ records: [{ recordIds: ['003000000000001AAA'], optionalFields: ['Contact.Name'] }] });
        getRecords.emit({ results: [{ statusCode: 200, result: { id: '003000000000001AAA', fields: { Name: { value: 'Charles Babbage' } } } }] });
        await flush();

        const [ticket] = entryOf(element, 'tickets');
        expect(inside(ticket, '[data-id="choice"]').options).toEqual([{ value: 'r2', label: 'Charles Babbage (Contact 1)' }]);
    });

    it('saves every form as one interview, and says where it went', async () => {
        const element = await mount();
        const saved = jest.fn();
        element.addEventListener('saved', saved);
        const [start] = entries(element);
        await make(element, start, { Name: 'Analytical Engines' });
        await add(element, 'relation');
        await make(element, entryOf(element, 'relations')[0], { FirstName: 'Ada', LastName: 'Lovelace' });
        await add(element, 'ticket');
        const [ticket] = entryOf(element, 'tickets');
        await type(ticket, 'Subject', 'Welcome call');
        inside(ticket, '[data-id="choice"]').dispatchEvent(new CustomEvent('change', { detail: { value: 'r2' } }));
        await flush();

        element.shadowRoot.querySelector('[data-id="save"]').click();
        await flush();

        expect(saveApplication).toHaveBeenCalledTimes(1);
        const asked = saveApplication.mock.calls[0][0];
        expect(asked.structureName).toBe('explore');
        expect(asked.application).toBe('onboard');
        expect(JSON.parse(asked.entered)).toEqual({
            parameters: [{ name: 'Team__c', fixedValue: 'T1' }],
            records: [
                { key: 'r1', step: 'engagement', values: { AccountId: { create: { Name: 'Analytical Engines' } } } },
                { key: 'r2', step: 'relation', parent: 'r1', values: { ContactId: { create: { FirstName: 'Ada', LastName: 'Lovelace' } } } },
                { key: 'r3', step: 'ticket', parent: 'r1', values: { Subject: 'Welcome call', ContactId: { chosen: 'r2' } } }
            ]
        });
        expect(saved.mock.calls[0][0].detail).toEqual({ startId: 'C9' });
    });

    it('shows each refusal on its own form, and keeps everything typed', async () => {
        saveApplication.mockResolvedValue({ saved: false, refused: { r2: 'Person: this person is a contact already: pick Ada Lovelace' } });
        const element = await mount();
        await add(element, 'relation');

        element.shadowRoot.querySelector('[data-id="save"]').click();
        await flush();

        const [contact] = entryOf(element, 'relations');
        expect(inside(contact, '[data-id="failure"]').textContent).toBe('Person: this person is a contact already: pick Ada Lovelace');
        expect(element.shadowRoot.querySelector('[data-id="failure"]').textContent).toBe('Nothing was saved: one form says what to change.');
        expect(entries(element)).toHaveLength(2);
    });

    it('asks for the records a step needs before it sends anything', async () => {
        const element = await mount();

        element.shadowRoot.querySelector('[data-id="save"]').click();
        await flush();

        expect(saveApplication).not.toHaveBeenCalled();
        expect(element.shadowRoot.querySelector('[data-id="failure"]').textContent).toBe('People: add at least 1');
    });

    it('says when a field is empty or does not fit, and sends nothing', async () => {
        const element = await mount();
        await add(element, 'relation');
        const [start] = entries(element);
        // The browser's own check, as a required field left empty or an email that is not one.
        start.shadowRoot.querySelectorAll('[data-field]').forEach((input) => {
            input.reportValidity = () => false;
        });

        element.shadowRoot.querySelector('[data-id="save"]').click();
        await flush();

        expect(saveApplication).not.toHaveBeenCalled();
        expect(element.shadowRoot.querySelector('[data-id="failure"]').textContent).toBe('Some fields need a value, or a different one: each is marked.');
    });

    it('asks before it drops what was entered', async () => {
        const element = await mount();
        const cancelled = jest.fn();
        element.addEventListener('cancel', cancelled);
        await add(element, 'relation');

        LightningConfirm.open = jest.fn().mockResolvedValue(false);
        element.shadowRoot.querySelector('[data-id="cancel"]').click();
        await flush();
        expect(cancelled).not.toHaveBeenCalled();

        LightningConfirm.open = jest.fn().mockResolvedValue(true);
        element.shadowRoot.querySelector('[data-id="cancel"]').click();
        await flush();
        expect(cancelled).toHaveBeenCalledTimes(1);
    });
});
