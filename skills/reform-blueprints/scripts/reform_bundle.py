"""
Checks Reform blueprints offline, writes them as metadata files, and checks them once deployed.

It writes the bundle as custom metadata files to deploy, and the anonymous Apex that checks the
blueprints once they are deployed.

  python reform_bundle.py check bundle.json [--stored name1,name2] [--stored-file stored.json]
  python reform_bundle.py files bundle.json --out force-app/main/default [--namespace unif|none]
  sf project deploy start --source-dir <each file written> --json     (contacts the org: ask first)
  python reform_bundle.py verify bundle.json --out verify.apex [--namespace unif|none]
  sf apex run --file verify.apex --json > result.json                 (contacts the org: ask first)
  python reform_bundle.py read result.json

A bundle is {"blueprints": [...]}: each entry becomes one record of the custom metadata type
Blueprint__mdt (unif__Blueprint__mdt where Unify is installed; see SKILL.md), and its name is the
record's name (DeveloperName). A list of records keyed by field API name is read as well: an export
or a query of Blueprint__mdt (DeveloperName or QualifiedApiName, unif__Elements__c as JSON text...),
`sf data query --json` output, or the old Reform_Blueprint__c records (Api_Name__c), for moving them
over. --stored-file names such an export of what the org already holds.

check covers what nothing in the org checks before a person opens the component: unknown keys
(Reform ignores them), keys a stored record cannot hold, names that cannot be a record's name,
placeholders, a lookup made from a blueprint that makes a record of its own, a structure's edges,
opens and {~alias} references, and the length of each field. It warns of a stored lookup value
that names an ordinary record, which the org's guard test cannot see. Fields, rules and paths are
the org's to check.

files writes one file per blueprint, <out>/customMetadata/unif__Blueprint.<name>.md-meta.xml (no
unif__ with --namespace none), as `sf project retrieve` writes one. All of them deploy at once, so
their order does not matter. A deployed file replaces the whole record: a key left out of the
bundle is cleared, where the old store script kept what was stored.

Nothing checks a blueprint when it is deployed. The org's own test does, when the org's tests run:
  Assert.areEqual(new Map<String, List<String>>(), unif.ReformBlueprints.problems());
verify writes Apex to run after the deployment. It stores nothing. It:
- says of each blueprint whether the org holds it (MISSING when not), and what
  ReformBlueprints.problems() finds wrong with it (REFUSED) or not (SAVED); also any other stored
  blueprint with problems, since the org's test fails on that one too;
- checks each edge against the org's schema (EDGE);
- hands what the navigator will send (a node's own definition, an edge's filter or opens path, the
  start filter, an action's showWhen) to ReformBlueprints.problemsOf, which lays it over the stored
  blueprint as the server lays it (SENT).
--namespace says how the Apex names Unify's class: unif.ReformBlueprints where Unify is installed
(the default), ReformBlueprints where it is source with no namespace. Apex cannot choose at run
time. The verify Apex was written for Unify 0.5.0 before that version was built, and has not been
run yet. `read` prints the REFORM lines of `sf apex run --json` output and exits 1 when anything is
missing, was refused, failed a check or could not be checked.

Write the Apex with --out: PowerShell's > writes UTF-16, which sf cannot read.
"""
import argparse
import difflib
import html
import json
import os
import re
import sys
from xml.sax.saxutils import escape

TYPE = 'Blueprint'  # the custom metadata type, Blueprint__mdt
# A stored blueprint's keys, each with its field on Blueprint__mdt. Its name is the record's name
# (DeveloperName), not a field.
FIELDS = {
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
STORED = {'name'} | set(FIELDS)
# The longest JSON each long text field takes; every other field takes 255 characters.
LIMITS = {'elements': 20000, 'columns': 20000, 'structure': 131072}
TEXT_LIMIT = 255
NAME_LIMIT = 40
SENT_ONLY = {'filters', 'parameters', 'createable', 'updateable', 'deleteable'}
DEFINITION = (STORED - {'structure'}) | SENT_ONLY
ELEMENT = {'width', 'visible', 'field', 'heading', 'richtext'}
FIELD = {'name', 'label', 'required', 'hidden', 'defaultValue', 'fixedValue', 'createable', 'updateable', 'lookupTo', 'create', 'pick'}
CREATE = {'blueprint', 'fill'}
PICK = {'blueprint'}
CONTENT = {'content'}
COLUMN = {'name', 'label', 'open'}
FLAT = {'start', 'startFilter', 'nodes', 'edges', 'applications'}
NODE = {'blueprint', 'label', 'actions'}
EDGE = {'parent', 'child', 'field', 'label', 'labelUp', 'opens', 'only', 'filter', 'createable', 'updateable', 'deleteable', 'application'}
APPLICATION = {'label', 'start', 'steps'}
STEP = {'node', 'name', 'label', 'under', 'field', 'choose', 'least'}
OPENS = {'node', 'path'}
ACTION = {'label', 'type', 'name', 'namespace', 'recordInput', 'inputs', 'openOutput', 'confirm', 'showWhen'}
NESTED = DEFINITION | {'related', 'lookups', 'alias', 'startFilter'}
RELATION = (EDGE - {'parent', 'child', 'application'}) | {'blueprint'}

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


def name_problems(name):
    """Why a name cannot be a blueprint's: it is a custom metadata record's name (DeveloperName)."""
    reasons = []
    if len(name) > NAME_LIMIT:
        reasons.append(f'it has {len(name)} characters, and a name takes at most {NAME_LIMIT}')
    if not re.match(r'[A-Za-z]', name):
        reasons.append('it must start with a letter')
    if re.search(r'[^A-Za-z0-9_]', name):
        reasons.append('it may hold only letters, digits and underscores')
    if '__' in name:
        reasons.append('it may not have two underscores together')
    if name.endswith('_'):
        reasons.append('it may not end with an underscore')
    return reasons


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
            if stored_entry and isinstance(element.get('field'), dict):
                check_named_values(report, here, element['field'])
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


AN_ID = re.compile(r'^[A-Za-z0-9]{15}([A-Za-z0-9]{3})?$')  # what ReformPlan.typed reads as an Id
# Setup records, which an Apex test sees without SeeAllData; and lookups known to point at them.
SETUP_OBJECTS = {'profile', 'user', 'group', 'queue', 'recordtype', 'userrole'}
SETUP_LOOKUPS = {'profileid', 'userroleid', 'recordtypeid', 'ownerid', 'managerid', 'delegatedapproverid',
                 'createdbyid', 'lastmodifiedbyid', 'userid', 'groupid', 'queueid'}


def check_named_values(report, where, spec):
    """
    A stored lookup value that is not an Id is looked up by name, as the user, in the object the
    lookup points at (lookupTo, else the first). The org's guard test runs as an Apex test, which sees
    no ordinary data, so a name of an ordinary record fails it. Offline the object is known only from
    lookupTo, or guessed from a standard field's name (AccountId); a custom lookup without lookupTo
    is not reported.
    """
    field = spec.get('name')
    if not isinstance(field, str) or not field.strip():
        return
    field = field.strip()
    target = spec.get('lookupTo').strip() if isinstance(spec.get('lookupTo'), str) and spec['lookupTo'].strip() else None
    if target:
        ordinary = target.lower() not in SETUP_OBJECTS
        among = f'{target} records'
    else:
        ordinary = field.endswith('Id') and len(field) > 2 and not field.lower().endswith('__c') and field.lower() not in SETUP_LOOKUPS
        among = f'the records {field} points at'
    if not ordinary:
        return
    for key in ('defaultValue', 'fixedValue'):
        value = spec.get(key)
        if isinstance(value, str) and value.strip() and not AN_ID.match(value.strip()):
            report.warn(where, f'{key} "{value}" on {field} is looked up by name, as the user, among {among}. The org\'s '
                               'guard test sees no ordinary data, so it fails on every deploy. Name only setup records '
                               '(Profile, User, Group or queue, RecordType, UserRole), or leave the value out')


def makes_records(entry):
    """Whether a blueprint has a lookup that makes its record (create)."""
    elements = entry.get('elements') if isinstance(entry, dict) else None
    for element in elements if isinstance(elements, list) else []:
        field = element.get('field') if isinstance(element, dict) else None
        if isinstance(field, dict) and field.get('create') is not None:
            return True
    return False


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
                    report.warn(here, 'an inline blueprint is checked only when the navigator draws it (or by verify): '
                                      'store it, so that the org\'s test checks its fields')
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

    applications = check_applications(report, where, flat.get('applications'), nodes)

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
        offered, filled = offer_of(edge.get('application'))
        if offered is not None:
            if offered not in applications:
                report.error(here, f'offers the application {offered}, which is not one that can be used')
            elif not broken and filled is not None:
                if not isinstance(opens, dict) or applications[offered] != opens.get('node'):
                    report.error(here, f'offers the application {offered} with fill, which starts at '
                                       f'{applications[offered]}, not at the node the edge opens')
                elif not isinstance(filled, dict) or not filled or not all(
                        isinstance(source, str) and source.strip() for source in filled.values()):
                    report.error(here, f'offers the application {offered}: fill must be an object, each key a field of '
                                       f'{applications[offered]} and each value a field of {edge.get("parent")}')
            elif not broken and applications[offered] != edge.get('child'):
                report.error(here, f'offers the application {offered}, which starts at {applications[offered]}, '
                                   f'not at the edge\'s child {edge.get("child")}')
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


def check_applications(report, where, written, nodes):
    """
    A structure's interviews, as the navigator reads them (structure.js applicationsOf): each step
    a node, under and choosing from steps declared before it. Whether a step's lookups are there is
    the org's to say (ReformApplication.problemsIn, through problems()). Returns {name: start node}
    for each interview with nothing wrong.
    """
    if written is None:
        return {}
    if not isinstance(written, dict):
        report.error(where, 'applications must be an object, each key an application')
        return {}
    usable = {}
    for name, declared in written.items():
        about = f'{where} application {name}'
        if not isinstance(declared, dict) or declared.get('start') not in nodes:
            report.error(about, 'start must name a node')
            continue
        keys_known(report, about, declared, APPLICATION, 'an application')
        listed = declared.get('steps') if declared.get('steps') is not None else []
        if not isinstance(listed, list):
            report.error(about, 'steps must be a list')
            continue
        steps = [declared['start']]
        clean = True
        for at, step in enumerate(listed, 1):
            here = f'{about} step {at}'
            if not isinstance(step, dict) or step.get('node') not in nodes:
                report.error(here, 'node must name a node')
                clean = False
                continue
            keys_known(report, here, step, STEP, 'a step')
            step_name = step.get('name') or step['node']
            if step_name in steps:
                report.error(here, f'another step is called {step_name} already; give this one a name')
                clean = False
            if not step_reference(step.get('under'), steps):
                report.error(here, 'under must name a step declared before this one')
                clean = False
            chosen = step.get('choose')
            if chosen is not None and not isinstance(chosen, dict):
                report.error(here, 'choose must be an object: each lookup, and the step it chooses from')
                clean = False
            for field, source in (chosen or {}).items() if isinstance(chosen, dict) else ():
                if not step_reference(source, steps):
                    report.error(here, f'{field} chooses from {source}, which is not a step declared before this one')
                    clean = False
            least = step.get('least')
            if least is not None and (isinstance(least, bool) or not isinstance(least, int) or least < 0):
                report.error(here, 'least must be a whole number, 0 or more')
                clean = False
            if step.get('field') is None and not chosen:
                report.warn(here, 'has no field and chooses nothing: its records are tied to nothing else on the screen')
            steps.append(step_name)
        if clean:
            usable[name] = declared['start']
    return usable


def offer_of(written):
    """An edge's application as (name, fill): named alone, or an object with both (structure.js offered)."""
    if isinstance(written, dict):
        return written.get('name') or 'with no name', written.get('fill')
    return written, None


def step_reference(written, steps):
    """'person' or 'role.ContactId': a step declared before, and one of its lookups."""
    if not isinstance(written, str) or not written.strip():
        return False
    return written.strip().split('.')[0] in steps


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


# Keys of an export that are the record's own, not one of its fields. The name is read from them.
SYSTEM_KEYS = {'id', 'name', 'attributes', 'developername', 'qualifiedapiname', 'masterlabel', 'label',
               'namespaceprefix', 'language', 'systemmodstamp', 'api_name__c', 'ownerid', 'isdeleted',
               'createddate', 'createdbyid', 'lastmodifieddate', 'lastmodifiedbyid', 'lastvieweddate',
               'lastreferenceddate', 'isprotected'}


def record_name(lowered):
    """A record's blueprint name: DeveloperName, else QualifiedApiName without any namespace, else the old Api_Name__c."""
    if lowered.get('developername'):
        return lowered['developername']
    qualified = lowered.get('qualifiedapiname')
    if isinstance(qualified, str) and qualified:
        last = qualified.rsplit('.', 1)[-1]
        return last.split('__', 1)[1] if '__' in last else last
    return lowered.get('api_name__c')


def from_records(records, report, where='records'):
    """
    Blueprint records, as an export or a query holds them, turned into a bundle: Blueprint__mdt
    records (named by DeveloperName or QualifiedApiName), or the old Reform_Blueprint__c ones (named
    by Api_Name__c). Keyed by field API name, with or without unif__, JSON fields as text or as JSON.
    """
    by_field = {field.lower(): key for key, field in FIELDS.items()}
    sent_only = {'filters__c': 'filters', 'parameters__c': 'parameters', 'createable__c': 'createable',
                 'updateable__c': 'updateable', 'deleteable__c': 'deleteable'}
    entries = []
    for at, record in enumerate(records, 1):
        if not isinstance(record, dict):
            report.error(f'{where} {at}', 'a record must be a JSON object keyed by field API name')
            continue
        lowered = {}
        for field, value in record.items():
            bare = field[6:] if field.lower().startswith('unif__') else field
            lowered[bare.lower()] = value
        name = record_name(lowered)
        here = f'{where} {name or at}'
        entry = {'name': name} if name else {}
        for field, value in record.items():
            bare = field[6:] if field.lower().startswith('unif__') else field
            if bare.lower() in SYSTEM_KEYS:
                continue
            key = by_field.get(bare.lower())
            if key is None:
                lost = sent_only.get(bare.lower())
                if lost:
                    report.error(here, f'{field} is not a field of {TYPE}__mdt: a stored blueprint cannot hold "{lost}". '
                                       'Lay it over in a structure node, or narrow the table with a fixedValue on a field element')
                else:
                    report.error(here, f'{field} is not a field of {TYPE}__mdt')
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


def read_text(path):
    """A file's text, as UTF-8 or as the UTF-16 that PowerShell's > writes."""
    with open(path, 'rb') as handle:
        raw = handle.read()
    if raw[:2] in (b'\xff\xfe', b'\xfe\xff'):
        return raw.decode('utf-16')
    return raw.decode('utf-8-sig', errors='replace')


def load(path, report, where):
    """
    A bundle ({"blueprints": [...]}) or records, from a file: a list of them, or `sf data query
    --json` output (warning lines before its JSON are passed over).
    """
    text = read_text(path)
    try:
        data = json.loads(text)
    except json.JSONDecodeError as malformed:
        starts = [at for at in (text.find('{'), text.find('[')) if at > 0]
        try:
            data = json.loads(text[min(starts):]) if starts else None
        except json.JSONDecodeError:
            data = None
        if data is None:
            report.error(where, f'not valid JSON: {malformed}')
            return None
    if isinstance(data, dict) and 'blueprints' not in data:
        held = data.get('result') if isinstance(data.get('result'), dict) else data
        if isinstance(held.get('records'), list):
            data = held['records']
    return from_records(data, report, where) if isinstance(data, list) else data


def check_bundle(bundle, stored, stored_entries=(), report=None):
    """
    The report, and the bundle's entries, each with its edges and navigator checks for the org.
    `stored` names blueprints the org already has; `stored_entries` are their definitions, when known.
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
            report.error(where, 'needs a name: the record\'s name (DeveloperName)')
            continue
        reasons = name_problems(name)
        if reasons:
            report.error(where, f'"{name}" cannot be a blueprint\'s name, which is a custom metadata record\'s name '
                                f'(DeveloperName): ' + '; '.join(reasons))
        if name.lower() in by_name:
            report.error(where, 'another blueprint in the bundle has this name (names are matched in any case)')
            continue
        if not isinstance(entry.get('sobjectName'), str) or not entry['sobjectName'].strip():
            report.error(where, 'needs an sobjectName, even when it only holds a structure')
        by_name[name.lower()] = entry
        entries.append(entry)

    stored_fields, needs, edges_of, known_entries = {}, {}, {}, {}
    for entry in stored_entries:
        if isinstance(entry, dict) and isinstance(entry.get('name'), str) and entry['name'].lower() not in by_name:
            stored_fields[entry['name'].lower()] = check_definition(Report(), 'stored', entry, [], stored_entry=True)
            known_entries[entry['name'].lower()] = entry
    known_entries.update(by_name)
    for entry in entries:
        named = []
        where = f'blueprint {entry["name"]}'
        stored_fields[entry['name'].lower()] = check_definition(report, where, entry, named, stored_entry=True)
        needs[entry['name'].lower()] = named
        for key, field in FIELDS.items():
            value = entry.get(key)
            if value is None:
                continue
            if key in LIMITS:
                size = len(json.dumps(value, separators=(',', ':'), ensure_ascii=False))
                if size > LIMITS[key]:
                    report.error(where, f'{key} is {size} characters as compact JSON, and the field takes {LIMITS[key]}')
            elif len(value if isinstance(value, str) else json.dumps(value)) > TEXT_LIMIT:
                report.error(where, f'{key} is longer than the {TEXT_LIMIT} characters {field} takes')
    for entry in entries:
        if entry.get('structure') is not None:
            where = f'blueprint {entry["name"]} structure'
            edges, named = check_structure(report, where, entry['structure'], stored_fields)
            edges_of[entry['name'].lower()] = edges
            needs[entry['name'].lower()] += [('structure', n) for n in named]

    known = set(by_name) | {s.lower() for s in stored}
    for name, named in needs.items():
        where = f'blueprint {by_name[name]["name"]}'
        for how, target in named:
            reasons = name_problems(target)
            if reasons:
                report.error(where, f'{how} names {target}, which cannot be a blueprint\'s name: ' + '; '.join(reasons))
            elif target.lower() not in known:
                report.warn(where, f'{how} names {target}, which is not in the bundle: '
                                   'the org must hold it already (say so with --stored or --stored-file)')
            elif how == 'create' and makes_records(known_entries.get(target.lower())):
                report.error(where, f'create names {target}, which has a create of its own: a record made from a lookup '
                                    'cannot make another, so Reform refuses this lookup')
    for entry in entries:
        check_placeholders(report, f'blueprint {entry["name"]}', entry)
    for entry in entries:
        entry_edges = edges_of.get(entry['name'].lower())
        if entry_edges is not None:
            entry['_edges'] = entry_edges
            entry['_checks'] = navigator_checks(entry['structure'])
    return report, entries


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
    the record read with an action's showWhen rule. The verify Apex hands each to
    ReformBlueprints.problemsOf, which lays it over the stored blueprint as the server lays it.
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


def check_placeholders(report, where, value):
    """
    Nothing fills a {{...}} placeholder: older versions of this skill filled {{profile:Name}} and
    {{org:Field}} when they stored a record, and metadata cannot hold an org's Ids.
    """
    if isinstance(value, dict):
        for item in value.values():
            check_placeholders(report, where, item)
    elif isinstance(value, list):
        for item in value:
            check_placeholders(report, where, item)
    elif isinstance(value, str):
        for inside in PLACEHOLDER.findall(value):
            kind, _, rest = inside.strip().partition(':')
            token = '{{' + inside + '}}'
            if kind.strip().lower() == 'profile' and rest.strip():
                report.error(where, f'{token}: metadata cannot hold an org\'s Ids, and nothing fills a placeholder. '
                                    f'Give the record\'s name as the lookup\'s value instead: "defaultValue": "{rest.strip()}"')
            elif kind.strip().lower() == 'org':
                report.error(where, f'{token} cannot be stored as metadata: nothing fills it, and Reform has nothing in its '
                                    'place. Write the value itself, or leave the field out')
            else:
                report.error(where, f'{token} is stored as written: nothing fills a placeholder')


def record_file(entry, prefix):
    """One blueprint as a custom metadata file, as `sf project retrieve` writes one (and Reform's builder)."""
    values = []
    for key, field in FIELDS.items():
        value = entry.get(key)
        if value is None:
            continue
        if key in LIMITS:
            text = json.dumps(value, separators=(',', ':'), ensure_ascii=False)
        else:
            text = value if isinstance(value, str) else json.dumps(value, ensure_ascii=False)
        if text.strip():
            values.append((prefix + field, text))
    lines = [
        '<?xml version="1.0" encoding="UTF-8"?>',
        '<CustomMetadata xmlns="http://soap.sforce.com/2006/04/metadata" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" '
        'xmlns:xsd="http://www.w3.org/2001/XMLSchema">',
        f'    <label>{escape(entry["name"])}</label>',
        '    <protected>false</protected>',
    ]
    for field, text in sorted(values):
        lines += [
            '    <values>',
            f'        <field>{field}</field>',
            f'        <value xsi:type="xsd:string">{escape(text)}</value>',
            '    </values>',
        ]
    lines.append('</CustomMetadata>')
    return '\n'.join(lines) + '\n'


def prefix_of(namespace):
    return 'unif__' if namespace == 'unif' else ''


def write_files(entries, out, namespace):
    """Writes each blueprint's file under <out>/customMetadata, and returns the paths written."""
    prefix = prefix_of(namespace)
    folder = os.path.join(out, 'customMetadata')
    os.makedirs(folder, exist_ok=True)
    paths = []
    for entry in entries:
        path = os.path.join(folder, f'{prefix}{TYPE}.{entry["name"]}.md-meta.xml')
        with open(path, 'w', encoding='utf-8', newline='\n') as handle:
            handle.write(record_file(entry, prefix))
        paths.append(path)
    return paths


# The Apex. Straight-line code: anonymous Apex runs at an older API version, so no ?? and no ?.
APEX = r"""// Checks Reform blueprints after their files are deployed: written by reform_bundle.py verify. It
// stores nothing. Each line it prints starts with REFORM.
String bundleJson = __BUNDLE__;
List<Object> entries = (List<Object>) ((Map<String, Object>) JSON.deserializeUntyped(bundleJson)).get('blueprints');
String ns = '__PREFIX__';
String table = ns + 'Blueprint__mdt';
String objectField = ns + 'Sobject_Name__c';
String elementsField = ns + 'Elements__c';
String columnsField = ns + 'Columns__c';
Map<String, SObjectType> everything = Schema.getGlobalDescribe();
System.debug('REFORM CHECKING ' + entries.size() + ' blueprints, as stored in ' + table);

// Every stored blueprint the run reads: the bundle's own, those its edges join, those its checks lay over.
Set<String> names = new Set<String>();
for (Object each : entries) {
  Map<String, Object> entry = (Map<String, Object>) each;
  names.add(String.valueOf(entry.get('name')).toLowerCase());
  List<Object> edges = entry.get('edges') instanceof List<Object> ? (List<Object>) entry.get('edges') : new List<Object>();
  for (Object edgeValue : edges) {
    Map<String, Object> edge = (Map<String, Object>) edgeValue;
    for (String side : new List<String>{ 'parent', 'child' }) {
      String ref = (String) edge.get(side);
      if (ref.startsWith('blueprint:')) {
        names.add(ref.substringAfter('blueprint:').toLowerCase());
      }
    }
  }
  List<Object> checks = entry.get('checks') instanceof List<Object> ? (List<Object>) entry.get('checks') : new List<Object>();
  for (Object checkValue : checks) {
    Object baseName = ((Map<String, Object>) ((Map<String, Object>) checkValue).get('definition')).get('name');
    if (baseName != null) {
      names.add(String.valueOf(baseName).trim().toLowerCase());
    }
  }
}
// Long text is read with a query (getAll() cuts it at 255 characters). Where a package and the org
// both hold a blueprint by one name, the org's own is the one Reform finds.
Map<String, SObject> stored = new Map<String, SObject>();
for (SObject row : Database.query('SELECT DeveloperName, NamespacePrefix, ' + objectField + ', ' + elementsField + ', ' + columnsField + ' FROM ' + table + ' WHERE DeveloperName IN :names')) {
  String key = ((String) row.get('DeveloperName')).toLowerCase();
  if (!stored.containsKey(key) || String.isBlank((String) row.get('NamespacePrefix'))) {
    stored.put(key, row);
  }
}

// What Reform finds wrong with every stored blueprint, as the org's own test asks it.
Map<String, List<String>> wrongByName = new Map<String, List<String>>();
Map<String, String> shownName = new Map<String, String>();
String stoppedBy = null;
try {
  Map<String, List<String>> found = __BLUEPRINTS__.problems();
  for (String key : found.keySet()) {
    wrongByName.put(key.toLowerCase(), found.get(key));
    shownName.put(key.toLowerCase(), key);
  }
} catch (Exception failed) {
  stoppedBy = failed.getTypeName() + ': ' + failed.getMessage();
  System.debug('REFORM STOPPED: ReformBlueprints.problems() threw ' + stoppedBy);
}
Integer saved = 0;
Integer missing = 0;
Integer refused = 0;
Integer notChecked = 0;
Set<String> inBundle = new Set<String>();
for (Object each : entries) {
  String name = String.valueOf(((Map<String, Object>) each).get('name'));
  String key = name.toLowerCase();
  inBundle.add(key);
  SObject row = stored.get(key);
  if (row == null || String.isNotBlank((String) row.get('NamespacePrefix'))) {
    missing++;
    System.debug('REFORM MISSING ' + name + ': the org holds no blueprint of its own by this name. Was its file deployed?');
  } else if (stoppedBy != null) {
    notChecked++;
    System.debug('REFORM NOT CHECKED ' + name + ': ReformBlueprints.problems() threw ' + stoppedBy);
  } else if (wrongByName.containsKey(key)) {
    refused++;
    System.debug('REFORM REFUSED ' + name + ': ' + String.join(wrongByName.get(key), ' | '));
  } else {
    saved++;
    System.debug('REFORM SAVED ' + name);
  }
}
Integer othersRefused = 0;
for (String key : wrongByName.keySet()) {
  if (!inBundle.contains(key)) {
    othersRefused++;
    System.debug('REFORM REFUSED ' + shownName.get(key) + ' (stored, not in this bundle; the org\'s test of its blueprints fails on it too): ' + String.join(wrongByName.get(key), ' | '));
  }
}

// Each edge against the schema: the field is on the child's object, is a lookup, and points at the
// parent's object. A node is an object ('object:Account') or a stored blueprint ('blueprint:x').
Integer edgeProblems = 0;
for (Object each : entries) {
  Map<String, Object> entry = (Map<String, Object>) each;
  if (!(entry.get('edges') instanceof List<Object>)) {
    continue;
  }
  List<Object> edges = (List<Object>) entry.get('edges');
  Integer problemsBefore = edgeProblems;
  for (Object edgeValue : edges) {
    Map<String, Object> edge = (Map<String, Object>) edgeValue;
    String prefix = 'REFORM EDGE ' + entry.get('name') + ' edge ' + edge.get('index') + ' (' + edge.get('childAlias') + ' under ' + edge.get('parentAlias') + ', ' + edge.get('field') + '): ';
    List<SObjectType> ends = new List<SObjectType>();
    String problem = null;
    for (String side : new List<String>{ 'child', 'parent' }) {
      String ref = (String) edge.get(side);
      String objectName = null;
      String unresolved = null;
      if (ref.startsWith('object:')) {
        objectName = ref.substringAfter('object:');
      } else {
        SObject base = stored.get(ref.substringAfter('blueprint:').toLowerCase());
        if (base == null) {
          unresolved = 'no blueprint ' + ref.substringAfter('blueprint:') + ' is stored';
        } else if (String.isBlank((String) base.get(objectField))) {
          unresolved = 'the blueprint ' + ref.substringAfter('blueprint:') + ' names no object';
        } else {
          objectName = (String) base.get(objectField);
        }
      }
      SObjectType found = null;
      if (objectName != null) {
        found = everything.get(objectName.trim().toLowerCase());
        if (found == null) {
          found = everything.get((ns + objectName.trim()).toLowerCase());
        }
        if (found == null) {
          unresolved = 'there is no object ' + objectName;
        }
      }
      if (problem == null) {
        problem = unresolved;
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
// edge's filter or opens path, the start filter, an action's showWhen): problemsOf lays it over the
// stored blueprint as the server lays it (ReformDefinition.resolve), then compiles it (ReformPlan).
Integer checkedCount = 0;
Integer checkProblems = 0;
Pattern numbered = Pattern.compile('^(Element|Column) (\\d+): ');
for (Object each : entries) {
  Map<String, Object> entry = (Map<String, Object>) each;
  if (!(entry.get('checks') instanceof List<Object>)) {
    continue;
  }
  for (Object checkValue : (List<Object>) entry.get('checks')) {
    Map<String, Object> check = (Map<String, Object>) checkValue;
    Map<String, Object> sent = (Map<String, Object>) check.get('definition');
    String place = entry.get('name') + ' ' + check.get('where');
    String baseName = sent.get('name') == null ? null : String.valueOf(sent.get('name')).trim();
    SObject base = baseName == null ? null : stored.get(baseName.toLowerCase());
    if (base == null && sent.get('sobjectName') == null) {
      notChecked++;
      System.debug('REFORM NOT CHECKED ' + place + ': no blueprint ' + baseName + ' is stored');
      continue;
    }
    checkedCount++;
    List<String> found = null;
    try {
      found = __BLUEPRINTS__.problemsOf(sent);
    } catch (Exception failed) {
      found = new List<String>{ 'ReformBlueprints.problemsOf threw ' + failed.getTypeName() + ': ' + failed.getMessage() };
    }
    if (found.isEmpty()) {
      System.debug('REFORM SENT ' + place + ': OK');
      continue;
    }
    checkProblems++;
    // The numbers count what was laid together: the sent elements, then the stored ones, then any a
    // parameter added; the sent columns, then the stored ones. Say where each numbered one came from.
    Integer sentElements = sent.get('elements') instanceof List<Object> ? ((List<Object>) sent.get('elements')).size() : 0;
    Integer sentColumns = sent.get('columns') instanceof List<Object> ? ((List<Object>) sent.get('columns')).size() : 0;
    Integer storedElements = 0;
    Integer storedColumns = 0;
    if (base != null) {
      try {
        Object held = base.get(elementsField) == null ? null : JSON.deserializeUntyped((String) base.get(elementsField));
        storedElements = held instanceof List<Object> ? ((List<Object>) held).size() : 0;
      } catch (Exception unreadable) {
        storedElements = 0;
      }
      try {
        Object held = base.get(columnsField) == null ? null : JSON.deserializeUntyped((String) base.get(columnsField));
        storedColumns = held instanceof List<Object> ? ((List<Object>) held).size() : 0;
      } catch (Exception unreadable) {
        storedColumns = 0;
      }
    }
    List<Object> columnOrigins = check.get('columnOrigins') instanceof List<Object> ? (List<Object>) check.get('columnOrigins') : new List<Object>();
    List<String> said = new List<String>();
    for (String problem : found) {
      Matcher at = numbered.matcher(problem);
      String origin = null;
      if (at.find()) {
        Integer position = Integer.valueOf(at.group(2));
        if (at.group(1) == 'Element') {
          if (position <= sentElements) {
            origin = 'the structure\'s element ' + position;
          } else if (position <= sentElements + storedElements) {
            origin = 'stored element ' + (position - sentElements) + ' of ' + baseName;
          } else {
            origin = 'an element a parameter added';
          }
        } else if (position <= sentColumns) {
          origin = position <= columnOrigins.size() ? String.valueOf(columnOrigins[position - 1]) : 'the structure\'s column ' + position;
        } else if (position <= sentColumns + storedColumns) {
          origin = 'stored column ' + (position - sentColumns) + ' of ' + baseName;
        }
      }
      said.add(origin == null ? problem : origin + ': ' + problem.substring(at.end()));
    }
    System.debug('REFORM SENT ' + place + ': ' + String.join(said, ' | '));
  }
}

System.debug('REFORM DONE: ' + saved + ' saved, ' + missing + ' missing, ' + refused + ' refused, ' + edgeProblems + ' edge problems, '
  + checkedCount + ' navigator definitions checked, ' + checkProblems + ' with problems, ' + notChecked + ' not checked, '
  + othersRefused + ' other stored blueprints refused');
"""

# Anonymous Apex takes at most this many characters.
APEX_LIMIT = 32000


def apex_text(text):
    """An Apex string expression holding the text, in pieces, each escaped as a whole."""
    pieces = [text[i:i + 1000] for i in range(0, len(text), 1000)] or ['']
    return '\n  + '.join("'" + p.replace('\\', '\\\\').replace("'", "\\'") + "'" for p in pieces)


def verify_apex(entries, namespace):
    """The Apex that checks the bundle's blueprints once deployed. It carries only what it reads."""
    slim = []
    for entry in entries:
        item = {'name': entry['name']}
        if '_edges' in entry:
            item['edges'] = entry['_edges']
            item['checks'] = entry['_checks']
        slim.append(item)
    text = json.dumps({'blueprints': slim}, separators=(',', ':'), ensure_ascii=True)
    owner = 'unif.ReformBlueprints' if namespace == 'unif' else 'ReformBlueprints'
    return (APEX.replace('__PREFIX__', prefix_of(namespace))
                .replace('__BLUEPRINTS__', owner)
                .replace('__BUNDLE__', apex_text(text)))


FAILING = ('REFORM REFUSED', 'REFORM MISSING', 'REFORM EDGE ', 'REFORM NOT CHECKED', 'REFORM STOPPED')
COUNTED = r'(\d+) (missing|refused|edge problems|with problems|not checked|other stored blueprints refused)'


def read_result(path):
    """
    The REFORM lines of `sf apex run --json` output, and whether all is well. Copes with the CLI's
    warning lines before the JSON, and with the UTF-16 that PowerShell's > writes.
    """
    text = read_text(path)
    if '{' not in text:
        return [f'No JSON in {path}: {text.strip()[:300]}'], False
    data = json.loads(text[text.index('{'):])
    result = data.get('result') or {}
    if not result.get('compiled', False) and 'compiled' in result:
        problem = str(result.get('compileProblem'))
        lines = [f'Did not compile, line {result.get("line")}: {problem}']
        if re.search(r'ReformBlueprints|unif|Blueprint__mdt', problem, re.I):
            lines.append('The Apex calls ReformBlueprints.problems() and problemsOf(), which Unify has from 0.5.0: is that '
                         'installed? Where Unify is installed, write the Apex with --namespace unif; where it is source with '
                         'no namespace (Unify\'s own scratch org), with --namespace none.')
        return lines, False
    # The debug log writes a | inside a message as &#124;.
    lines = [html.unescape(m.group(1)) for m in re.finditer(r'USER_DEBUG\|\[\d+\]\|DEBUG\|(REFORM[^\n]*)', result.get('logs') or '')]
    if not result:
        lines.append(f'sf reported: {data.get("message") or data.get("name") or data}')
    if result.get('exceptionMessage'):
        lines.append(f'Stopped by an exception: {result["exceptionMessage"]} {result.get("exceptionStackTrace") or ""}'.strip())
    done = [line for line in lines if line.startswith('REFORM DONE')]
    if not done:
        lines.append('No REFORM DONE line: the run did not finish, or its log was cut off (sf prints the log at its '
                     'default level; do not lower it)')
        return lines, False
    counts = dict((what, int(n)) for n, what in re.findall(COUNTED, done[-1]))
    healthy = bool(result.get('success')) and not any(counts.values()) and not any(
        line.startswith(FAILING) or (line.startswith('REFORM SENT') and not line.endswith(': OK')) for line in lines)
    return lines, healthy


def quoted(path):
    return f'"{path}"'


def main(argv=None):
    argv = sys.argv[1:] if argv is None else argv
    if argv and argv[0] == 'apex':
        print('The apex command is gone: blueprints are custom metadata now. Write their files with files, deploy them, '
              'then check them with verify (see SKILL.md).', file=sys.stderr)
        return 2
    parser = argparse.ArgumentParser(description=__doc__.strip().splitlines()[0])
    parser.add_argument('command', choices=['check', 'files', 'verify', 'read'])
    parser.add_argument('bundle', help='the bundle (or records file); for read, the saved output of sf apex run --json')
    parser.add_argument('--stored', default='', help='blueprints the org already has, comma-separated')
    parser.add_argument('--stored-file', help='an export of the blueprint records the org already has (or a bundle of them)')
    parser.add_argument('--namespace', choices=['unif', 'none'], default='unif',
                        help='unif where Unify is installed (the default); none where it is source with no namespace')
    parser.add_argument('--out', help='files: the folder of the org\'s project the files go in (force-app/main/default); '
                                      'verify: the file to write the Apex to (UTF-8)')
    args = parser.parse_args(argv)
    if args.command == 'read':
        lines, healthy = read_result(args.bundle)
        print('\n'.join(lines))
        print('All stored and checked.' if healthy else
              'Something is missing, was refused, failed a check, or was not checked: see above.')
        return 0 if healthy else 1
    if args.command == 'files' and not args.out:
        print('files needs --out: the folder of the org\'s project the files go in, such as force-app/main/default', file=sys.stderr)
        return 1
    report = Report()
    bundle = load(args.bundle, report, 'bundle')
    stored = [s.strip() for s in args.stored.split(',') if s.strip()]
    stored_entries = []
    if args.stored_file:
        held = load(args.stored_file, Report(), 'stored') or {}
        stored_entries = [e for e in held.get('blueprints', []) if isinstance(e, dict)]
        stored += [e['name'] for e in stored_entries if isinstance(e.get('name'), str)]
    report, entries = check_bundle(bundle, stored, stored_entries, report) if bundle is not None else (report, [])
    if args.command == 'check':
        for line in report.errors + report.warnings:
            print(line)
        print(f'{len(report.errors)} errors, {len(report.warnings)} warnings; {len(entries)} blueprints: '
              + ', '.join(e['name'] for e in entries))
        return 1 if report.errors else 0
    if report.errors:
        for line in report.errors:
            print(line, file=sys.stderr)
        print('Fix the errors first (check prints them with the warnings).', file=sys.stderr)
        return 1
    if args.command == 'files':
        paths = write_files(entries, args.out, args.namespace)
        for path in paths:
            print(f'Wrote {path}')
        print('Deploy them (this contacts the org: ask first):')
        print('sf project deploy start ' + ' '.join(f'--source-dir {quoted(p)}' for p in paths) + ' --json')
        return 0
    text = verify_apex(entries, args.namespace)
    if len(text) > APEX_LIMIT:
        print(f'The Apex is {len(text)} characters, and anonymous Apex takes at most {APEX_LIMIT}: '
              'verify the bundle in parts, such as one structure at a time.', file=sys.stderr)
        return 1
    if args.out:
        with open(args.out, 'w', encoding='utf-8', newline='\n') as handle:
            handle.write(text)
    else:
        sys.stdout.write(text)
    return 0


if __name__ == '__main__':
    sys.exit(main())
