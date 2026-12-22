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

describe('interviews (applications)', () => {
    const nodes = {
        team: { blueprint: 'teams' },
        engagement: { blueprint: 'engagements' },
        relation: { blueprint: 'relations' },
        ticket: { blueprint: 'tickets' },
        followup: { blueprint: 'tickets' }
    };
    const onboard = {
        label: 'Onboard a company',
        start: 'engagement',
        steps: [
            { node: 'relation', under: 'engagement.AccountId', field: 'AccountId', label: 'People', least: 1 },
            { node: 'ticket', under: 'engagement.AccountId', choose: { ContactId: 'relation.ContactId' } },
            { node: 'followup', under: 'ticket', field: 'ParentId', choose: { ContactId: 'relation.ContactId' } }
        ]
    };
    const offering = (application) => [{ parent: 'team', child: 'engagement', field: 'Team__c', application }];

    it('reads an interview, its steps in order with the start first, and the edge that offers it', () => {
        const shape = read({ nodes, edges: offering('onboard'), applications: { onboard } });

        expect(shape.problems).toEqual([]);
        const application = shape.applications.onboard;
        expect(application.label).toBe('Onboard a company');
        expect(application.start).toBe('engagement');
        expect(application.steps.map((step) => step.name)).toEqual(['engagement', 'relation', 'ticket', 'followup']);
        expect(application.steps[1]).toMatchObject({ node: 'relation', label: 'People', field: 'AccountId', least: 1, under: { step: 'engagement', lookup: 'AccountId' } });
        expect(application.steps[2].field).toBeUndefined();
        expect(application.steps[2].choose.ContactId).toEqual({ written: 'relation.ContactId', step: 'relation', lookup: 'ContactId' });
        expect(application.steps[3].under).toEqual({ written: 'ticket', step: 'ticket', lookup: undefined });
        expect(shape.edges[0].application).toBe('onboard');
    });

    it('leaves out an interview with a mistake, says where it is, and offers it nowhere', () => {
        const wrong = {
            start: 'engagement',
            steps: [
                { node: 'ticket', under: 'relation' },
                { node: 'relation', under: 'engagement', choose: { ContactId: 'nobody.Id' } },
                { node: 'engagement', under: 'engagement' }
            ]
        };
        const shape = read({
            nodes,
            edges: [...offering('wrong'), ...offering('onboard'), { parent: 'engagement', child: 'ticket', field: 'X', application: 'onboard' }],
            applications: { wrong, onboard, lost: { start: 'nowhere' }, odd: 'not an object' }
        });

        expect(shape.applications.wrong).toBeUndefined();
        expect(shape.applications.lost).toBeUndefined();
        expect(Object.keys(shape.applications)).toEqual(['onboard']);
        expect(shape.problems).toEqual([
            'Application wrong, step 1: under must name a step declared before this one',
            'Application wrong, step 2: ContactId chooses from nobody.Id, which is not a step declared before this one',
            'Application wrong, step 3: another step is called engagement already; give this one a name',
            'Application lost: start must name a node',
            'Application odd: start must name a node',
            'Edge 1 offers the application wrong, which is not one that can be used',
            "Edge 3 offers the application onboard, which starts at engagement, not at the edge's child ticket"
        ]);
        expect(shape.edges.map((edge) => edge.application)).toEqual([undefined, 'onboard', undefined]);
    });

    it('reads an offer that starts at the record the rows open, with what the place gives it', () => {
        const opening = (application, opens = 'relation') =>
            read({ nodes, edges: [{ ...offering(application)[0], opens }], applications: { meet: { start: 'relation', steps: [] } } });

        const shape = opening({ name: 'meet', fill: { Territory_Code__c: 'Code__c' } });
        expect(shape.problems).toEqual([]);
        expect(shape.edges[0].application).toBe('meet');
        expect(shape.edges[0].applicationFill).toEqual({ Territory_Code__c: 'Code__c' });
        expect(opening({ name: 'meet', fill: { A: 'B' } }, { node: 'relation', path: 'X' }).problems).toEqual([]);

        const refused = (application, opens) => {
            const wrong = opening(application, opens);
            expect(wrong.edges[0].application).toBeUndefined();
            expect(wrong.edges[0].applicationFill).toBeUndefined();
            return wrong.problems[0];
        };
        expect(refused({ name: 'meet', fill: { A: 'B' } }, 'ticket')).toBe(
            'Edge 1 offers the application meet with fill, which starts at relation, not at the node the edge opens'
        );
        const shapeOfFill = 'Edge 1 offers the application meet: fill must be an object, each key a field of relation and each value a field of team';
        expect(refused({ name: 'meet', fill: {} })).toBe(shapeOfFill);
        expect(refused({ name: 'meet', fill: 'Code__c' })).toBe(shapeOfFill);
        expect(refused({ name: 'meet', fill: { A: '' } })).toBe(shapeOfFill);
        expect(refused({ name: 'meet' })).toBe("Edge 1 offers the application meet, which starts at relation, not at the edge's child engagement");
    });

    it('says when applications are not an object', () => {
        expect(read({ nodes, applications: [] }).problems).toEqual(['applications must be an object, each key an application']);
        expect(read({ nodes }).applications).toEqual({});
    });
});
