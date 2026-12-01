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
                {'label': 'Ruled', 'type': 'flow', 'name': 'x', 'showWhen': "Type = 'Customer'"},
                {'label': 'Misruled', 'type': 'flow', 'name': 'x', 'showWhen': {'Type': 'Customer'}},
            ]}}, 'edges': []}}]})
        one(errors, 'already called Go')
        one(errors, 'apex or flow')
        one(errors, 'inputs must be an object')
        one(errors, '"confrim"')
        one(errors, 'showWhen must be a filter')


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


class NavigatorCheckTest(unittest.TestCase):
    """What the dry run lays over the stored blueprints and has Reform's trigger check."""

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
        with open(os.path.join(HERE, '..', 'examples', 'sales.json'), encoding='utf-8') as handle:
            _, _, order = checked(json.load(handle))
        checks = order[-1]['_checks']
        self.assertIn('node closed_deal', [c['where'] for c in checks])
        self.assertEqual(3, len(checks), 'the closed_deal overlay and the two filtered deal lists')


class PlaceholderTest(unittest.TestCase):
    def test_only_profile_and_org_placeholders(self):
        errors, _, _ = checked({'blueprints': [{'name': 'u', 'sobjectName': 'User', 'elements': [
            {'field': {'name': 'ProfileId', 'hidden': True, 'defaultValue': '{{profile:Standard User}}'}},
            {'field': {'name': 'TimeZoneSidKey', 'hidden': True, 'defaultValue': '{{org:TimeZoneSidKey}}'}},
            {'field': {'name': 'LocaleSidKey', 'hidden': True, 'defaultValue': '{{locale}}'}},
        ]}]})
        self.assertEqual(1, len(errors), errors)
        one(errors, '{{locale}} is not a placeholder')

    def test_the_apex_fills_them_with_a_bound_query(self):
        _, order = reform_bundle.check_bundle({'blueprints': [{'name': 'u', 'sobjectName': 'User'}]}, [])
        text = reform_bundle.apex(order, True)
        self.assertIn('WHERE Name = :wantedValue', text, 'the profile name is bound, never written into the query')
        self.assertIn("Schema.SObjectType.Organization.fields.getMap().containsKey", text, 'an org field is checked before it is queried')


class ReadTest(unittest.TestCase):
    def write(self, name, data, encoding='utf-8'):
        path = os.path.join(HERE, name)
        with open(path, 'wb') as handle:
            handle.write(data.encode(encoding))
        self.addCleanup(os.remove, path)
        return path

    def output(self, *lines, success=True):
        logs = '\n'.join(f'12:00:00.1 (1)|USER_DEBUG|[{n}]|DEBUG|{line}' for n, line in enumerate(lines, 1))
        return ' >   Warning: @salesforce/cli update available.\n' + json.dumps({'status': 0, 'result': {
            'success': success, 'compiled': True, 'compileProblem': '', 'exceptionMessage': '', 'logs': logs}})

    DONE = ('REFORM DONE (dry run, rolled back): 1 saved, 0 refused, 0 edge problems, '
            '1 navigator definitions checked, 0 with problems, 0 not checked')

    def test_all_well(self):
        path = self.write('_ok.json', self.output('REFORM DRY RUN into Reform_Blueprint__c', 'REFORM SAVED a (new)', 'REFORM SENT x node a: OK', self.DONE))
        lines, healthy = reform_bundle.read_result(path)
        self.assertTrue(healthy)
        self.assertEqual(4, len(lines))

    def test_nothing_read_is_not_all_well(self):
        lines, healthy = reform_bundle.read_result(self.write('_empty.json', self.output()))
        self.assertFalse(healthy, 'a successful run with no REFORM lines proves nothing')
        self.assertIn('No REFORM DONE line', lines[-1])

    def test_the_done_line_counts_decide(self):
        done = self.DONE.replace('0 not checked', '2 not checked')
        self.assertFalse(reform_bundle.read_result(self.write('_counts.json', self.output('REFORM SAVED a (new)', done)))[1])

    def test_powershell_utf16_and_a_problem(self):
        text = self.output('REFORM SAVED a (new)', 'REFORM SENT x node a: stored element 2 of cases: Subject already has an element',
                           self.DONE.replace('0 with problems', '1 with problems'))
        path = self.write('_ps.json', '﻿' + text, encoding='utf-16-le')
        lines, healthy = reform_bundle.read_result(path)
        self.assertFalse(healthy)
        self.assertIn('already has an element', lines[1])

    def test_refused_and_not_checked_fail(self):
        for n, line in enumerate(('REFORM REFUSED a: no', 'REFORM NOT CHECKED x edge 1: no blueprint', 'REFORM EDGE x edge 1 (c under a, F): no')):
            path = self.write(f'_bad{n}.json', self.output(line))
            self.assertFalse(reform_bundle.read_result(path)[1], line)

    def test_a_compile_problem(self):
        path = self.write('_compile.json', json.dumps({'result': {'compiled': False, 'line': 12, 'compileProblem': 'Unexpected token'}}))
        lines, healthy = reform_bundle.read_result(path)
        self.assertFalse(healthy)
        self.assertIn('line 12', lines[0])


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
