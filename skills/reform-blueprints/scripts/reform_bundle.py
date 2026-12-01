"""
Checks a bundle of Reform blueprints offline, and writes the anonymous Apex that stores it.

  python reform_bundle.py check bundle.json [--stored name1,name2] [--stored-file stored.json]
  python reform_bundle.py apex bundle.json [--dry-run] [--stored-file stored.json] --out store.apex
  sf apex run --file store.apex --json > result.json      (contacts the org: ask first)
  python reform_bundle.py read result.json

A bundle is {"blueprints": [...]}: each entry becomes one Reform_Blueprint__c record (see SKILL.md).
A list of records keyed by field API name (unif__Api_Name__c, unif__Elements__c as JSON text...), as
an export holds them, is read as well. --stored-file names an export of what the org already holds.
Write the Apex with --out: PowerShell's > writes UTF-16, which sf cannot read.

The check covers what the org does not: unknown keys (Reform ignores them), keys a stored record
cannot hold, a structure's edges, opens and {~alias} references, placeholders, and the order of
saving. Fields, rules and paths are the org's to check. The Apex:
- fills {{profile:Name}} (that profile's Id) and {{org:Field}} (a field of Organization), and
  refuses a blueprint with one it cannot fill;
- saves each blueprint through Reform's own trigger, which refuses one with a mistake and says why;
- checks each edge against the org's schema;
- lays what the navigator will send (a node's own definition, an edge's filter or opens path, the
  start filter) over what the org holds, as ReformDefinition.over and ReformPlan.applyParameters
  do, and saves it as a throwaway blueprint so that the trigger checks it, then rolls it back.

The Apex looks up whether the org has Unify installed (unif__ names) or as source (no namespace),
and its first line says which. Both have been run: Unify's scratch org, and an org with Unify
0.3.0-5 installed. A key present in an entry is written, a key set to null clears its field, and a
key left out keeps what is stored. With --dry-run it rolls everything back at the end. `read`
prints the REFORM lines of `sf apex run --json` output and exits 1 when anything failed.
"""
import argparse
import difflib
import json
import re
import sys

STORED = {
    'name': 'Api_Name__c',
    'sobjectName': 'Sobject_Name__c',
    'label': 'Label__c',
    'pluralLabel': 'Label_Plural__c',
    'recordTypeDeveloperName': 'Record_Type_Developer_Name__c',
    'namingField': 'Naming_Field__c',
    'iconName': 'Icon_Name__c',
    'elements': 'Elements__c',
    'columns': 'Columns__c',
    'structure': 'Structure__c',
}
# The longest JSON each long text field takes.
LIMITS = {'elements': 20000, 'columns': 2000, 'structure': 131072}
SENT_ONLY = {'filters', 'parameters', 'createable', 'updateable', 'deleteable'}
DEFINITION = (set(STORED) - {'structure'}) | SENT_ONLY
ELEMENT = {'width', 'visible', 'field', 'heading', 'richtext'}
FIELD = {'name', 'label', 'required', 'hidden', 'defaultValue', 'fixedValue', 'createable', 'updateable', 'lookupTo', 'create', 'pick'}
CREATE = {'blueprint', 'fill'}
PICK = {'blueprint'}
CONTENT = {'content'}
COLUMN = {'name', 'label', 'open'}
FLAT = {'start', 'startFilter', 'nodes', 'edges'}
NODE = {'blueprint', 'label', 'actions'}
EDGE = {'parent', 'child', 'field', 'label', 'labelUp', 'opens', 'only', 'filter', 'createable', 'updateable', 'deleteable'}
OPENS = {'node', 'path'}
ACTION = {'label', 'type', 'name', 'namespace', 'recordInput', 'inputs', 'openOutput', 'confirm', 'showWhen'}
NESTED = DEFINITION | {'related', 'lookups', 'alias', 'startFilter'}
RELATION = (EDGE - {'parent', 'child'}) | {'blueprint'}

REFERENCE = re.compile(r'\{~\s*([A-Za-z0-9_-]+)((?:\.[A-Za-z0-9_]+)*)\s*\}')
QUOTED_REFERENCE = re.compile(r"'\s*\{~[^}]*\}\s*'")


class Report:
    def __init__(self):
        self.errors = []
        self.warnings = []

    def error(self, where, message):
        self.errors.append(f'ERROR {where}: {message}')

    def warn(self, where, message):
        self.warnings.append(f'WARN  {where}: {message}')


def keys_known(report, where, value, known, what):
    """Reports each key Reform would ignore, with the known key it most looks like."""
    if not isinstance(value, dict):
        report.error(where, f'{what} must be a JSON object')
        return False
    lowered = {k.lower(): k for k in known}
    for key in value:
        if key in known:
            continue
        near = lowered.get(key.lower()) or next(iter(difflib.get_close_matches(key, sorted(known), n=1)), None)
        hint = f' (did you mean "{near}"?)' if near else ''
        report.error(where, f'Reform ignores the key "{key}" in {what}{hint}')
    return True


def as_list(report, where, value, what):
    if value is None:
        return []
    if not isinstance(value, list):
        report.error(where, f'{what} must be a JSON list')
        return []
    return value


def blueprint_name(spec):
    """The stored blueprint a create or pick names, written as "name" or {"blueprint": "name"}."""
    if isinstance(spec, str):
        return spec.strip() or None
    if isinstance(spec, dict) and isinstance(spec.get('blueprint'), str):
        return spec['blueprint'].strip() or None
    return None


def check_field(report, where, spec, named):
    if not keys_known(report, where, spec, FIELD, 'a field'):
        return None
    name = spec.get('name')
    if not isinstance(name, str) or not name.strip():
        report.error(where, 'a field needs a name')
        name = None
    if 'create' in spec:
        keys_known(report, f'{where} create', spec['create'], CREATE, 'create')
        target = blueprint_name(spec['create'])
        if target:
            named.append(('create', target))
        else:
            report.error(where, 'create needs { "blueprint": "<stored blueprint>" }')
    if 'pick' in spec:
        if isinstance(spec['pick'], dict):
            keys_known(report, f'{where} pick', spec['pick'], PICK, 'pick')
        target = blueprint_name(spec['pick'])
        if target:
            named.append(('pick', target))
        else:
            report.error(where, 'pick needs the name of a stored blueprint')
    if spec.get('updateable') is False:
        report.warn(where, f'updateable false keeps {name} off the form of an existing record: it is not drawn read-only')
    return name


def check_definition(report, where, definition, named, stored_entry):
    """
    A blueprint's keys, as stored (stored_entry) or as sent: laid over a stored one or whole. Returns
    the fields its elements name, in lower case.
    """
    known = set(STORED) if stored_entry else DEFINITION
    keys_known(report, where, definition, known | (SENT_ONLY if stored_entry else set()), 'a blueprint')
    if stored_entry:
        for key in sorted(SENT_ONLY & set(definition)):
            report.error(where, f'a stored blueprint cannot hold "{key}": lay it over in a structure node '
                                f'({{ "blueprint": {{ "name": "{definition.get("name")}", "{key}": ... }} }}) or on an edge')
    fields = []
    for at, element in enumerate(as_list(report, where, definition.get('elements'), 'elements'), 1):
        here = f'{where} element {at}'
        if not keys_known(report, here, element, ELEMENT, 'an element'):
            continue
        kinds = [k for k in ('field', 'heading', 'richtext') if element.get(k) is not None]
        if len(kinds) > 1:
            report.error(here, f'an element holds one of field, heading or richtext, not {" and ".join(kinds)}')
        width = element.get('width')
        if width is not None and not (isinstance(width, int) and not isinstance(width, bool) and 1 <= width <= 12):
            report.warn(here, f'width {width!r} is not a whole number from 1 to 12, so the element is full width')
        for kind in ('heading', 'richtext'):
            if isinstance(element.get(kind), dict):
                keys_known(report, f'{here} {kind}', element[kind], CONTENT, kind)
        if element.get('field') is not None:
            name = check_field(report, here, element.get('field'), named)
            if name:
                if name.lower() in fields:
                    report.error(here, f'{name} already has an element')
                fields.append(name.lower())
        if isinstance(element.get('visible'), str):
            no_alias(report, here, element['visible'], 'visible')
    for at, spec in enumerate(as_list(report, where, definition.get('parameters'), 'parameters'), 1):
        check_field(report, f'{where} parameter {at}', spec, named)
    for at, column in enumerate(as_list(report, where, definition.get('columns'), 'columns'), 1):
        here = f'{where} column {at}'
        if keys_known(report, here, column, COLUMN, 'a column') and not isinstance(column.get('name'), str):
            report.error(here, 'a column needs a name: a field path such as Account.Name')
    for at, rule in enumerate(as_list(report, where, definition.get('filters'), 'filters'), 1):
        if isinstance(rule, str):
            no_alias(report, f'{where} filter {at}', rule, 'a blueprint filter')
        else:
            report.error(f'{where} filter {at}', 'a filter is a rule written as text')
    return fields


def no_alias(report, where, rule, what):
    if REFERENCE.search(rule):
        report.error(where, f'{{~alias.Id}} is filled in only in an edge\'s filter, not in {what}')


def check_structure(report, where, structure, stored_fields):
    """
    A navigator's structure, flat (nodes and edges) or nested. Returns the edges for the org's
    schema check: [{index, parent, child, field, opensPath}] with each end as 'object:X' or
    'blueprint:x', and the stored blueprints the structure names.
    """
    named = []
    if not isinstance(structure, dict):
        report.error(where, 'a structure is a JSON object: nodes and edges, or a blueprint with related and lookups')
        return [], named
    if 'nodes' not in structure:
        flat = flatten(report, where, structure)
    else:
        keys_known(report, where, structure, FLAT, 'a structure')
        flat = structure
    nodes = {}
    written = flat.get('nodes')
    if not isinstance(written, dict):
        report.error(where, 'nodes must be an object, each key a node')
        written = {}
    for alias, node in written.items():
        here = f'{where} node {alias}'
        blueprint = node if isinstance(node, str) else (node.get('blueprint') if isinstance(node, dict) else None)
        if isinstance(node, dict):
            keys_known(report, here, node, NODE, 'a node')
            check_actions(report, here, node.get('actions'))
        if isinstance(blueprint, str) and blueprint.strip():
            nodes[alias] = 'blueprint:' + blueprint.strip()
            named.append(blueprint.strip())
        elif isinstance(blueprint, dict):
            inline = []
            fields = check_definition(report, here, blueprint, inline, stored_entry=False)
            named.extend(target for _, target in inline)
            base = blueprint.get('name') if isinstance(blueprint.get('name'), str) else None
            if blueprint.get('sobjectName'):
                nodes[alias] = 'object:' + str(blueprint['sobjectName'])
                if blueprint.get('elements') or blueprint.get('columns'):
                    report.warn(here, 'an inline blueprint is checked only when the navigator draws it: '
                                      'store it, so that saving checks its fields')
            elif base:
                nodes[alias] = 'blueprint:' + base
                named.append(base)
                for field in fields:
                    if field in stored_fields.get(base.lower(), []):
                        report.error(here, f'{field} already has an element in {base}: send it in parameters to adjust that element')
            else:
                report.error(here, 'the blueprint needs a name (a stored blueprint) or an sobjectName')
        else:
            report.error(here, 'a node needs a blueprint: a stored blueprint\'s name, or a definition')
    start = flat.get('start')
    if start is not None and start not in nodes:
        report.error(where, f'start names {start}, which is not a node')
    if isinstance(flat.get('startFilter'), str):
        no_alias(report, where, flat['startFilter'], 'startFilter')

    edges = []
    seen = {}
    for at, edge in enumerate(as_list(report, where, flat.get('edges'), 'edges'), 1):
        here = f'{where} edge {at}'
        if not keys_known(report, here, edge, EDGE, 'an edge'):
            continue
        broken = False
        for end in ('parent', 'child'):
            if not edge.get(end):
                report.error(here, f'has no {end}')
                broken = True
            elif edge[end] not in nodes:
                report.error(here, f'{end} {edge[end]} is not a node')
                broken = True
        if not isinstance(edge.get('field'), str) or not edge['field'].strip():
            report.error(here, 'has no field: the lookup on the child that points at the parent')
            broken = True
        opens = edge.get('opens')
        opens = {'node': opens} if isinstance(opens, str) else opens
        if opens is not None:
            if keys_known(report, f'{here} opens', opens, OPENS, 'opens') and opens.get('node') not in nodes:
                report.error(here, f'opens {opens.get("node")}, which is not a node')
        if edge.get('only') not in (None, 'up', 'down'):
            report.error(here, 'only must be "up" or "down"')
        rule = edge.get('filter')
        if rule is not None:
            if not isinstance(rule, str):
                report.error(here, 'filter is a rule written as text')
            else:
                if QUOTED_REFERENCE.search(rule):
                    report.error(here, '{~alias.Id} is filled in already quoted: take away the quotes around it')
                for alias, path in REFERENCE.findall(rule):
                    if alias not in nodes:
                        report.error(here, f'{{~{alias}{path}}} names no node')
                    if path not in ('', '.Id', '.rec.Id'):
                        report.error(here, f'{{~{alias}{path}}}: only .Id can be used')
        if broken:
            continue
        key = (edge['parent'], edge['child'], edge['field'].lower())
        if edge.get('only') != 'down':
            if key in seen:
                report.warn(here, f'edge {seen[key]} joins the same nodes on the same field: the child shows its parent twice. '
                                  'Give the kinds nodes of their own, or mark all but one "only": "down"')
            seen.setdefault(key, at)
        edges.append({
            'index': at,
            'parentAlias': edge['parent'],
            'childAlias': edge['child'],
            'parent': nodes[edge['parent']],
            'child': nodes[edge['child']],
            'field': edge['field'].strip(),
            'opensPath': opens.get('path') if isinstance(opens, dict) else None,
        })
    return edges, named


def flatten(report, where, root):
    """The nested form as nodes and edges, as the navigator reads it."""
    nodes, edges, made = {}, [], [0]

    def alias_of(blueprint):
        if isinstance(blueprint, str):
            return blueprint.strip()
        if blueprint.get('alias'):
            return str(blueprint['alias'])
        if blueprint.get('name'):
            return str(blueprint['name'])
        made[0] += 1
        return f'node{made[0]}'

    def visit(blueprint, depth):
        if not isinstance(blueprint, (str, dict)):
            report.error(where, 'a blueprint in the nested form must be a name or an object')
            return None
        alias = alias_of(blueprint)
        if alias in nodes:
            return alias
        if isinstance(blueprint, str):
            nodes[alias] = blueprint
            return alias
        keys_known(report, f'{where} {alias}', blueprint, NESTED, 'a nested blueprint')
        nodes[alias] = {'blueprint': {k: v for k, v in blueprint.items() if k not in ('related', 'lookups', 'alias', 'startFilter')}}
        if depth > 50:
            report.error(where, f'the structure is deeper than 50 at {alias}')
            return alias
        for side, place in (('related', 'child'), ('lookups', 'parent')):
            for at, relation in enumerate(as_list(report, f'{where} {alias}', blueprint.get(side), side), 1):
                if not isinstance(relation, dict) or not relation.get('blueprint'):
                    report.error(where, f'{side} {at} of {alias} has no blueprint')
                    continue
                keys_known(report, f'{where} {alias} {side} {at}', relation, RELATION, 'a relation')
                other = visit(relation['blueprint'], depth + 1)
                if other is None:
                    continue
                edge = {k: v for k, v in relation.items() if k != 'blueprint'}
                edge['parent'] = alias if place == 'child' else other
                edge['child'] = other if place == 'child' else alias
                edges.append(edge)
        return alias

    start = visit(root, 0)
    flat = {'start': start, 'nodes': nodes, 'edges': edges}
    if root.get('startFilter'):
        flat['startFilter'] = root['startFilter']
    return flat


def check_actions(report, where, actions):
    if actions is None:
        return
    if not isinstance(actions, list):
        report.error(where, 'actions must be a list')
        return
    labels = set()
    for at, action in enumerate(actions, 1):
        here = f'{where} action {at}'
        if not keys_known(report, here, action, ACTION, 'an action'):
            continue
        label = action.get('label')
        if not isinstance(label, str) or not label.strip():
            report.error(here, 'has no label')
        elif label in labels:
            report.error(here, f'another action is already called {label}')
        labels.add(label)
        if str(action.get('type')).lower() not in ('apex', 'flow') or not isinstance(action.get('name'), str):
            report.error(here, 'needs a type, apex or flow, and a name')
        if action.get('inputs') is not None and not isinstance(action['inputs'], dict):
            report.error(here, 'inputs must be an object: { "input": value }')
        if action.get('showWhen') is not None and (not isinstance(action['showWhen'], str) or not action['showWhen'].strip()):
            report.error(here, "showWhen must be a filter, such as Status__c = 'Draft'")


def from_records(records, report, where='records'):
    """
    Blueprint records, as an export or a query holds them (keyed by field API name, with or without
    unif__, JSON fields as text or as JSON), turned into a bundle.
    """
    by_field = {field.lower(): key for key, field in STORED.items()}
    sent_only = {'filters__c': 'filters', 'parameters__c': 'parameters', 'createable__c': 'createable',
                 'updateable__c': 'updateable', 'deleteable__c': 'deleteable'}
    entries = []
    for at, record in enumerate(records, 1):
        if not isinstance(record, dict):
            report.error(f'{where} {at}', 'a record must be a JSON object keyed by field API name')
            continue
        name = record.get('unif__Api_Name__c', record.get('Api_Name__c'))
        here = f'{where} {name or at}'
        entry = {}
        for field, value in record.items():
            bare = field[6:] if field.lower().startswith('unif__') else field
            if bare.lower() in ('id', 'name', 'attributes'):
                continue
            key = by_field.get(bare.lower())
            if key is None:
                lost = sent_only.get(bare.lower())
                if lost:
                    report.error(here, f'{field} is not a field of Reform_Blueprint__c: a stored blueprint cannot hold "{lost}". '
                                       'Lay it over in a structure node, or narrow the table with a fixedValue on a field element')
                else:
                    report.error(here, f'{field} is not a field of Reform_Blueprint__c')
                continue
            if key in LIMITS and isinstance(value, str):
                try:
                    value = json.loads(value) if value.strip() else None
                except json.JSONDecodeError as malformed:
                    report.error(here, f'{field} is not valid JSON: {malformed}')
                    continue
            entry[key] = value
        entries.append(entry)
    return {'blueprints': entries}


def load(path, report, where):
    """A bundle ({"blueprints": [...]}) or a list of records, from a file."""
    with open(path, encoding='utf-8') as handle:
        try:
            data = json.load(handle)
        except json.JSONDecodeError as malformed:
            report.error(where, f'not valid JSON: {malformed}')
            return None
    return from_records(data, report, where) if isinstance(data, list) else data


def check_bundle(bundle, stored, stored_entries=(), report=None):
    """
    The report, and the entries in the order to save them, each with its edges for the org. `stored`
    names blueprints the org already has; `stored_entries` are their definitions, when known.
    """
    report = report or Report()
    if not isinstance(bundle, dict) or not isinstance(bundle.get('blueprints'), list):
        report.error('bundle', 'a bundle is { "blueprints": [ ... ] }')
        return report, []
    keys_known(report, 'bundle', bundle, {'blueprints'}, 'the bundle')
    entries, by_name = [], {}
    for at, entry in enumerate(bundle['blueprints'], 1):
        name = entry.get('name') if isinstance(entry, dict) else None
        where = f'blueprint {name or at}'
        if not isinstance(entry, dict):
            report.error(where, 'must be a JSON object')
            continue
        if not isinstance(name, str) or not name.strip():
            report.error(where, 'needs a name: its API name')
            continue
        if name.lower() in by_name:
            report.error(where, 'another blueprint in the bundle has this name')
            continue
        if not isinstance(entry.get('sobjectName'), str) or not entry['sobjectName'].strip():
            report.error(where, 'needs an sobjectName, even when it only holds a structure')
        by_name[name.lower()] = entry
        entries.append(entry)

    stored_fields, needs, edges_of = {}, {}, {}
    for entry in stored_entries:
        if isinstance(entry, dict) and isinstance(entry.get('name'), str) and entry['name'].lower() not in by_name:
            stored_fields[entry['name'].lower()] = check_definition(Report(), 'stored', entry, [], stored_entry=True)
    for entry in entries:
        named = []
        where = f'blueprint {entry["name"]}'
        stored_fields[entry['name'].lower()] = check_definition(report, where, entry, named, stored_entry=True)
        needs[entry['name'].lower()] = named
        for key, limit in LIMITS.items():
            if entry.get(key) is not None:
                size = len(json.dumps(entry[key], separators=(',', ':'), ensure_ascii=False))
                if size > limit:
                    report.error(where, f'{key} is {size} characters as compact JSON, and the field takes {limit}')
    for entry in entries:
        if entry.get('structure') is not None:
            where = f'blueprint {entry["name"]} structure'
            edges, named = check_structure(report, where, entry['structure'], stored_fields)
            edges_of[entry['name'].lower()] = edges
            needs[entry['name'].lower()] += [('structure', n) for n in named]

    known = set(by_name) | {s.lower() for s in stored}
    for name, named in needs.items():
        for how, target in named:
            if target.lower() not in known:
                report.warn(f'blueprint {by_name[name]["name"]}', f'{how} names {target}, which is not in the bundle: '
                                                                  'it must be stored already (say so with --stored or --stored-file)')
    for entry in entries:
        check_placeholders(report, f'blueprint {entry["name"]}', entry)
    order = save_order(report, entries, needs, by_name)
    for entry in order:
        entry_edges = edges_of.get(entry['name'].lower())
        if entry_edges is not None:
            entry['_edges'] = entry_edges
            entry['_checks'] = navigator_checks(entry['structure'])
    return report, order


FAKE_ID = '001000000000000AAA'  # a well-formed Id, for a rule that only has to read


def filled(rule):
    """An edge's filter as the navigator fills it (reformNavigator's fill): {~x.Id} becomes a quoted Id."""
    missing = []

    def one(match):
        if match.group(2) in ('', '.Id', '.rec.Id'):
            return f"'{FAKE_ID}'"
        missing.append(match.group(0))
        return match.group(0)
    text = REFERENCE.sub(one, rule)
    return None if missing else text


def name_column_for(path):
    """The column an opens path adds (reformNavigator's nameColumnFor): ContactId gives Contact.Name."""
    steps = path.split('.')
    last = steps.pop()
    if re.search(r'__c$', last, re.I):
        steps.append(re.sub(r'__c$', '__r', last, flags=re.I))
    elif last.endswith('Id') and len(last) > 2:
        steps.append(last[:-2])
    elif last != 'Id':
        steps.append(last)
    steps.append('Name')
    return '.'.join(steps)


def navigator_checks(structure):
    """
    The definitions the navigator sends where a structure adds to a stored blueprint: a node's own
    definition, an edge's list with a filter or an opens path, the start list with its filter, and
    the record read with an action's showWhen rule. The Apex lays each over what the org holds and
    saves it as a throwaway, so that Reform's trigger checks it.
    """
    if not isinstance(structure, dict):
        return []
    flat = structure if 'nodes' in structure else flatten(Report(), 'structure', structure)
    nodes, inline = {}, set()
    ruled = []
    for alias, node in (flat.get('nodes') or {}).items():
        blueprint = node if isinstance(node, str) else (node.get('blueprint') if isinstance(node, dict) else None)
        if isinstance(blueprint, str) and blueprint.strip():
            nodes[alias] = {'name': blueprint.strip()}
        elif isinstance(blueprint, dict):
            nodes[alias] = {k: v for k, v in blueprint.items() if k not in ('related', 'lookups', 'alias')}
            inline.add(alias)
        actions = node.get('actions') if isinstance(node, dict) else None
        for action in actions if isinstance(actions, list) else []:
            if alias in nodes and isinstance(action, dict) and isinstance(action.get('showWhen'), str) and action['showWhen'].strip():
                ruled.append((alias, action.get('label'), action['showWhen'].strip()))
    identity = ('name', 'sobjectName', 'recordTypeDeveloperName', 'namingField')

    def bare(alias):
        return {k: nodes[alias][k] for k in identity if k in nodes[alias]}

    checks = [{'where': f'node {alias}', 'definition': nodes[alias]} for alias in nodes if alias in inline]
    start = flat.get('start') or next(iter(nodes), None)
    if isinstance(flat.get('startFilter'), str) and start in nodes:
        checks.append({'where': 'start list', 'definition': dict(bare(start), filters=[flat['startFilter']])})
    for alias, label, rule in ruled:
        checks.append({'where': f'node {alias} action {label} showWhen', 'definition': dict(bare(alias), filters=[rule])})
    for at, edge in enumerate(flat.get('edges') or [], 1):
        if not isinstance(edge, dict) or edge.get('parent') not in nodes or edge.get('child') not in nodes or edge.get('only') == 'up':
            continue
        opens = {'node': edge['opens']} if isinstance(edge.get('opens'), str) else edge.get('opens')
        path = opens.get('path') if isinstance(opens, dict) and isinstance(opens.get('path'), str) else None
        rule = filled(edge['filter']) if isinstance(edge.get('filter'), str) else None
        if rule is None and path is None:
            continue
        definition = bare(edge['child'])
        if rule is not None:
            definition['filters'] = [rule]
        check = {'where': f'edge {at} ({edge["child"]} under {edge["parent"]}) list', 'definition': definition}
        if path is not None:
            definition['columns'] = [{'name': name_column_for(path), 'label': 'opens', 'open': True}]
            check['columnOrigins'] = [f'the column that opens path {path} adds']
        checks.append(check)
    return checks


PLACEHOLDER = re.compile(r'\{\{([^}]*)\}\}')
PLACEHOLDER_KINDS = re.compile(r'^(profile|org):[^}]+$')


def check_placeholders(report, where, value):
    """{{profile:Name}} and {{org:Field}} are filled from the org when stored; anything else in {{ }} is not."""
    if isinstance(value, dict):
        for key, item in value.items():
            check_placeholders(report, where, item)
    elif isinstance(value, list):
        for item in value:
            check_placeholders(report, where, item)
    elif isinstance(value, str):
        for inside in PLACEHOLDER.findall(value):
            if not PLACEHOLDER_KINDS.match(inside.strip()):
                report.error(where, f'{{{{{inside}}}}} is not a placeholder the store script fills: use {{{{profile:Name}}}} or {{{{org:Field}}}}')


def save_order(report, entries, needs, by_name):
    """Each blueprint after every blueprint of the bundle it names; structures after the rest."""
    order, state = [], {}

    def place(name, trail):
        if state.get(name) == 'done':
            return
        if state.get(name) == 'busy':
            if trail and trail[-1] == name:
                report.warn(f'blueprint {by_name[name]["name"]}', 'it names itself: store it once without that, then with it')
            else:
                report.error(f'blueprint {by_name[name]["name"]}', 'blueprints that name each other: ' + ' -> '.join(trail + [name]))
            return
        state[name] = 'busy'
        for _, target in needs.get(name, []):
            if target.lower() in by_name and target.lower() != name:
                place(target.lower(), trail + [name])
            elif target.lower() == name:
                report.warn(f'blueprint {by_name[name]["name"]}', 'it names itself: store it once without that, then with it')
        state[name] = 'done'
        order.append(by_name[name])

    plain = [e for e in entries if e.get('structure') is None]
    for entry in plain + [e for e in entries if e.get('structure') is not None]:
        place(entry['name'].lower(), [])
    return order


# The Apex. Straight-line code: anonymous Apex runs at an older API version, so no ?? and no ?.
APEX = r"""// Stores Reform blueprints: written by reform_bundle.py. Each line it prints starts with REFORM.
Boolean dryRun = __DRY__;
String bundleJson = __BUNDLE__;

// Placeholders: {{profile:Name}} is that profile's Id, {{org:Field}} a field of this org's Organization.
Map<String, String> unfilled = new Map<String, String>();
Map<String, String> filledValues = new Map<String, String>();
Matcher placeholder = Pattern.compile('\\{\\{(profile|org):([^}]+)\\}\\}').matcher(bundleJson);
while (placeholder.find()) {
  String token = placeholder.group(0);
  if (filledValues.containsKey(token) || unfilled.containsKey(token)) {
    continue;
  }
  String wantedValue = placeholder.group(2).trim();
  String value = null;
  if (placeholder.group(1) == 'profile') {
    List<Profile> profiles = [SELECT Id FROM Profile WHERE Name = :wantedValue LIMIT 1];
    if (profiles.isEmpty()) {
      unfilled.put(token, 'there is no profile named ' + wantedValue);
    } else {
      value = profiles[0].Id;
    }
  } else if (!Schema.SObjectType.Organization.fields.getMap().containsKey(wantedValue.toLowerCase())) {
    unfilled.put(token, 'Organization has no field ' + wantedValue);
  } else {
    Object held = Database.query('SELECT ' + wantedValue + ' FROM Organization LIMIT 1')[0].get(wantedValue);
    if (held == null) {
      unfilled.put(token, 'Organization.' + wantedValue + ' is empty');
    } else {
      value = String.valueOf(held);
    }
  }
  if (value != null) {
    filledValues.put(token, value.replace('\\', '\\\\').replace('"', '\\"'));
  }
}
for (String token : filledValues.keySet()) {
  bundleJson = bundleJson.replace(token, filledValues.get(token));
}
List<Object> entries = (List<Object>) ((Map<String, Object>) JSON.deserializeUntyped(bundleJson)).get('blueprints');

Map<String, SObjectType> everything = Schema.getGlobalDescribe();
String ns = everything.containsKey('unif__reform_blueprint__c') ? 'unif__' : '';
SObjectType blueprintType = everything.get(ns + 'reform_blueprint__c');
if (blueprintType == null) {
  System.debug('REFORM STOPPED: this org has no Reform_Blueprint__c. Is Unify installed?');
} else {
  System.debug('REFORM ' + (dryRun ? 'DRY RUN' : 'STORING') + ' into ' + ns + 'Reform_Blueprint__c');
  Map<String, SObjectField> blueprintFields = blueprintType.getDescribe().fields.getMap();
  String apiField = ns + 'Api_Name__c';
  String objectField = ns + 'Sobject_Name__c';
  String table = ns + 'Reform_Blueprint__c';
  Map<String, String> textFields = new Map<String, String>{
    'name' => 'Api_Name__c', 'sobjectName' => 'Sobject_Name__c', 'label' => 'Label__c',
    'pluralLabel' => 'Label_Plural__c', 'recordTypeDeveloperName' => 'Record_Type_Developer_Name__c',
    'namingField' => 'Naming_Field__c', 'iconName' => 'Icon_Name__c'
  };
  Map<String, String> jsonFields = new Map<String, String>{ 'elements' => 'Elements__c', 'columns' => 'Columns__c', 'structure' => 'Structure__c' };

  Set<String> names = new Set<String>();
  for (Object each : entries) {
    names.add(((String) ((Map<String, Object>) each).get('name')).toLowerCase());
  }
  Map<String, Id> existing = new Map<String, Id>();
  for (SObject row : Database.query('SELECT Id, ' + apiField + ' FROM ' + table + ' WHERE ' + apiField + ' IN :names')) {
    existing.put(((String) row.get(apiField)).toLowerCase(), row.Id);
  }

  Savepoint atStart = dryRun ? Database.setSavepoint() : null;
  Integer saved = 0;
  Integer refused = 0;
  for (Object each : entries) {
    Map<String, Object> entry = (Map<String, Object>) each;
    String name = (String) entry.get('name');
    Id existingId = existing.get(name.toLowerCase());
    SObject record = existingId == null ? blueprintType.newSObject() : blueprintType.newSObject(existingId);
    // A key present is written (null clears the field); a key left out keeps what is stored.
    if (existingId == null || entry.get('label') != null) {
      String title = entry.get('label') == null ? name : String.valueOf(entry.get('label'));
      record.put('Name', title.left(80));
    }
    String missing = null;
    String entryText = JSON.serialize(entry);
    for (String token : unfilled.keySet()) {
      if (entryText.contains(token)) {
        missing = token + ': ' + unfilled.get(token);
      }
    }
    for (String key : textFields.keySet()) {
      if (entry.containsKey(key)) {
        record.put(ns + textFields.get(key), entry.get(key) == null ? null : String.valueOf(entry.get(key)));
      }
    }
    for (String key : jsonFields.keySet()) {
      if (!entry.containsKey(key)) {
        continue;
      }
      Object value = entry.get(key);
      if (!blueprintFields.containsKey((ns + jsonFields.get(key)).toLowerCase())) {
        if (value != null) {
          missing = 'this Unify has no ' + jsonFields.get(key) + ' field: a navigator needs Unify 0.3.0-4 or later';
        }
      } else {
        record.put(ns + jsonFields.get(key), value == null ? null : JSON.serialize(value));
      }
    }
    if (missing != null) {
      refused++;
      System.debug('REFORM REFUSED ' + name + ': ' + missing);
      continue;
    }
    Database.SaveResult result = existingId == null ? Database.insert(record, false) : Database.update(record, false);
    if (result.isSuccess()) {
      saved++;
      System.debug('REFORM SAVED ' + name + (existingId == null ? ' (new)' : ' (updated)'));
    } else {
      refused++;
      List<String> reasons = new List<String>();
      for (Database.Error failure : result.getErrors()) {
        reasons.add(failure.getMessage());
      }
      System.debug('REFORM REFUSED ' + name + ': ' + String.join(reasons, ' | '));
    }
  }

  // Each edge against the schema: the field is on the child's object, is a lookup, and points at the
  // parent's object. A node is an object ('object:Account') or a stored blueprint ('blueprint:x').
  Set<String> wanted = new Set<String>();
  for (Object each : entries) {
    List<Object> edges = (List<Object>) ((Map<String, Object>) each).get('_edges');
    for (Object edgeValue : edges == null ? new List<Object>() : edges) {
      Map<String, Object> edge = (Map<String, Object>) edgeValue;
      for (String side : new List<String>{ 'parent', 'child' }) {
        String ref = (String) edge.get(side);
        if (ref.startsWith('blueprint:')) {
          wanted.add(ref.substringAfter('blueprint:').toLowerCase());
        }
      }
    }
  }
  Map<String, String> objectOf = new Map<String, String>();
  if (!wanted.isEmpty()) {
    for (SObject row : Database.query('SELECT ' + apiField + ', ' + objectField + ' FROM ' + table + ' WHERE ' + apiField + ' IN :wanted')) {
      objectOf.put(((String) row.get(apiField)).toLowerCase(), (String) row.get(objectField));
    }
  }
  Integer edgeProblems = 0;
  for (Object each : entries) {
    Map<String, Object> entry = (Map<String, Object>) each;
    List<Object> edges = (List<Object>) entry.get('_edges');
    if (edges == null) {
      continue;
    }
    Integer problemsBefore = edgeProblems;
    for (Object edgeValue : edges) {
      Map<String, Object> edge = (Map<String, Object>) edgeValue;
      String prefix = 'REFORM EDGE ' + entry.get('name') + ' edge ' + edge.get('index') + ' (' + edge.get('childAlias') + ' under ' + edge.get('parentAlias') + ', ' + edge.get('field') + '): ';
      List<SObjectType> ends = new List<SObjectType>();
      String problem = null;
      for (String side : new List<String>{ 'child', 'parent' }) {
        String ref = (String) edge.get(side);
        String objectName = ref.startsWith('object:') ? ref.substringAfter('object:') : objectOf.get(ref.substringAfter('blueprint:').toLowerCase());
        SObjectType found = null;
        if (objectName != null) {
          found = everything.get(objectName.toLowerCase());
          if (found == null) {
            found = everything.get((ns + objectName).toLowerCase());
          }
        }
        if (found == null && problem == null) {
          problem = objectName == null ? 'no blueprint ' + ref.substringAfter('blueprint:') + ' is stored (or it was refused above)' : 'there is no object ' + objectName;
        }
        ends.add(found);
      }
      if (problem == null) {
        Map<String, SObjectField> childFields = ends[0].getDescribe().fields.getMap();
        String fieldName = ((String) edge.get('field')).toLowerCase();
        SObjectField lookup = childFields.get(fieldName);
        if (lookup == null) {
          lookup = childFields.get(ns + fieldName);
        }
        if (lookup == null) {
          problem = ends[0] + ' has no field ' + edge.get('field');
        } else if (lookup.getDescribe().getType() != Schema.DisplayType.REFERENCE) {
          problem = ends[0] + '.' + edge.get('field') + ' is not a lookup';
        } else if (!lookup.getDescribe().getReferenceTo().contains(ends[1])) {
          problem = ends[0] + '.' + edge.get('field') + ' points at ' + String.valueOf(lookup.getDescribe().getReferenceTo()) + ', not at ' + ends[1];
        }
        String opensPath = (String) edge.get('opensPath');
        if (problem == null && opensPath != null && !opensPath.contains('.')) {
          SObjectField opened = childFields.get(opensPath.toLowerCase());
          if (opened == null || opened.getDescribe().getType() != Schema.DisplayType.REFERENCE) {
            problem = 'opens path ' + opensPath + ' is not a lookup on ' + ends[0];
          } else if (!opened.getDescribe().getReferenceTo()[0].getDescribe().fields.getMap().containsKey('name')) {
            problem = 'opens path ' + opensPath + ' reaches ' + opened.getDescribe().getReferenceTo()[0] + ', which has no Name field: give opens the node only, and mark a column of the child open';
          }
        }
      }
      if (problem != null) {
        edgeProblems++;
        System.debug(prefix + problem);
      }
    }
    if (edgeProblems == problemsBefore) {
      System.debug('REFORM EDGES OK ' + entry.get('name') + ': ' + edges.size() + ' edges');
    }
  }

  // What the navigator sends where a structure adds to a stored blueprint (a node's own definition, an
  // edge's filter or opens path, the start filter): laid over what the org now holds, as the server lays
  // it, and saved as a throwaway blueprint so that Reform's trigger checks it. Rolled back either way.
  // A filter goes in as the rule of a spacer: the same parser reads it, though it is not written as SOQL.
  Set<String> baseNames = new Set<String>();
  for (Object each : entries) {
    List<Object> checks = (List<Object>) ((Map<String, Object>) each).get('_checks');
    for (Object checkValue : checks == null ? new List<Object>() : checks) {
      Object baseName = ((Map<String, Object>) ((Map<String, Object>) checkValue).get('definition')).get('name');
      if (baseName != null) {
        baseNames.add(String.valueOf(baseName).toLowerCase());
      }
    }
  }
  Map<String, SObject> bases = new Map<String, SObject>();
  if (!baseNames.isEmpty()) {
    String baseQuery = 'SELECT ' + apiField + ', ' + objectField + ', ' + ns + 'Record_Type_Developer_Name__c, ' + ns + 'Naming_Field__c, ' + ns + 'Elements__c FROM ' + table + ' WHERE ' + apiField + ' IN :baseNames';
    for (SObject row : Database.query(baseQuery)) {
      bases.put(((String) row.get(apiField)).toLowerCase(), row);
    }
  }
  Savepoint beforeChecks = Database.setSavepoint();
  Integer checkedCount = 0;
  Integer checkProblems = 0;
  Integer notChecked = 0;
  String stamp = String.valueOf(Datetime.now().getTime());
  List<String> adjusted = new List<String>{ 'label', 'required', 'hidden', 'createable', 'updateable', 'fixedValue', 'defaultValue' };
  for (Object each : entries) {
    Map<String, Object> entry = (Map<String, Object>) each;
    List<Object> checks = (List<Object>) entry.get('_checks');
    if (checks == null) {
      continue;
    }
    for (Object checkValue : checks) {
      Map<String, Object> check = (Map<String, Object>) checkValue;
      Map<String, Object> sent = (Map<String, Object>) check.get('definition');
      String place = entry.get('name') + ' ' + check.get('where');
      SObject base = sent.get('name') == null ? null : bases.get(String.valueOf(sent.get('name')).toLowerCase());
      String objectName = sent.get('sobjectName') != null ? String.valueOf(sent.get('sobjectName')) : (base == null ? null : (String) base.get(objectField));
      if (objectName == null) {
        notChecked++;
        System.debug('REFORM NOT CHECKED ' + place + ': no blueprint ' + sent.get('name') + ' is stored (or it was refused above)');
        continue;
      }
      // The sent elements, then the stored ones (ReformDefinition.over); a parameter adjusts the first
      // element of its field or is added (ReformPlan.applyParameters); each filter becomes a spacer's rule.
      List<Object> elements = new List<Object>();
      List<String> origins = new List<String>();
      Integer own = 0;
      for (Object element : sent.get('elements') instanceof List<Object> ? (List<Object>) sent.get('elements') : new List<Object>()) {
        own++;
        elements.add(element);
        origins.add('the structure\'s element ' + own);
      }
      Object storedElements = base == null || base.get(ns + 'Elements__c') == null ? null : JSON.deserializeUntyped((String) base.get(ns + 'Elements__c'));
      Integer kept = 0;
      for (Object element : storedElements instanceof List<Object> ? (List<Object>) storedElements : new List<Object>()) {
        kept++;
        elements.add(element);
        origins.add('stored element ' + kept + ' of ' + sent.get('name'));
      }
      for (Object parameterValue : sent.get('parameters') instanceof List<Object> ? (List<Object>) sent.get('parameters') : new List<Object>()) {
        Map<String, Object> parameter = (Map<String, Object>) parameterValue;
        Boolean matched = false;
        for (Integer at = 0; at < elements.size() && !matched; at++) {
          Map<String, Object> element = elements[at] instanceof Map<String, Object> ? (Map<String, Object>) elements[at] : null;
          Map<String, Object> field = element != null && element.get('field') instanceof Map<String, Object> ? (Map<String, Object>) element.get('field') : null;
          if (field != null && parameter.get('name') != null && String.valueOf(field.get('name')).equalsIgnoreCase(String.valueOf(parameter.get('name')))) {
            Map<String, Object> changedField = new Map<String, Object>(field);
            for (String key : adjusted) {
              if (parameter.containsKey(key)) {
                changedField.put(key, parameter.get(key));
              }
            }
            Map<String, Object> changed = new Map<String, Object>(element);
            changed.put('field', changedField);
            elements[at] = changed;
            matched = true;
          }
        }
        if (!matched) {
          elements.add(new Map<String, Object>{ 'field' => parameter });
          origins.add('parameter ' + parameter.get('name'));
        }
      }
      Integer filterCount = 0;
      for (Object rule : sent.get('filters') instanceof List<Object> ? (List<Object>) sent.get('filters') : new List<Object>()) {
        filterCount++;
        elements.add(new Map<String, Object>{ 'visible' => rule });
        origins.add('filter ' + filterCount + ' (read as a rule)');
      }
      List<Object> columns = sent.get('columns') instanceof List<Object> ? (List<Object>) sent.get('columns') : new List<Object>();
      String elementsText = JSON.serialize(elements);
      String columnsText = columns.isEmpty() ? null : JSON.serialize(columns);
      if (elementsText.length() > 20000 || (columnsText != null && columnsText.length() > 2000)) {
        notChecked++;
        System.debug('REFORM NOT CHECKED ' + place + ': too long to save as a throwaway blueprint');
        continue;
      }
      checkedCount++;
      SObject probe = blueprintType.newSObject();
      probe.put('Name', ('check ' + place).left(80));
      probe.put(apiField, 'reform_check_' + stamp + '_' + checkedCount);
      probe.put(objectField, objectName);
      for (String key : new List<String>{ 'recordTypeDeveloperName', 'namingField' }) {
        String fieldName = key == 'namingField' ? 'Naming_Field__c' : 'Record_Type_Developer_Name__c';
        Object value = sent.get(key) != null ? sent.get(key) : (base == null ? null : base.get(ns + fieldName));
        probe.put(ns + fieldName, value == null ? null : String.valueOf(value));
      }
      probe.put(ns + 'Elements__c', elementsText);
      probe.put(ns + 'Columns__c', columnsText);
      Database.SaveResult probeResult = Database.insert(probe, false);
      if (probeResult.isSuccess()) {
        System.debug('REFORM SENT ' + place + ': OK');
        continue;
      }
      checkProblems++;
      List<String> reasons = new List<String>();
      for (Database.Error failure : probeResult.getErrors()) {
        reasons.add(failure.getMessage());
      }
      String message = String.join(reasons, ' | ');
      // "Element 9:" means the 9th element of the definition as sent and laid over: say which one it is.
      List<Object> columnOrigins = check.get('columnOrigins') instanceof List<Object> ? (List<Object>) check.get('columnOrigins') : new List<Object>();
      Matcher numbered = Pattern.compile('(Element|Column) (\\d+): ').matcher(message);
      String said = '';
      Integer last = 0;
      while (numbered.find()) {
        Integer at = Integer.valueOf(numbered.group(2)) - 1;
        String origin = null;
        if (numbered.group(1) == 'Element') {
          origin = at < origins.size() ? origins[at] : null;
        } else {
          origin = at < columnOrigins.size() ? String.valueOf(columnOrigins[at]) : 'the structure\'s column ' + (at + 1);
        }
        said += message.substring(last, numbered.start()) + (origin == null ? numbered.group(0).trim().removeEnd(':') : origin) + ': ';
        last = numbered.end();
      }
      said += message.substring(last);
      System.debug('REFORM SENT ' + place + ': ' + said);
    }
  }
  Database.rollback(beforeChecks);

  if (dryRun) {
    Database.rollback(atStart);
  }
  System.debug('REFORM DONE ' + (dryRun ? '(dry run, rolled back)' : '(stored)') + ': ' + saved + ' saved, ' + refused + ' refused, ' + edgeProblems + ' edge problems, '
    + checkedCount + ' navigator definitions checked, ' + checkProblems + ' with problems, ' + notChecked + ' not checked');
}
"""


def apex_text(text):
    """An Apex string expression holding the text, in pieces, each escaped as a whole."""
    pieces = [text[i:i + 1000] for i in range(0, len(text), 1000)] or ['']
    return '\n  + '.join("'" + p.replace('\\', '\\\\').replace("'", "\\'") + "'" for p in pieces)


def apex(order, dry_run):
    bundle = {'blueprints': order}
    text = json.dumps(bundle, separators=(',', ':'), ensure_ascii=True)
    return APEX.replace('__DRY__', 'true' if dry_run else 'false').replace('__BUNDLE__', apex_text(text))


FAILING = ('REFORM REFUSED', 'REFORM EDGE ', 'REFORM NOT CHECKED', 'REFORM STOPPED')


def read_result(path):
    """
    The REFORM lines of `sf apex run --json` output, and whether all is well. Copes with the CLI's
    warning lines before the JSON, and with the UTF-16 that PowerShell's > writes.
    """
    with open(path, 'rb') as handle:
        raw = handle.read()
    if raw[:2] in (b'\xff\xfe', b'\xfe\xff'):
        text = raw.decode('utf-16')
    else:
        text = raw.decode('utf-8-sig', errors='replace')
    if '{' not in text:
        return [f'No JSON in {path}: {text.strip()[:300]}'], False
    data = json.loads(text[text.index('{'):])
    result = data.get('result') or {}
    if not result.get('compiled', False) and 'compiled' in result:
        return [f'Did not compile, line {result.get("line")}: {result.get("compileProblem")}'], False
    lines = [m.group(1) for m in re.finditer(r'USER_DEBUG\|\[\d+\]\|DEBUG\|(REFORM[^\n]*)', result.get('logs') or '')]
    if not result:
        lines.append(f'sf reported: {data.get("message") or data.get("name") or data}')
    if result.get('exceptionMessage'):
        lines.append(f'Stopped by an exception: {result["exceptionMessage"]} {result.get("exceptionStackTrace") or ""}'.strip())
    done = [line for line in lines if line.startswith('REFORM DONE')]
    if not done:
        lines.append('No REFORM DONE line: the run did not finish, or its log was cut off (sf prints the log at its '
                     'default level; do not lower it)')
        return lines, False
    counts = dict((what, int(n)) for n, what in re.findall(r'(\d+) (refused|edge problems|with problems|not checked)', done[-1]))
    healthy = bool(result.get('success')) and not any(counts.values()) and not any(
        line.startswith(FAILING) or (line.startswith('REFORM SENT') and not line.endswith(': OK')) for line in lines)
    return lines, healthy


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.strip().splitlines()[0])
    parser.add_argument('command', choices=['check', 'apex', 'read'])
    parser.add_argument('bundle', help='the bundle (or records file); for read, the saved output of sf apex run --json')
    parser.add_argument('--stored', default='', help='blueprints the org already has, comma-separated')
    parser.add_argument('--stored-file', help='an export of the blueprint records the org already has (or a bundle of them)')
    parser.add_argument('--dry-run', action='store_true', help='roll everything back at the end')
    parser.add_argument('--out', help='write the Apex to this file (UTF-8) instead of printing it')
    args = parser.parse_args(argv)
    if args.command == 'read':
        lines, healthy = read_result(args.bundle)
        print('\n'.join(lines))
        print('All saved and checked.' if healthy else 'Something was refused, failed a check, or was not checked: see above.')
        return 0 if healthy else 1
    report = Report()
    bundle = load(args.bundle, report, 'bundle')
    stored = [s.strip() for s in args.stored.split(',') if s.strip()]
    stored_entries = []
    if args.stored_file:
        held = load(args.stored_file, Report(), 'stored') or {}
        stored_entries = [e for e in held.get('blueprints', []) if isinstance(e, dict)]
        stored += [e['name'] for e in stored_entries if isinstance(e.get('name'), str)]
    report, order = check_bundle(bundle, stored, stored_entries, report) if bundle is not None else (report, [])
    if args.command == 'check':
        for line in report.errors + report.warnings:
            print(line)
        print(f'{len(report.errors)} errors, {len(report.warnings)} warnings; save order: '
              + ', '.join(e['name'] for e in order))
        return 1 if report.errors else 0
    if report.errors:
        for line in report.errors:
            print(line, file=sys.stderr)
        print('Fix the errors first (check prints them with the warnings).', file=sys.stderr)
        return 1
    text = apex(order, args.dry_run)
    if args.out:
        with open(args.out, 'w', encoding='utf-8', newline='\n') as handle:
            handle.write(text)
    else:
        sys.stdout.write(text)
    return 0


if __name__ == '__main__':
    sys.exit(main())
