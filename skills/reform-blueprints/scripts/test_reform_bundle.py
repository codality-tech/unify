"""Tests for reform_bundle.py: python -m unittest test_reform_bundle (from this folder)."""
import contextlib
import io
import json
import os
import re
import shutil
import tempfile
import unittest
import xml.etree.ElementTree as ElementTree

import reform_bundle

HERE = os.path.dirname(os.path.abspath(__file__))
EXAMPLE = os.path.join(HERE, '..', 'examples', 'sales.json')
METADATA = '{http://soap.sforce.com/2006/04/metadata}'


def checked(bundle, stored=()):
    report, entries = reform_bundle.check_bundle(bundle, list(stored))
    return report.errors, report.warnings, entries


def one(errors, fragment):
    found = [e for e in errors if fragment in e]
    assert found, f'no line has "{fragment}" in:\n' + '\n'.join(errors)
    return found[0]


def run(*argv):
    """main, with what it prints kept: (exit code, stdout, stderr)."""
    out, err = io.StringIO(), io.StringIO()
    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
        code = reform_bundle.main(list(argv))
    return code, out.getvalue(), err.getvalue()


def example():
    with open(EXAMPLE, encoding='utf-8') as handle:
        return json.load(handle)


class Folder(unittest.TestCase):
    """A test with a folder of its own for the files it writes."""

    def setUp(self):
        self.folder = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.folder, True)

    def write(self, name, value):
        path = os.path.join(self.folder, name)
        with open(path, 'w', encoding='utf-8') as handle:
            json.dump(value, handle)
        return path

    def write_bytes(self, name, data, encoding='utf-8'):
        path = os.path.join(self.folder, name)
        with open(path, 'wb') as handle:
            handle.write(data.encode(encoding))
        return path


class CheckTest(unittest.TestCase):
    def test_the_example_is_clean(self):
        errors, warnings, entries = checked(example())
        self.assertEqual([], errors)
        self.assertEqual([], warnings)
        self.assertEqual(['sales_accounts', 'sales_contacts', 'sales_opportunities', 'sales_contact_roles', 'sales_cases',
                          'sales_explorer'], [e['name'] for e in entries], 'in the bundle\'s order: one deployment has none')

    def test_keys_reform_would_ignore(self):
        errors, _, _ = checked({'blueprints': [{
            'name': 'a', 'sobjectName': 'Account',
            'elements': [{'richText': 'x'}, {'visibility': 'Name != null', 'field': {'name': 'Name', 'requred': True}}],
            'columns': [{'name': 'Name', 'opens': True}],
        }]})
        self.assertIn('"richtext"', one(errors, '"richText"'))
        one(errors, '"visibility"')
        self.assertIn('"required"', one(errors, '"requred"'))
        self.assertIn('"open"', one(errors, '"opens"'))

    def test_what_a_stored_record_cannot_hold(self):
        errors, _, _ = checked({'blueprints': [{'name': 'a', 'sobjectName': 'Case', 'filters': ['IsClosed = false'], 'createable': False}]})
        one(errors, 'cannot hold "filters"')
        one(errors, 'cannot hold "createable"')

    def test_an_entry_needs_a_name_and_an_object(self):
        errors, _, _ = checked({'blueprints': [{'name': 'a', 'structure': {'nodes': {}, 'edges': []}}, {'sobjectName': 'Account'}]})
        one(errors, 'needs an sobjectName')
        one(errors, 'needs a name')

    def test_elements(self):
        errors, warnings, _ = checked({'blueprints': [{
            'name': 'a', 'sobjectName': 'Account',
            'elements': [
                {'field': {'name': 'Name'}, 'heading': 'Both'},
                {'field': {'name': 'name'}},
                {'width': 13, 'field': {'name': 'Phone', 'updateable': False}},
            ],
        }]})
        one(errors, 'not field and heading')
        one(errors, 'name already has an element')
        one(warnings, 'width 13')
        one(warnings, 'updateable false')

    def test_the_length_of_each_field(self):
        columns = [{'name': f'Field_{n}__c', 'label': 'A long label for a column'} for n in range(60)]
        errors, _, _ = checked({'blueprints': [{'name': 'a', 'sobjectName': 'Account', 'columns': columns}]})
        self.assertEqual([], errors, 'the columns field takes 20,000 characters now, not 2,000')
        errors, _, _ = checked({'blueprints': [{'name': 'a', 'sobjectName': 'Account', 'columns': columns * 8,
                                                'label': 'L' * 256}]})
        one(errors, 'the field takes 20000')
        one(errors, 'label is longer than the 255 characters Label__c takes')

    def test_edges_and_references(self):
        errors, warnings, _ = checked({'blueprints': [
            {'name': 'accounts', 'sobjectName': 'Account', 'elements': [{'field': {'name': 'Name'}}]},
            {'name': 'x', 'sobjectName': 'Account', 'structure': {
                'start': 'nowhere',
                'startFilter': 'Id = {~account.Id}',
                'nodes': {
                    'account': 'accounts',
                    'contact': {'blueprint': {'name': 'accounts', 'elements': [{'field': {'name': 'Name'}}]}},
                    'lost': {'label': 'No blueprint'},
                },
                'edges': [
                    {'parent': 'account', 'child': 'ghost', 'field': 'AccountId'},
                    {'parent': 'account', 'child': 'contact', 'field': 'AccountId', 'filter': "AccountId = '{~account.Id}'"},
                    {'parent': 'account', 'child': 'contact', 'field': 'AccountId', 'filter': 'OwnerId = {~owner.Id} AND Id = {~account.Name}'},
                    {'parent': 'account', 'child': 'contact', 'field': 'AccountId', 'only': 'sideways', 'opens': 'nobody'},
                    {'parent': 'account', 'child': 'contact'},
                ],
            }},
        ]})
        one(errors, 'start names nowhere')
        one(errors, 'only in an edge\'s filter, not in startFilter')
        one(errors, 'node lost: a node needs a blueprint')
        one(errors, 'child ghost is not a node')
        one(errors, 'already quoted')
        one(errors, '{~owner.Id} names no node')
        one(errors, 'only .Id can be used')
        one(errors, 'only must be')
        one(errors, 'opens nobody')
        one(errors, 'has no field')
        one(errors, 'name already has an element in accounts')
        one(warnings, 'shows its parent twice')

    def test_the_nested_form(self):
        errors, _, entries = checked({'blueprints': [
            {'name': 'accounts', 'sobjectName': 'Account'},
            {'name': 'contacts', 'sobjectName': 'Contact'},
            {'name': 'x', 'sobjectName': 'Account', 'structure': {
                'name': 'accounts', 'related': [{'field': 'AccountId', 'blueprint': 'contacts', 'labell': 'People'}]}},
        ]})
        self.assertIn('"label"', one(errors, '"labell"'))
        edges = [e for e in entries if e['name'] == 'x'][0]['_edges']
        self.assertEqual([('blueprint:accounts', 'blueprint:contacts', 'AccountId')], [(e['parent'], e['child'], e['field']) for e in edges])

    def test_names_that_are_not_there_and_lookups_that_make_records(self):
        errors, warnings, _ = checked({'blueprints': [
            {'name': 'roles', 'sobjectName': 'OpportunityContactRole', 'elements': [
                {'field': {'name': 'ContactId', 'create': {'blueprint': 'contacts'}}},
                {'field': {'name': 'OpportunityId', 'pick': 'deals'}},
            ]},
            {'name': 'contacts', 'sobjectName': 'Contact'},
            {'name': 'a', 'sobjectName': 'Account', 'elements': [{'field': {'name': 'ParentId', 'create': {'blueprint': 'b'}}}]},
            {'name': 'b', 'sobjectName': 'Account', 'elements': [{'field': {'name': 'ParentId', 'create': {'blueprint': 'a'}}}]},
            {'name': 'managers', 'sobjectName': 'User', 'elements': [{'field': {'name': 'ManagerId', 'pick': 'managers'}}]},
        ]})
        one(warnings, 'pick names deals')
        self.assertIn('blueprint a:', one(errors, 'create names b, which has a create of its own'))
        one(errors, 'create names a, which has a create of its own')
        self.assertEqual(2, len(errors), errors)
        self.assertEqual(1, len(warnings), 'a blueprint may pick from itself: all of them deploy at once')
        _, warnings, _ = checked({'blueprints': [
            {'name': 'roles', 'sobjectName': 'OpportunityContactRole', 'elements': [{'field': {'name': 'OpportunityId', 'pick': 'deals'}}]},
        ]}, stored=['Deals'])
        self.assertEqual([], warnings, 'a blueprint the org has is not reported')

    def test_actions(self):
        errors, _, _ = checked({'blueprints': [{'name': 'x', 'sobjectName': 'Account', 'structure': {'nodes': {'account': {
            'blueprint': {'sobjectName': 'Account'},
            'actions': [
                {'label': 'Go', 'type': 'flow', 'name': 'Go'},
                {'label': 'Go', 'type': 'apex', 'name': 'Other'},
                {'label': 'Bad', 'type': 'lwc', 'name': 'x'},
                {'label': 'Inputs', 'type': 'apex', 'name': 'x', 'inputs': ['a'], 'confrim': 'Sure?'},
                {'label': 'Ruled', 'type': 'flow', 'name': 'x', 'showWhen': "Type = 'Customer'"},
                {'label': 'Misruled', 'type': 'flow', 'name': 'x', 'showWhen': {'Type': 'Customer'}},
            ]}}, 'edges': []}}]})
        one(errors, 'already called Go')
        one(errors, 'apex or flow')
        one(errors, 'inputs must be an object')
        one(errors, '"confrim"')
        one(errors, 'showWhen must be a filter')

    def test_interviews(self):
        nodes = {'team': 'teams', 'engagement': 'engagements', 'relation': 'relations', 'ticket': 'tickets'}
        onboard = {'label': 'Onboard', 'start': 'engagement', 'steps': [
            {'node': 'relation', 'under': 'engagement.AccountId', 'field': 'AccountId', 'least': 1},
            {'node': 'ticket', 'under': 'engagement.AccountId', 'choose': {'ContactId': 'relation.ContactId'}},
        ]}
        errors, warnings, _ = checked({'blueprints': [{'name': 'x', 'sobjectName': 'Account', 'structure': {
            'nodes': nodes, 'applications': {'onboard': onboard},
            'edges': [{'parent': 'team', 'child': 'engagement', 'field': 'Team__c', 'application': 'onboard'}]}}]})
        self.assertEqual([], [e for e in errors if 'application' in e], errors)
        self.assertEqual([], [w for w in warnings if 'application' in w], warnings)

        errors, warnings, _ = checked({'blueprints': [{'name': 'x', 'sobjectName': 'Account', 'structure': {
            'nodes': nodes,
            'applications': {
                'onboard': onboard,
                'wrong': {'start': 'engagement', 'steps': [
                    {'node': 'ticket', 'under': 'relation'},
                    {'node': 'relation', 'under': 'engagement', 'choose': {'ContactId': 'nobody.Id'}, 'least': -1, 'feild': 'X'},
                    {'node': 'engagement', 'under': 'engagement', 'field': 'ParentId'},
                    {'node': 'ticket', 'name': 'loose', 'under': 'engagement'},
                ]},
                'lost': {'start': 'nowhere'},
            },
            'edges': [
                {'parent': 'team', 'child': 'engagement', 'field': 'Team__c', 'application': 'wrong'},
                {'parent': 'engagement', 'child': 'ticket', 'field': 'X', 'application': 'onboard'},
                {'parent': 'team', 'child': 'engagement', 'field': 'Team__c', 'application': 'nothing', 'only': 'down'},
            ]}}]})
        one(errors, 'application wrong step 1: under must name a step declared before this one')
        one(errors, 'ContactId chooses from nobody.Id')
        one(errors, 'least must be a whole number')
        one(errors, '"feild"')
        one(errors, 'another step is called engagement already')
        one(errors, 'application lost: start must name a node')
        one(errors, 'offers the application wrong, which is not one')
        one(errors, "starts at engagement, not at the edge's child ticket")
        one(errors, 'offers the application nothing')
        one(warnings, 'step 4: has no field and chooses nothing')

    def test_an_edge_can_offer_an_interview_that_starts_at_what_it_opens(self):
        def found(application, **more):
            errors, _, _ = checked({'blueprints': [{'name': 'x', 'sobjectName': 'Account', 'structure': {
                'nodes': {'team': 'teams', 'served': 'served_rows', 'household': 'households'},
                'applications': {'onboard': {'start': 'household', 'steps': []}},
                'edges': [{'parent': 'team', 'child': 'served', 'field': 'Team__c', 'application': application, **more}]}}]})
            return [e for e in errors if 'application' in e]

        fill = {'Territory_Code__c': 'Code__c'}
        self.assertEqual([], found({'name': 'onboard', 'fill': fill}, opens='household'))
        self.assertEqual([], found({'name': 'onboard', 'fill': fill}, opens={'node': 'household', 'path': 'AccountId'}))
        one(found({'name': 'onboard', 'fill': fill}), 'not at the node the edge opens')
        one(found({'name': 'onboard', 'fill': {}}, opens='household'), 'fill must be an object')
        one(found({'name': 'onboard', 'fill': {'Territory_Code__c': 1}}, opens='household'), 'fill must be an object')
        one(found({'name': 'onboard'}, opens='household'), "not at the edge's child served")
        one(found({'fill': fill}, opens='household'), 'with no name')

    def test_applications_must_be_an_object(self):
        errors, _, _ = checked({'blueprints': [{'name': 'x', 'sobjectName': 'Account', 'structure': {
            'nodes': {'a': 'accounts'}, 'edges': [], 'applications': []}}]})
        one(errors, 'applications must be an object')


class NameTest(unittest.TestCase):
    """A blueprint's name is a custom metadata record's name (DeveloperName)."""

    def test_names_that_can_be_a_record_name(self):
        for name in ('a', 'sales_accounts', 'A1_b2', 'x' * 40):
            self.assertEqual([], reform_bundle.name_problems(name), name)

    def test_names_that_cannot(self):
        cases = {
            'x' * 41: 'at most 40',
            '1st_form': 'start with a letter',
            '_form': 'start with a letter',
            'sales-accounts': 'only letters, digits and underscores',
            'sales accounts': 'only letters, digits and underscores',
            'café': 'only letters, digits and underscores',
            'unif__forms': 'two underscores together',
            'forms_': 'end with an underscore',
        }
        for name, reason in cases.items():
            self.assertIn(reason, ' '.join(reform_bundle.name_problems(name)), name)

    def test_the_check_reports_a_bad_name_and_a_bad_reference(self):
        errors, _, _ = checked({'blueprints': [
            {'name': 'sales-accounts', 'sobjectName': 'Account'},
            {'name': 'roles', 'sobjectName': 'OpportunityContactRole', 'elements': [
                {'field': {'name': 'OpportunityId', 'pick': 'unif__deals'}}]},
            {'name': 'x', 'sobjectName': 'Account', 'structure': {'nodes': {'a': 'sales-accounts'}, 'edges': []}},
        ]})
        self.assertIn('DeveloperName', one(errors, '"sales-accounts" cannot be a blueprint\'s name'))
        one(errors, 'pick names unif__deals, which cannot be a blueprint\'s name: it may not have two underscores together')
        one(errors, 'structure names sales-accounts, which cannot be a blueprint\'s name')

    def test_two_names_that_differ_only_in_case(self):
        errors, _, _ = checked({'blueprints': [{'name': 'Forms', 'sobjectName': 'Account'}, {'name': 'forms', 'sobjectName': 'Account'}]})
        one(errors, 'another blueprint in the bundle has this name')


class PlaceholderTest(unittest.TestCase):
    def test_no_placeholder_is_filled(self):
        errors, _, _ = checked({'blueprints': [{'name': 'u', 'sobjectName': 'User', 'elements': [
            {'field': {'name': 'ProfileId', 'hidden': True, 'defaultValue': '{{profile:Standard User}}'}},
            {'field': {'name': 'TimeZoneSidKey', 'hidden': True, 'defaultValue': '{{org:TimeZoneSidKey}}'}},
            {'field': {'name': 'LocaleSidKey', 'hidden': True, 'defaultValue': '{{locale}}'}},
        ]}]})
        self.assertEqual(3, len(errors), errors)
        self.assertIn('"defaultValue": "Standard User"', one(errors, '{{profile:Standard User}}: metadata cannot hold an org\'s Ids'))
        one(errors, '{{org:TimeZoneSidKey}} cannot be stored as metadata')
        one(errors, '{{locale}} is stored as written')

    def test_a_record_named_instead_is_clean(self):
        errors, warnings, _ = checked({'blueprints': [{'name': 'u', 'sobjectName': 'User', 'elements': [
            {'field': {'name': 'ProfileId', 'hidden': True, 'defaultValue': 'Standard User'}},
            {'field': {'name': 'UserRoleId', 'hidden': True, 'fixedValue': 'CEO'}},
            {'field': {'name': 'ManagerId', 'defaultValue': 'Pat Example'}}]}]})
        self.assertEqual([], errors)
        self.assertEqual([], warnings, 'setup records are seen by the org\'s guard test')

    def test_a_stored_name_of_an_ordinary_record_is_warned_of(self):
        errors, warnings, _ = checked({'blueprints': [
            {'name': 'deals', 'sobjectName': 'Opportunity', 'elements': [
                {'field': {'name': 'AccountId', 'defaultValue': 'Acme'}},
                {'field': {'name': 'CampaignId', 'fixedValue': '701000000000001AAA'}},
                {'field': {'name': 'OwnerId', 'defaultValue': 'Sales queue'}},
                {'field': {'name': 'Partner__c', 'defaultValue': 'Globex'}},
                {'field': {'name': 'Distributor__c', 'lookupTo': 'Account', 'fixedValue': 'Initech'}},
                {'field': {'name': 'Approver__c', 'lookupTo': 'User', 'defaultValue': 'Pat Example'}},
                {'field': {'name': 'NextStep', 'defaultValue': 'Call them'}},
                {'field': {'name': 'Pricebook2Id', 'defaultValue': ' '}},
            ]},
            {'name': 'x', 'sobjectName': 'Account', 'structure': {'nodes': {'deal': {'blueprint': {
                'name': 'deals', 'parameters': [{'name': 'ContactId', 'defaultValue': 'Pat'}]}}}, 'edges': []}},
        ]})
        self.assertEqual([], errors)
        self.assertEqual(2, len(warnings), warnings)
        self.assertIn('the records AccountId points at', one(warnings, 'defaultValue "Acme" on AccountId is looked up by name'))
        self.assertIn('among Account records', one(warnings, 'fixedValue "Initech" on Distributor__c'))
        one(warnings, 'guard test sees no ordinary data')


class RecordsTest(Folder):
    """A list of records, as an export holds them, is read like a bundle."""

    def test_old_records_with_json_text(self):
        report = reform_bundle.Report()
        bundle = reform_bundle.from_records([
            {'Name': 'Cases', 'LastModifiedDate': '2026-12-01T10:00:00.000+0000', 'OwnerId': '005000000000001', 'unif__Api_Name__c': 'cases', 'unif__Sobject_Name__c': 'Case',
             'unif__Elements__c': json.dumps([{'field': {'name': 'Subject'}}]), 'unif__Filters__c': '["IsClosed = false"]'},
            {'Api_Name__c': 'x', 'Sobject_Name__c': 'Account', 'Columns__c': '[{"name": "Name"', 'Colour__c': 'red'},
        ], report)
        self.assertEqual({'name': 'cases', 'sobjectName': 'Case', 'elements': [{'field': {'name': 'Subject'}}]}, bundle['blueprints'][0])
        one(report.errors, 'cannot hold "filters"')
        one(report.errors, 'Columns__c is not valid JSON')
        self.assertIn('Blueprint__mdt', one(report.errors, 'Colour__c is not a field'))

    def test_metadata_records(self):
        report = reform_bundle.Report()
        bundle = reform_bundle.from_records([
            {'attributes': {'type': 'unif__Blueprint__mdt'}, 'Id': 'm00000000000001AAA', 'DeveloperName': 'cases',
             'MasterLabel': 'cases', 'Label': 'cases', 'NamespacePrefix': None, 'Language': 'en_US',
             'QualifiedApiName': 'cases', 'SystemModstamp': '2026-12-15T00:00:00.000+0000',
             'unif__Sobject_Name__c': 'Case', 'unif__Label__c': 'Support case',
             'unif__Columns__c': '[{"name":"CaseNumber"}]'},
            {'QualifiedApiName': 'unif__showcase', 'Sobject_Name__c': 'Account'},
            {'QualifiedApiName': 'unif__Blueprint.other', 'Sobject_Name__c': 'Account'},
        ], report)
        self.assertEqual([], report.errors, 'the record\'s own keys are not fields')
        self.assertEqual({'name': 'cases', 'sobjectName': 'Case', 'label': 'Support case', 'columns': [{'name': 'CaseNumber'}]},
                         bundle['blueprints'][0], 'MasterLabel is the record\'s label, not the label key')
        self.assertEqual(['cases', 'showcase', 'other'], [e['name'] for e in bundle['blueprints']])

    def test_sf_data_query_output_in_utf16(self):
        output = ' >   Warning: @salesforce/cli update available.\n' + json.dumps({'status': 0, 'result': {
            'totalSize': 1, 'done': True, 'records': [{'attributes': {}, 'DeveloperName': 'contacts', 'unif__Sobject_Name__c': 'Contact'}]}})
        path = self.write_bytes('stored.json', '﻿' + output, encoding='utf-16-le')
        report = reform_bundle.Report()
        self.assertEqual({'blueprints': [{'name': 'contacts', 'sobjectName': 'Contact'}]}, reform_bundle.load(path, report, 'stored'))
        self.assertEqual([], report.errors)

    def test_a_stored_file_says_what_the_org_holds(self):
        held = self.write('held.json', [{'DeveloperName': 'contacts', 'unif__Sobject_Name__c': 'Contact',
                                         'unif__Elements__c': json.dumps([{'field': {'name': 'Email'}}])}])
        bundle = self.write('bundle.json', {'blueprints': [{'name': 'x', 'sobjectName': 'Account', 'structure': {
            'nodes': {'contact': {'blueprint': {'name': 'contacts', 'elements': [{'field': {'name': 'Email'}}]}}}, 'edges': []}}]})
        report = reform_bundle.Report()
        stored = reform_bundle.load(held, report, 'stored')['blueprints']
        _, warnings, _ = checked(reform_bundle.load(bundle, report, 'bundle'), ['contacts'])
        self.assertEqual([], warnings)
        result, _ = reform_bundle.check_bundle(reform_bundle.load(bundle, report, 'bundle'), ['contacts'], stored)
        one(result.errors, 'email already has an element in contacts')

    def test_a_create_names_a_stored_blueprint_that_makes_records(self):
        held = self.write('held.json', [{'DeveloperName': 'people', 'Sobject_Name__c': 'Contact',
                                         'Elements__c': json.dumps([{'field': {'name': 'AccountId', 'create': {'blueprint': 'firms'}}}])}])
        bundle = self.write('bundle.json', {'blueprints': [{'name': 'roles', 'sobjectName': 'OpportunityContactRole',
                                                            'elements': [{'field': {'name': 'ContactId', 'create': {'blueprint': 'people'}}}]}]})
        code, printed, _ = run('check', bundle, '--stored-file', held)
        self.assertEqual(1, code)
        self.assertEqual(['ERROR blueprint roles: create names people, which has a create of its own: a record made from a lookup '
                          'cannot make another, so Reform refuses this lookup', '1 errors, 0 warnings; 1 blueprints: roles'],
                         printed.splitlines())


class FilesTest(Folder):
    """Each blueprint as a custom metadata file, as sf project retrieve writes one."""

    BUNDLE = {'blueprints': [
        {'name': 'cases', 'sobjectName': 'Case', 'label': 'Cases & <notes>', 'namingField': None, 'iconName': '',
         'elements': [{'richtext': 'A <b>"high"</b> case & more: {!Owner.Name}'}, {'field': {'name': 'Subject'}}],
         'columns': [{'name': 'CaseNumber', 'open': True}]},
        {'name': 'explorer', 'sobjectName': 'Account', 'structure': {'nodes': {'case': 'cases'}, 'edges': []}},
    ]}

    def files(self, namespace):
        bundle = self.write('bundle.json', self.BUNDLE)
        out = os.path.join(self.folder, 'force-app', 'main', 'default')
        code, printed, _ = run('files', bundle, '--out', out, '--namespace', namespace)
        self.assertEqual(0, code)
        folder = os.path.join(out, 'customMetadata')
        command = printed.splitlines()[-1]
        self.assertTrue(command.startswith('sf project deploy start --source-dir "'), command)
        self.assertEqual(sorted(os.path.join(folder, name) for name in os.listdir(folder)), sorted(re.findall(r'--source-dir "([^"]+)"', command)),
                         'the deploy command names each file written')
        return folder

    def values(self, path):
        root = ElementTree.parse(path).getroot()
        return root, {v.find(f'{METADATA}field').text: v.find(f'{METADATA}value').text for v in root.findall(f'{METADATA}values')}

    def test_where_unif_is_installed(self):
        folder = self.files('unif')
        self.assertEqual(['unif__Blueprint.cases.md-meta.xml', 'unif__Blueprint.explorer.md-meta.xml'], sorted(os.listdir(folder)))
        path = os.path.join(folder, 'unif__Blueprint.cases.md-meta.xml')
        root, values = self.values(path)
        self.assertEqual('cases', root.find(f'{METADATA}label').text, 'the label is the name')
        self.assertEqual('false', root.find(f'{METADATA}protected').text)
        self.assertEqual(['unif__Columns__c', 'unif__Elements__c', 'unif__Label__c', 'unif__Sobject_Name__c'], sorted(values),
                         'a key with no value is left out')
        self.assertEqual('Cases & <notes>', values['unif__Label__c'])
        self.assertEqual(self.BUNDLE['blueprints'][0]['elements'], json.loads(values['unif__Elements__c']))
        self.assertEqual('[{"name":"CaseNumber","open":true}]', values['unif__Columns__c'], 'compact JSON')

    def test_the_bytes(self):
        with open(os.path.join(self.files('unif'), 'unif__Blueprint.cases.md-meta.xml'), 'rb') as handle:
            data = handle.read()
        text = data.decode('utf-8')
        self.assertTrue(text.startswith('<?xml version="1.0" encoding="UTF-8"?>\n<CustomMetadata xmlns="http://soap.sforce.com/2006/04/metadata" '
                                        'xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema">\n'
                                        '    <label>cases</label>\n    <protected>false</protected>\n    <values>\n'
                                        '        <field>unif__Columns__c</field>\n'), 'no byte-order mark, and the layout retrieve writes')
        self.assertNotIn(b'\r', data)
        self.assertTrue(text.endswith('    </values>\n</CustomMetadata>\n'))
        self.assertIn('<value xsi:type="xsd:string">Cases &amp; &lt;notes&gt;</value>', text)
        self.assertIn('A &lt;b&gt;\\"high\\"&lt;/b&gt; case &amp; more', text, 'quotes are left as they are')

    def test_where_unify_is_source(self):
        folder = self.files('none')
        self.assertEqual(['Blueprint.cases.md-meta.xml', 'Blueprint.explorer.md-meta.xml'], sorted(os.listdir(folder)))
        _, values = self.values(os.path.join(folder, 'Blueprint.explorer.md-meta.xml'))
        self.assertEqual({'Sobject_Name__c': 'Account', 'Structure__c': '{"nodes":{"case":"cases"},"edges":[]}'}, values)

    def test_no_files_for_a_bundle_with_errors(self):
        bundle = self.write('broken.json', {'blueprints': [{'name': 'a-b', 'sobjectName': 'Account'}]})
        out = os.path.join(self.folder, 'out')
        self.assertEqual(1, run('files', bundle, '--out', out)[0])
        self.assertFalse(os.path.exists(out))

    def test_files_needs_a_folder(self):
        self.assertEqual(1, run('files', self.write('bundle.json', self.BUNDLE))[0])


class NavigatorCheckTest(unittest.TestCase):
    """What verify hands to ReformBlueprints.problemsOf."""

    def test_only_what_a_structure_adds_is_checked(self):
        checks = reform_bundle.navigator_checks({
            'start': 'account', 'startFilter': "Type = 'Customer'",
            'nodes': {
                'account': 'accounts',
                'contact': {'blueprint': 'contacts'},
                'case': {'blueprint': {'name': 'cases', 'parameters': [{'name': 'Priority', 'required': True}]}, 'label': 'Case'},
                'role': 'roles',
            },
            'edges': [
                {'parent': 'account', 'child': 'contact', 'field': 'AccountId'},
                {'parent': 'contact', 'child': 'case', 'field': 'ContactId', 'filter': 'AccountId = {~account.Id}'},
                {'parent': 'case', 'child': 'role', 'field': 'CasesId', 'opens': {'node': 'contact', 'path': 'ContactId'}},
                {'parent': 'account', 'child': 'case', 'field': 'AccountId', 'filter': 'IsClosed = false', 'only': 'up'},
            ],
        })
        by_where = {c['where']: c['definition'] for c in checks}
        self.assertEqual(['node case', 'start list', 'edge 2 (case under contact) list', 'edge 3 (role under case) list'], list(by_where))
        self.assertEqual({'name': 'cases', 'parameters': [{'name': 'Priority', 'required': True}]}, by_where['node case'])
        self.assertEqual({'name': 'accounts', 'filters': ["Type = 'Customer'"]}, by_where['start list'])
        self.assertEqual(["AccountId = '001000000000000AAA'"], by_where['edge 2 (case under contact) list']['filters'],
                         'filled in quoted, as the navigator fills it; only the identity of the node is kept')
        self.assertNotIn('parameters', by_where['edge 2 (case under contact) list'])
        self.assertEqual('Contact.Name', by_where['edge 3 (role under case) list']['columns'][0]['name'])

    def test_a_show_when_rule_is_checked_as_the_navigator_asks_it(self):
        checks = reform_bundle.navigator_checks({'nodes': {
            'deal': {'blueprint': 'deals', 'actions': [
                {'label': 'Close', 'type': 'flow', 'name': 'Close_Deal', 'showWhen': " IsClosed = false "},
                {'label': 'Copy', 'type': 'apex', 'namespace': 'unif', 'name': 'CloneAction'}]},
            'quote': {'blueprint': {'name': 'quotes', 'label': 'Quote'}, 'actions': [
                {'label': 'Send', 'type': 'flow', 'name': 'Send_Quote', 'showWhen': "Status = 'Draft'"}]},
        }, 'edges': []})
        by_where = {c['where']: c['definition'] for c in checks}
        self.assertEqual(['node quote', 'node deal action Close showWhen', 'node quote action Send showWhen'], list(by_where))
        self.assertEqual({'name': 'deals', 'filters': ['IsClosed = false']}, by_where['node deal action Close showWhen'])
        self.assertEqual({'name': 'quotes', 'filters': ["Status = 'Draft'"]}, by_where['node quote action Send showWhen'],
                         'only the identity of the node is kept, as for an edge')

    def test_a_quoted_reference_reaches_the_org_quoted_twice(self):
        checks = reform_bundle.navigator_checks({'nodes': {'a': 'accounts', 'c': 'contacts'}, 'edges': [
            {'parent': 'a', 'child': 'c', 'field': 'AccountId', 'filter': "AccountId = '{~a.Id}'"}]})
        self.assertEqual(["AccountId = ''001000000000000AAA''"], checks[0]['definition']['filters'])

    def test_name_column_for(self):
        self.assertEqual('Contact.Account.Name', reform_bundle.name_column_for('Contact.AccountId'))
        self.assertEqual('Primary_Owner__r.Name', reform_bundle.name_column_for('Primary_Owner__c'))
        self.assertEqual('Name', reform_bundle.name_column_for('Id'))

    def test_the_bundle_carries_the_checks_to_the_apex(self):
        _, _, entries = checked(example())
        checks = entries[-1]['_checks']
        self.assertIn('node closed_deal', [c['where'] for c in checks])
        self.assertEqual(3, len(checks), 'the closed_deal overlay and the two filtered deal lists')


def literal_of(text):
    """The text an Apex string expression ('...' + '...') holds."""
    literal = text.split('String bundleJson = ', 1)[1].split(';\n', 1)[0]
    pieces = re.findall(r"'((?:\\.|[^'\\])*)'", literal)
    decoded = ''.join(re.sub(r"\\(.)", lambda m: {'n': '\n', 't': '\t'}.get(m.group(1), m.group(1)), p) for p in pieces)
    return pieces, decoded


class VerifyTest(Folder):
    def apex(self, bundle, namespace='unif'):
        _, entries = reform_bundle.check_bundle(bundle, [])
        return reform_bundle.verify_apex(entries, namespace)

    def test_where_unif_is_installed(self):
        text = self.apex(example())
        self.assertIn("String ns = 'unif__';", text)
        self.assertIn("String table = ns + 'Blueprint__mdt';", text)
        self.assertIn('= unif.ReformBlueprints.problems();', text)
        self.assertIn('= unif.ReformBlueprints.problemsOf(sent);', text)
        self.assertNotIn('__PREFIX__', text)
        self.assertNotIn('__BLUEPRINTS__', text)

    def test_where_unify_is_source(self):
        text = self.apex(example(), 'none')
        self.assertIn("String ns = '';", text)
        self.assertIn('= ReformBlueprints.problems();', text)
        self.assertIn('= ReformBlueprints.problemsOf(sent);', text)
        self.assertNotIn('unif.', text)

    def test_it_stores_nothing(self):
        text = reform_bundle.APEX
        for word in (r'\binsert\b', r'\bupdate\b', r'\bupsert\b', r'\bdelete\b', 'rollback', 'Savepoint', 'Api_Name__c',
                     'Reform_Blueprint__c', 'blueprintType', 'newSObject'):
            self.assertIsNone(re.search(word, text, re.I), word)

    def test_it_compiles_at_an_older_api(self):
        self.assertNotIn('??', reform_bundle.APEX)
        self.assertNotIn('?.', reform_bundle.APEX)

    def test_the_bundle_survives_the_apex_string(self):
        bundle = {'blueprints': [
            {'name': 'cases', 'sobjectName': 'Case', 'elements': [{'field': {'name': f'F{n}__c', 'defaultValue': "o'clock " * 20}} for n in range(30)]},
            {'name': 'x', 'sobjectName': 'Case', 'structure': {'nodes': {'case': {'blueprint': {'name': 'cases', 'elements': [
                {'visible': "Priority = 'High' AND Subject LIKE '%\\\\%'", 'richtext': "It's done.\nNext line: café — {!Owner.Name}"},
            ] + [{'field': {'name': f'G{n}__c', 'defaultValue': "o'clock " * 20}} for n in range(10)]}}}, 'edges': []}},
        ]}
        pieces, decoded = literal_of(self.apex(bundle))
        self.assertGreater(len(pieces), 1, 'long text is written in pieces')
        self.assertNotIn('\n', ''.join(pieces), 'no raw line breaks inside an Apex string')
        carried = json.loads(decoded)['blueprints']
        self.assertEqual([{'name': 'cases'}, {'name': 'x', 'edges': [], 'checks': [
            {'where': 'node case', 'definition': bundle['blueprints'][1]['structure']['nodes']['case']['blueprint']}]}], carried,
            'only the names and what the navigator sends: the deployed files hold the rest')

    def test_out_writes_utf8(self):
        bundle = self.write('bundle.json', {'blueprints': [{'name': 'a', 'sobjectName': 'Account', 'label': 'Café'}]})
        out = os.path.join(self.folder, 'verify.apex')
        self.assertEqual(0, run('verify', bundle, '--out', out)[0])
        with open(out, 'rb') as handle:
            data = handle.read()
        self.assertTrue(data.startswith(b'// Checks Reform blueprints'), 'no byte-order mark')
        self.assertNotIn(b'\r', data)
        data.decode('utf-8')

    def test_the_example_fits_in_anonymous_apex(self):
        self.assertLess(len(self.apex(example())), reform_bundle.APEX_LIMIT)

    def test_no_apex_for_a_bundle_with_errors(self):
        self.assertEqual(1, run('verify', self.write('broken.json', {'blueprints': [{'name': 'a'}]}))[0])

    def test_the_old_command_says_where_it_went(self):
        self.assertEqual(2, run('apex', self.write('bundle.json', {'blueprints': []}), '--dry-run')[0])


class ReadTest(Folder):
    def output(self, *lines, success=True):
        logs = '\n'.join(f'12:00:00.1 (1)|USER_DEBUG|[{n}]|DEBUG|{line}' for n, line in enumerate(lines, 1))
        return ' >   Warning: @salesforce/cli update available.\n' + json.dumps({'status': 0, 'result': {
            'success': success, 'compiled': True, 'compileProblem': '', 'exceptionMessage': '', 'logs': logs}})

    DONE = ('REFORM DONE: 1 saved, 0 missing, 0 refused, 0 edge problems, '
            '1 navigator definitions checked, 0 with problems, 0 not checked, 0 other stored blueprints refused')

    def read(self, name, text, encoding='utf-8'):
        return reform_bundle.read_result(self.write_bytes(name, text, encoding))

    def test_all_well(self):
        lines, healthy = self.read('ok.json', self.output('REFORM CHECKING 1 blueprints, as stored in unif__Blueprint__mdt',
                                                          'REFORM SAVED a', 'REFORM SENT x node a: OK', self.DONE))
        self.assertTrue(healthy)
        self.assertEqual(4, len(lines))

    def test_nothing_read_is_not_all_well(self):
        lines, healthy = self.read('empty.json', self.output())
        self.assertFalse(healthy, 'a successful run with no REFORM lines proves nothing')
        self.assertIn('No REFORM DONE line', lines[-1])

    def test_the_done_line_counts_decide(self):
        for count in ('1 missing', '2 not checked', '1 other stored blueprints refused', '1 refused'):
            what = count.split(' ', 1)[1]
            done = re.sub(r'0 ' + re.escape(what) + r'\b', count, self.DONE, count=1)
            self.assertNotEqual(self.DONE, done)
            self.assertFalse(self.read('counts.json', self.output('REFORM SAVED a', done))[1], count)

    def test_powershell_utf16_and_a_problem(self):
        text = self.output('REFORM SAVED a', 'REFORM SENT x node a: stored element 2 of cases: Subject already has an element',
                           self.DONE.replace('0 with problems', '1 with problems'))
        lines, healthy = self.read('ps.json', '﻿' + text, encoding='utf-16-le')
        self.assertFalse(healthy)
        self.assertIn('already has an element', lines[1])

    def test_missing_refused_and_not_checked_fail(self):
        for line in ('REFORM MISSING a: the org holds no blueprint of its own by this name. Was its file deployed?',
                     'REFORM REFUSED a: Element 1: Account has no field named Nme',
                     'REFORM REFUSED other (stored, not in this bundle; the org\'s test of its blueprints fails on it too): x',
                     'REFORM NOT CHECKED x edge 1: no blueprint a is stored',
                     'REFORM EDGE x edge 1 (c under a, F): no',
                     'REFORM STOPPED: ReformBlueprints.problems() threw System.LimitException: too many'):
            self.assertFalse(self.read('bad.json', self.output(line, self.DONE))[1], line)

    def test_a_pipe_the_log_escaped_is_read_back(self):
        lines, healthy = self.read('pipe.json', self.output(
            'REFORM REFUSED a: Element 1: Contact has no field named X &#124; Element 2: no', self.DONE))
        self.assertFalse(healthy)
        self.assertEqual('REFORM REFUSED a: Element 1: Contact has no field named X | Element 2: no', lines[0])

    def test_a_compile_problem(self):
        lines, healthy = self.read('compile.json', json.dumps({'result': {'compiled': False, 'line': 12, 'compileProblem': 'Unexpected token'}}))
        self.assertFalse(healthy)
        self.assertIn('line 12', lines[0])
        self.assertEqual(1, len(lines))

    def test_a_compile_problem_with_the_class(self):
        lines, healthy = self.read('compile.json', json.dumps({'result': {
            'compiled': False, 'line': 60, 'compileProblem': 'Invalid type: unif.ReformBlueprints'}}))
        self.assertFalse(healthy)
        self.assertIn('--namespace none', lines[1])


if __name__ == '__main__':
    unittest.main()
