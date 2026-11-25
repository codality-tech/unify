"""Tests for reform_bundle.py: python -m unittest test_reform_bundle (from this folder)."""
import json
import os
import re
import unittest

import reform_bundle

HERE = os.path.dirname(os.path.abspath(__file__))


def checked(bundle, stored=()):
    report, order = reform_bundle.check_bundle(bundle, list(stored))
    return report.errors, report.warnings, order


def one(errors, fragment):
    found = [e for e in errors if fragment in e]
    assert found, f'no line has "{fragment}" in:\n' + '\n'.join(errors)
    return found[0]


class CheckTest(unittest.TestCase):
    def test_the_example_is_clean_and_ordered(self):
        with open(os.path.join(HERE, '..', 'examples', 'sales.json'), encoding='utf-8') as handle:
            errors, warnings, order = checked(json.load(handle))
        self.assertEqual([], errors)
        self.assertEqual([], warnings)
        names = [e['name'] for e in order]
        self.assertLess(names.index('sales_contacts'), names.index('sales_contact_roles'), 'a create target first')
        self.assertEqual('sales_explorer', names[-1], 'a structure last')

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

    def test_the_columns_field_is_short(self):
        columns = [{'name': f'Field_{n}__c', 'label': 'A long label for a column'} for n in range(60)]
        errors, _, _ = checked({'blueprints': [{'name': 'a', 'sobjectName': 'Account', 'columns': columns}]})
        one(errors, 'the field takes 2000')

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
        errors, _, order = checked({'blueprints': [
            {'name': 'accounts', 'sobjectName': 'Account'},
            {'name': 'contacts', 'sobjectName': 'Contact'},
            {'name': 'x', 'sobjectName': 'Account', 'structure': {
                'name': 'accounts', 'related': [{'field': 'AccountId', 'blueprint': 'contacts', 'labell': 'People'}]}},
        ]})
        self.assertIn('"label"', one(errors, '"labell"'))
        edges = [e for e in order if e['name'] == 'x'][0]['_edges']
        self.assertEqual([('blueprint:accounts', 'blueprint:contacts', 'AccountId')], [(e['parent'], e['child'], e['field']) for e in edges])

    def test_order_and_names_that_are_not_there(self):
        errors, warnings, order = checked({'blueprints': [
            {'name': 'roles', 'sobjectName': 'OpportunityContactRole', 'elements': [
                {'field': {'name': 'ContactId', 'create': {'blueprint': 'contacts'}}},
                {'field': {'name': 'OpportunityId', 'pick': 'deals'}},
            ]},
            {'name': 'contacts', 'sobjectName': 'Contact'},
            {'name': 'a', 'sobjectName': 'Account', 'elements': [{'field': {'name': 'ParentId', 'create': {'blueprint': 'b'}}}]},
            {'name': 'b', 'sobjectName': 'Account', 'elements': [{'field': {'name': 'ParentId', 'create': {'blueprint': 'a'}}}]},
            {'name': 'managers', 'sobjectName': 'User', 'elements': [{'field': {'name': 'ManagerId', 'pick': 'managers'}}]},
        ], })
        names = [e['name'] for e in order]
        self.assertLess(names.index('contacts'), names.index('roles'))
        one(warnings, 'pick names deals')
        one(errors, 'blueprints that name each other')
        one(warnings, 'names itself')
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
            ]}}, 'edges': []}}]})
        one(errors, 'already called Go')
        one(errors, 'apex or flow')
        one(errors, 'inputs must be an object')
        one(errors, '"confrim"')


class RecordsTest(unittest.TestCase):
    """A list of records, as an export holds them, is read like a bundle."""

    def write(self, name, value):
        path = os.path.join(HERE, name)
        with open(path, 'w', encoding='utf-8') as handle:
            json.dump(value, handle)
        self.addCleanup(os.remove, path)
        return path

    def test_records_with_json_text(self):
        report = reform_bundle.Report()
        bundle = reform_bundle.from_records([
            {'Name': 'Cases', 'unif__Api_Name__c': 'cases', 'unif__Sobject_Name__c': 'Case',
             'unif__Elements__c': json.dumps([{'field': {'name': 'Subject'}}]), 'unif__Filters__c': '["IsClosed = false"]'},
            {'Api_Name__c': 'x', 'Sobject_Name__c': 'Account', 'Columns__c': '[{"name": "Name"', 'Colour__c': 'red'},
        ], report)
        self.assertEqual({'name': 'cases', 'sobjectName': 'Case', 'elements': [{'field': {'name': 'Subject'}}]}, bundle['blueprints'][0])
        one(report.errors, 'cannot hold "filters"')
        one(report.errors, 'Columns__c is not valid JSON')
        one(report.errors, 'Colour__c is not a field')

    def test_a_stored_file_says_what_the_org_holds(self):
        held = self.write('_held.json', [{'unif__Api_Name__c': 'contacts', 'unif__Sobject_Name__c': 'Contact',
                                           'unif__Elements__c': json.dumps([{'field': {'name': 'Email'}}])}])
        bundle = self.write('_bundle.json', {'blueprints': [{'name': 'x', 'sobjectName': 'Account', 'structure': {
            'nodes': {'contact': {'blueprint': {'name': 'contacts', 'elements': [{'field': {'name': 'Email'}}]}}}, 'edges': []}}]})
        report = reform_bundle.Report()
        stored = reform_bundle.load(held, report, 'stored')['blueprints']
        _, warnings, _ = checked(reform_bundle.load(bundle, report, 'bundle'), ['contacts'])
        self.assertEqual([], warnings)
        result, _ = reform_bundle.check_bundle(reform_bundle.load(bundle, report, 'bundle'), ['contacts'], stored)
        one(result.errors, 'email already has an element in contacts')

    def test_out_writes_utf8(self):
        bundle = self.write('_out_bundle.json', {'blueprints': [{'name': 'a', 'sobjectName': 'Account', 'label': 'Café'}]})
        out = os.path.join(HERE, '_out.apex')
        self.addCleanup(lambda: os.path.exists(out) and os.remove(out))
        self.assertEqual(0, reform_bundle.main(['apex', bundle, '--out', out]))
        with open(out, 'rb') as handle:
            text = handle.read()
        self.assertTrue(text.startswith(b'// Stores Reform blueprints'), 'no byte-order mark')
        text.decode('utf-8')


class ApexTest(unittest.TestCase):
    def test_the_bundle_survives_the_apex_string(self):
        bundle = {'blueprints': [{'name': 'a', 'sobjectName': 'Case', 'elements': [
            {'visible': "Priority = 'High' AND Subject LIKE '%\\\\%'", 'richtext': "It's done.\nNext line: café — {!Owner.Name}"},
        ] + [{'field': {'name': f'F{n}__c', 'defaultValue': "o'clock " * 20}} for n in range(30)]}]}
        _, order = reform_bundle.check_bundle(bundle, [])
        text = reform_bundle.apex(order, True)
        self.assertIn('Boolean dryRun = true;', text)
        literal = text.split('String bundleJson = ', 1)[1].split(';\n', 1)[0]
        pieces = re.findall(r"'((?:\\.|[^'\\])*)'", literal)
        self.assertGreater(len(pieces), 1, 'long text is written in pieces')
        decoded = ''.join(re.sub(r"\\(.)", lambda m: {'n': '\n', 't': '\t'}.get(m.group(1), m.group(1)), p) for p in pieces)
        self.assertEqual(bundle['blueprints'], json.loads(decoded)['blueprints'])
        self.assertNotIn('\n', ''.join(pieces), 'no raw line breaks inside an Apex string')

    def test_no_apex_for_a_bundle_with_errors(self):
        path = os.path.join(HERE, '_broken.json')
        with open(path, 'w', encoding='utf-8') as handle:
            json.dump({'blueprints': [{'name': 'a'}]}, handle)
        try:
            self.assertEqual(1, reform_bundle.main(['apex', path]))
        finally:
            os.remove(path)


if __name__ == '__main__':
    unittest.main()
