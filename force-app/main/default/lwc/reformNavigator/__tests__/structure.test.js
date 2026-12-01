import { read, fill, nameColumnFor } from '../structure';

describe('a navigator structure', () => {
    it('reads nodes and edges, with a node given as a name or as a definition', () => {
        const shape = read(
            JSON.stringify({
                start: 'household',
                startFilter: 'Name != null',
                nodes: {
                    unit: 'units',
                    household: { blueprint: { name: 'households', pluralLabel: 'Homes' }, label: 'Household' }
                },
                edges: [{ parent: 'unit', child: 'household', field: 'Unit__c', opens: 'household' }]
            })
        );

        expect(shape.problems).toEqual([]);
        expect(shape.start).toBe('household');
        expect(shape.startFilter).toBe('Name != null');
        expect(shape.nodes.unit).toEqual({ alias: 'unit', label: undefined, blueprint: { name: 'units' }, actions: [] });
        expect(shape.nodes.household.blueprint).toEqual({ name: 'households', pluralLabel: 'Homes' });
        expect(shape.edges).toEqual([{ parent: 'unit', child: 'household', field: 'Unit__c', opens: { node: 'household' }, index: 0 }]);
    });

    it('reads the nested form: related goes down, lookups go up, and a name met again is the same node', () => {
        const shape = read({
            name: 'units',
            label: 'Unit',
            related: [
                { field: 'ParentBranchUnitId', blueprint: 'units', label: 'Units under it' },
                {
                    field: 'BranchUnitId',
                    blueprint: {
                        sobjectName: 'BranchUnitBusinessMember',
                        lookups: [{ field: 'BusinessUnitMemberId', blueprint: { name: 'users' } }]
                    }
                }
            ],
            lookups: [{ field: 'Division__c', blueprint: { name: 'divisions', related: [{ field: 'Division__c', blueprint: 'units' }] } }]
        });

        expect(shape.problems).toEqual([]);
        expect(shape.start).toBe('units');
        expect(Object.keys(shape.nodes).sort()).toEqual(['divisions', 'node1', 'units', 'users']);
        expect(shape.nodes.units.blueprint).toEqual({ name: 'units', label: 'Unit' });
        expect(shape.nodes.node1.blueprint).toEqual({ sobjectName: 'BranchUnitBusinessMember' });
        const ways = shape.edges.map((edge) => `${edge.parent} > ${edge.child} by ${edge.field}`);
        expect(ways).toEqual([
            'units > units by ParentBranchUnitId',
            'users > node1 by BusinessUnitMemberId',
            'units > node1 by BranchUnitId',
            'divisions > units by Division__c',
            'divisions > units by Division__c'
        ]);
        expect(shape.edges[0].label).toBe('Units under it');
    });

    it('says what is wrong and keeps what is right', () => {
        const shape = read({
            nodes: { unit: { blueprint: 'units' }, nothing: {} },
            edges: [
                { parent: 'unit', child: 'unit', field: 'ParentBranchUnitId' },
                { parent: 'unit', child: 'ghost', field: 'X__c' },
                { parent: 'unit', child: 'unit' },
                { parent: 'unit', child: 'unit', field: 'X__c', only: 'sideways', opens: 'nowhere' }
            ],
            start: 'missing'
        });

        expect(shape.problems).toEqual([
            'Node nothing has no blueprint',
            'Edge 2: child ghost is not a node',
            'Edge 3: has no field',
            'Edge 4: opens nowhere, which is not a node',
            'Edge 4: only must be "up" or "down"',
            'start names missing, which is not a node'
        ]);
        expect(shape.edges.length).toBe(1);
        expect(shape.start).toBe('unit');
    });

    it('turns what cannot be a structure into a problem, never an error', () => {
        expect(read('{"nodes":').problems[0]).toMatch(/^The structure is not valid JSON/);
        expect(read('[1, 2]').problems).toEqual(['The structure must be a JSON object: nodes and edges, or a blueprint with related and lookups']);
        expect(read(null).nodes).toEqual({});
        expect(read({ nodes: [] }).problems).toEqual(['nodes must be an object, each key a node']);
        expect(read({ name: 'a', related: 'b' }).problems).toEqual(['related of a must be a list']);
    });
});

describe("a node's actions", () => {
    it('keeps the actions that can run, with their question, and says what is wrong with the rest', () => {
        const shape = read({
            nodes: {
                account: {
                    blueprint: 'accounts',
                    actions: [
                        { label: 'Copy', type: 'apex', namespace: 'unif', name: 'CloneAction', confirm: 'Copy it?', inputs: { plan: 'Firm' } },
                        { label: 'Submit', type: 'Flow', name: 'Submit_Account' },
                        { type: 'apex', name: 'Nameless' },
                        { label: 'Odd', type: 'quickAction', name: 'Anything' },
                        { label: 'Copy', type: 'flow', name: 'Again' }
                    ]
                },
                person: { blueprint: 'people', actions: 'Copy' }
            }
        });

        expect(shape.nodes.account.actions).toEqual([
            { label: 'Copy', confirm: 'Copy it?' },
            { label: 'Submit', confirm: undefined }
        ]);
        expect(shape.nodes.person.actions).toEqual([]);
        expect(shape.problems).toEqual([
            'Node account, action 3 has no label',
            'Node account, action 4 (Odd) needs a type, apex or flow, and a name',
            'Node account, action 5: another action is already called Copy',
            'Node person: actions must be a list'
        ]);
    });

    it('keeps a showWhen rule that is a filter, and drops an action whose rule is anything else', () => {
        const shape = read({
            nodes: {
                account: {
                    blueprint: 'accounts',
                    actions: [
                        { label: 'Submit', type: 'flow', name: 'Submit_Account', showWhen: " Status__c = 'Draft' " },
                        { label: 'Close', type: 'flow', name: 'Close_Account', showWhen: { Status__c: 'Open' } },
                        { label: 'Empty', type: 'flow', name: 'Empty_Rule', showWhen: '  ' },
                        { label: 'Always', type: 'flow', name: 'No_Rule', showWhen: null }
                    ]
                }
            }
        });

        expect(shape.nodes.account.actions).toEqual([
            { label: 'Submit', confirm: undefined, showWhen: "Status__c = 'Draft'" },
            { label: 'Always', confirm: undefined, showWhen: undefined }
        ]);
        expect(shape.problems).toEqual([
            "Node account, action 2 (Close): showWhen must be a filter, such as Status__c = 'Draft'",
            "Node account, action 3 (Empty): showWhen must be a filter, such as Status__c = 'Draft'"
        ]);
    });
});

describe('a filter that names a node on the trail', () => {
    it('takes the latest record of that node, quoted', () => {
        const ids = { household: '001H', person: '001P' };
        expect(fill('Primary_Group__c = {~household.Id}', ids)).toEqual({ filter: "Primary_Group__c = '001H'", missing: [] });
        expect(fill('A__c = {~household.rec.Id} AND B__c = {~ person }', ids).filter).toBe("A__c = '001H' AND B__c = '001P'");
    });

    it('is not drawn when the trail has not been through the node, or asks for more than the Id', () => {
        expect(fill('A__c = {~household.Id} AND B__c = {~team.Id}', { household: '001H' })).toEqual({ filter: null, missing: ['team'] });
        expect(fill('Name = {~household.Name}', { household: '001H' }).missing).toEqual(['household.Name (only .Id can be used)']);
    });
});

describe('the column that names a linked record', () => {
    it('follows the lookup to its name', () => {
        expect(nameColumnFor('AccountId')).toBe('Account.Name');
        expect(nameColumnFor('Contact.AccountId')).toBe('Contact.Account.Name');
        expect(nameColumnFor('Primary_Owner__c')).toBe('Primary_Owner__r.Name');
        expect(nameColumnFor('Id')).toBe('Name');
    });
});
