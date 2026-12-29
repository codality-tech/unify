---
name: reform-blueprints
description: Design, write, check and store Reform blueprints and navigator structures for a Salesforce org that has the Unify package (namespace `unif`). That covers forms, tables, related lists, a lookup that makes or picks its record, and a whole data model walked up and down on one screen (`reformNavigator`). Blueprints are custom metadata records (`Blueprint__mdt`), deployed with the org's source. Use it whenever the user wants a form, list, related list or record explorer built with Reform. Also use it when they mention blueprints, `Blueprint__mdt` (once `Reform_Blueprint__c` records), structures, nodes and edges, `reformPanel` or `reformNavigator`, or ask to prototype a UI over an org's objects where Unify is installed, even when they do not say "Reform".
---

# Reform blueprints and structures

Reform draws forms and tables from JSON. You write no component.

- **A blueprint** names an object and lists a form's elements and a table's columns.
- **A structure** joins blueprints into a navigator: **nodes** (places a person stands, each a
  blueprint) and **edges** (each a lookup from a child's records to its parent's). A person walks it up
  and down on one screen.

Both are records of the custom metadata type `Blueprint__mdt`. Each record is a file in the org's
project, deployed with its other source, and the components read it at run time. Before Unify 0.5.0
they were `Reform_Blueprint__c` records (see the version table).

The Unify README's Reform section is the full description. This skill is the working method, and it
covers what goes wrong without an error. **Nothing checks a blueprint when it is deployed.** The
org's own guard test checks every stored blueprint when the org's tests run, and this skill's
`verify` checks a bundle right after it is deployed, including what the navigator will send.

## Where things are called what

| | In an org with Unify installed | In Unify's own scratch org (source, no namespace) |
| --- | --- | --- |
| Custom metadata type | `unif__Blueprint__mdt` | `Blueprint__mdt` |
| Its fields | `unif__Sobject_Name__c`, `unif__Elements__c`, ... | `Sobject_Name__c`, `Elements__c`, ... |
| A blueprint's file | `customMetadata/unif__Blueprint.<name>.md-meta.xml` | `customMetadata/Blueprint.<name>.md-meta.xml` |
| The checks | `unif.ReformBlueprints.problems()`, `unif.ReformBlueprints.problemsOf(...)` | `ReformBlueprints.problems()`, ... |
| The script's `--namespace` | `unif` (the default) | `none` |
| Component in a FlexiPage | `unif:reformNavigator`, `unif:reformPanel` | chosen in the Lightning App Builder |
| Permission set a user needs | `unif__Reform` | `Reform` |

Object and field names *inside* blueprints are the org's own (`Account`, `Property__c`) and never
take `unif__`.

## Check the version first

**This version of the skill needs Unify 0.5.0 or later.** Before 0.5.0 a blueprint was a
`Reform_Blueprint__c` record, saved through a trigger that checked it, and an earlier version of this
skill stored it with anonymous Apex. This version does not support those versions of Unify: its
files and its `verify` Apex do not work there. Tell the user to upgrade.

A Unify that is older than a key **ignores the key without a word**. Find the installed version:
look in the project's `sfdx-project.json` dependencies, or ask. `sf package installed list` contacts
the org, so ask before running it.

| Needs at least | Keys and features |
| --- | --- |
| 0.2.0 (promoted) | elements, columns, filters, parameters, rules, merge fields, `reformPanel` |
| 0.3.0-1 | `create` on a lookup |
| 0.3.0-3 | the `Reform` permission set |
| 0.3.0-4 | `reformNavigator` and `Structure__c`; `open` on a column; `lookupTo` |
| 0.3.0-6 | `pick` on a lookup; a fixed value on a field no record can be given |
| 0.3.0-7 | the search box on every table |
| 0.3.0-14 | `actions` on a node (installed: Unify's own `CloneAction` and the org's own flows, not its Apex); the access lens; `reformScaffold`; picklists narrowed to the record type |
| 0.3.0-17 (promoted, release 0.3.0) | an access lens that is right where the platform's `MaxAccessLevel` is not (before it, the lens can say Full for a Financial Services Cloud branch unit the user cannot read); the navigator's lists reload after a save in one of them, and a button draws the place afresh |
| 0.4.0-1 (beta) | `showWhen` on an action; an Apex action's refusal shown in its own words |
| 0.4.0-3 (beta) | the navigator shows a record as plain values with an Edit button (no key: it is how the navigator draws); a save writes only what differs from what is stored, and nothing when nothing does. Skip 0.4.0-2, the first build of this: there a share row's place cannot be opened |
| 0.4.0-4 (promoted, release 0.4.0) | the navigator asks before a form's unsaved changes are drawn over: a move along the trail, a row opened, the place loaded again, an action (no key: it is how the navigator behaves) |
| 0.5.0-2 (promoted, release 0.5.0) | blueprints are custom metadata (`Blueprint__mdt`), deployed as files and checked by `ReformBlueprints.problems()` and `problemsOf()`; a lookup's `defaultValue` or `fixedValue` may name its record instead of giving its Id. The columns field takes 20,000 characters (it took 2,000). **Earlier versions are not supported by this version of the skill.** |
| 0.6.0-1 (beta) | `applications` on a structure (interviews: several records entered on one screen, saved together) and `application` on an edge; `ReformApplication.save` for an org's test of what one costs |
| 0.6.0-2 (promoted, release 0.6.0) | an edge's `application` may be an object with `fill`: the interview starts at the record the edge `opens` |

0.6.0-2 is the released 0.6.0 and installs anywhere, as do 0.5.0-2 (release 0.5.0), 0.4.0-4 (release 0.4.0)
and 0.3.0-17 (release 0.3.0). The builds before each are betas, which install only in scratch orgs and sandboxes. Tell the user when what they
want needs a version they do not have.

## A blueprint's name

A blueprint's name is its record's name (`DeveloperName`). It:

- starts with a letter;
- has at most 40 characters;
- holds only letters, digits and underscores;
- has no two underscores together, and none at the end.

Components and structures name a blueprint by it, in any case. The record's label is the name too.
The `label` key is something else: the label the form and table show. Another package's blueprint is
named without its namespace; where the org has one of its own by the same name, the org's own is used.

## The method

1. **Read the schema.** For every edge you need the lookup on the child and the object it points
   at. For every column that crosses a lookup you need the relationship name: `Account.Name`, or
   `Property__r.Name` for a custom lookup `Property__c`. Read the project's
   `objects/<Object>/fields/*.field-meta.xml` first (`<type>Lookup</type>` or `MasterDetail`,
   `<referenceTo>`, `<relationshipName>`). Standard objects you know, or describe
   (`sf sobject describe --sobject Case --json`). That contacts the org, so ask first.
2. **Draw it before writing it.** A node is a place a person stands: one per object, or one per
   *kind* of record when two kinds should be listed apart (open and closed deals). An edge is one
   lookup, child to parent. Where a child row only links two records (a contact role, a
   membership), the person wants the linked record, so the edge `opens` it.
3. **Write a bundle file** (below): every blueprint, and the structure, in one JSON file. Keep it in
   the project beside the files it makes. The script also reads records as an export or a query
   holds them: a list keyed by field API name (`DeveloperName`, `unif__Elements__c` as text, ...),
   or `sf data query --json` output. Old `Reform_Blueprint__c` records (named by `Api_Name__c`) are
   read too, for moving them over. Use whichever shape the project keeps; do not write a converter
   of your own.
4. **Check it offline:** `python ${CLAUDE_SKILL_DIR}/scripts/reform_bundle.py check bundle.json`. It
   reports what nothing in the org checks before a person opens the component: unknown keys, keys a
   stored record cannot hold, names that cannot be a record's name, placeholders, edges and
   `{~alias}` that name no node, and fields that are too long. It warns of a stored lookup value
   that names an ordinary record (below). For blueprints the org already has,
   add `--stored-file <an export of them>` (or an earlier bundle) or `--stored name1,name2`.
5. **Write the files:**

   ```bash
   python ${CLAUDE_SKILL_DIR}/scripts/reform_bundle.py files bundle.json --out force-app/main/default
   ```

   `--out` is the package folder of the org's project (see its `sfdx-project.json`). The files land
   in its `customMetadata` folder, where `sf project retrieve` would put them, and are part of the
   org's source from then on. Add `--namespace none` only in Unify's own scratch org. A file holds
   every key its entry has, and replaces the whole record when deployed.
6. **Deploy them.** Ask first: this contacts the org. `files` prints the command, naming each file:

   ```bash
   sf project deploy start --source-dir force-app/main/default/customMetadata/unif__Blueprint.sales_accounts.md-meta.xml ... --json
   ```

   The deployment checks only that each file is a well-formed record: a deployment of these files
   alone runs no tests. Where the org has its guard test (step 8), add
   `--test-level RunSpecifiedTests --tests BlueprintsTest` (its name): the deployment is then refused
   while a blueprint does not resolve, with the test's reasons, and nothing is stored (tried in
   Unify's scratch org, 2026-12-15).
7. **Verify them in the org.** Ask first: the `sf` step contacts the org.

   ```bash
   python ${CLAUDE_SKILL_DIR}/scripts/reform_bundle.py verify bundle.json --out reform-verify.apex
   sf apex run --file reform-verify.apex --json > reform-verify.json
   python ${CLAUDE_SKILL_DIR}/scripts/reform_bundle.py read reform-verify.json
   ```

   Write the Apex with `--out`, not `>`: in PowerShell `>` writes UTF-16, which `sf` cannot read
   (`read` copes with UTF-16 either way). Give `verify` the same `--namespace` as `files`. Run `sf`
   yourself rather than from a script of your own, so that the person sees each call that reaches
   the org. The Apex stores nothing, so it can be run as often as needed. `read` prints the `REFORM`
   lines and exits with 1 when anything is missing, was refused, failed a check or could not be
   checked:
   - each blueprint is `SAVED` (stored, and Reform finds nothing wrong), `MISSING` (the org holds no
     record of its own by that name: was its file deployed?), or `REFUSED` with Reform's reasons
     (unknown fields, rules that do not parse, bad paths, a `create` or `pick` target that is not
     stored). Any other stored blueprint with problems is listed as `REFUSED` too, marked as not in
     this bundle: the guard test fails on it as well;
   - each edge is checked against the org's schema (`EDGE`): the field exists on the child, is a
     lookup, and points at the parent's object;
   - wherever the structure adds to a stored blueprint (a node's own definition, an edge's
     `filter` or `opens` path, the `startFilter`, an action's `showWhen`), what the navigator will
     send is handed to `ReformBlueprints.problemsOf`, which lays it over the stored blueprint as the
     server does and checks the result (`SENT`). A clash with a stored element, a filter that does
     not parse (a quoted `{~alias.Id}`) or a column that does not resolve shows here. A filter is
     checked as a rule (it parses, its paths resolve), not run as SOQL.

   Fix the bundle, write the files again, deploy, and verify, until `read` says all is well. The
   `verify` Apex has run in Unify's own scratch org (`--namespace none`, 2026-12-15: the example
   bundle all well, a broken blueprint refused with its reasons), not yet where Unify is installed.
   If it does not compile, `read` prints the problem: tell the user.
8. **Give the org its guard test**, once. Look for `ReformBlueprints.problems` in the project's
   classes. If no test calls it, offer this one, in the org's own source (with its
   `BlueprintsTest.cls-meta.xml`):

   ```apex
   @IsTest
   private class BlueprintsTest {
     @IsTest
     static void everyBlueprintResolves() {
       Assert.areEqual(new Map<String, List<String>>(), unif.ReformBlueprints.problems());
     }
   }
   ```

   Every deployment that runs the org's tests then fails while a stored blueprint does not resolve,
   and says which and why. Deploying the class contacts the org: ask first. The test sees no
   ordinary data, so a lookup value given by name (below) must name a setup record.
9. **Place the component.** Use the Lightning App Builder, or a FlexiPage. The navigator takes
   `structureName` (and optionally `startNode`, `title`, `pageSize`); the panel takes
   `blueprintName`, and on a record page `parentField`.

   ```xml
   <componentInstance>
     <componentInstanceProperties><name>structureName</name><value>sales_explorer</value></componentInstanceProperties>
     <componentName>unif:reformNavigator</componentName>
     <identifier>unif_reformNavigator</identifier>
   </componentInstance>
   ```

   Users also need the `Reform` permission set (`unif__Reform`). It is enough to walk a stored
   structure and run its actions. Saving a structure from the builder (`reformScaffold`) deploys a
   record, and needs the Customize Application permission, as editing the record in Setup does.

## The bundle

```json
{
  "blueprints": [
    {
      "name": "sales_contacts",
      "sobjectName": "Contact",
      "label": "Contact",
      "pluralLabel": "Contacts",
      "elements": [
        { "width": 6, "field": { "name": "FirstName" } },
        { "width": 6, "field": { "name": "LastName", "required": true } },
        { "field": { "name": "Email" } }
      ],
      "columns": [{ "name": "Name", "open": true }, { "name": "Email" }, { "name": "Account.Name", "label": "Account" }]
    },
    {
      "name": "sales_explorer",
      "sobjectName": "Account",
      "structure": { "start": "account", "nodes": { "...": "..." }, "edges": [] }
    }
  ]
}
```

Each entry becomes one record, and its file holds every key the entry has. A stored record holds
these keys and no others:

| Key | Field | |
| --- | --- | --- |
| `name` | the record's name (`DeveloperName`) | Required and unique, in any case. The rules above. |
| `sobjectName` | `Sobject_Name__c` | Required, even on a record that only holds a structure. |
| `label`, `pluralLabel` | `Label__c`, `Label_Plural__c` | The object's own labels when left out. |
| `recordTypeDeveloperName` | `Record_Type_Developer_Name__c` | The table lists that record type only, and a new record's form is saved under it and offers its picklist values. |
| `namingField` | `Naming_Field__c` | The title field, for an object whose name field is not `Name`. |
| `iconName` | `Icon_Name__c` | An SLDS icon, `standard:account`. |
| `elements` | `Elements__c` | A JSON list, at most 20,000 characters. |
| `columns` | `Columns__c` | A JSON list, at most 20,000 characters. |
| `structure` | `Structure__c` | A JSON object, at most 131,072 characters. |

The other fields take 255 characters. The script writes the JSON keys compact.

**`filters`, `parameters`, `createable`, `updateable` and `deleteable` cannot be stored.** They exist
only in a definition sent at run time: a structure's node lays them over a stored blueprint (below).
A table placed on its own (`reformPanel` with a `blueprintName`) can still be narrowed: a field
element with a `fixedValue` filters the table, and is stamped on every record the form saves.

**A blueprint holds no Ids.** Metadata travels from org to org, and an Id belongs to one org. A
lookup's `defaultValue` or `fixedValue` can name the record instead: Reform finds the one record of
the lookup's object (the object `lookupTo` chose, or the first it points at) whose name is that
text. A new user's profile is the usual case:
`{ "field": { "name": "ProfileId", "hidden": true, "defaultValue": "Standard User" } }`.

- When no record has the name, or more than one has, the blueprint has a problem:
  `defaultValue "X" names no Profile`, or `names more than one Profile`.
- The record is looked for as the person sees records: with their sharing, and only on an object
  and name field they may read. A person who cannot see it gets the same problem. So does `verify`,
  run as whoever runs `sf`.
- **Name only setup records:** a Profile, User, Group or queue, RecordType or UserRole. The org's
  guard test is an Apex test, and a test sees no ordinary data, so the name of an Account or any
  other data record fails that test on every deployment, though the form and `verify` find it.
  `check` warns where it can tell: the lookup has `lookupTo`, or is a standard field such as
  `AccountId`. It cannot tell for a custom lookup without `lookupTo`.
- A value of 15 or 18 letters and digits is read as an Id, not as a name.
- Each value written as a name costs one query when the form is drawn.
- The placeholders of the older skill, `{{profile:Name}}` and `{{org:Field}}`, are gone, and
  `check` refuses them. Nothing takes the place of `{{org:Field}}`: write the value itself.

`${CLAUDE_SKILL_DIR}/examples/sales.json` is a whole bundle on standard objects: accounts, contacts,
open and closed deals, contact roles that open their contact, and cases. Start from it.

## A blueprint

| Key | Holds |
| --- | --- |
| `elements` | The form, in order. Each element has `width` (1 to 12 of a 12-column row; anything else is full width), `visible` (a rule), and one of `field`, `heading` or `richtext`. With none of them it is a spacer. |
| `field` | `name`, and optionally `label`, `required`, `hidden`, `defaultValue`, `fixedValue`, `createable`, `updateable`, `lookupTo`, `create`, `pick`. |
| `heading`, `richtext` | Text, as a string or `{ "content": "..." }`, with merge fields: `Owner: <b>{!Account.Owner.Name}</b>`. A heading is plain text. Rich text is drawn by `lightning-formatted-rich-text`, which removes the tags and attributes it does not allow: check a colour or a style in the browser. |
| `columns` | The table: `{ "name": "Account.Owner.Name", "label": "Owner", "open": true }`. A name crosses lookups by relationship name. With no columns the table shows the name, created and last modified. |
| `filters` (sent only) | Rules a row must meet. |
| `parameters` (sent only) | Field specs that adjust the element of that field, or add the field when there is none. |
| `createable`, `updateable`, `deleteable` (sent only) | `false` takes New, Edit or Delete away. |

**Field keys:**

- `required` overrides the schema's own setting.
- `hidden: true` keeps the field off the form. It still takes its default or fixed value.
- `defaultValue` fills a new record's field. Reform reads a value as text and turns it into the
  field's type, so `false`, `"false"`, `100` and `"100"` all work. A lookup's value is its record's
  name (above).
- `fixedValue` is a value the person cannot change:
  - it is stamped on every save;
  - the field is not drawn;
  - it also **filters the table** to rows that hold it;
  - on a field no record can be given (`IsClosed`, `UserType`), it only filters.
- `createable: false` keeps the field off a new record's form; `updateable: false` keeps it off an
  existing one's. Neither makes it read-only: it is not shown at all.
- `lookupTo` names which object the picker of a polymorphic lookup (`WhoId`) searches.
- `create: { "blueprint": "new_contact", "fill": "PersonContactId" }`: the lookup can make its
  record from that stored blueprint, saved in the same call. `fill` names the field of the new
  record that fills the lookup, when that is not its Id.
- `pick: "active_users"` (or `{ "blueprint": ... }`): the lookup can also be chosen from that stored
  blueprint's table. The table offers New there, saved on its own. Use this, not `create`, for a
  setup object such as `User`: saving one with an ordinary record is refused (`MIXED_DML_OPERATION`).

**Rules** (`visible`, `filters`, an edge's `filter`) are SOQL `WHERE` text: `=`, `!=`, `<`, `>`,
`<=`, `>=`, `LIKE`, `IN`, `NOT IN`, `INCLUDES`, `EXCLUDES`, with `AND`, `OR`, `NOT` and parentheses.
They reach through lookups (`Account.Owner.IsActive = true`), and text is in single quotes.

## A structure

```json
{
  "start": "account",
  "startFilter": "Type = 'Customer'",
  "nodes": {
    "account": { "blueprint": "sales_accounts", "label": "Account" },
    "open_deal": { "blueprint": "sales_opportunities", "label": "Open deal" },
    "closed_deal": { "blueprint": { "name": "sales_opportunities", "createable": false }, "label": "Closed deal" },
    "role": { "blueprint": "sales_contact_roles" },
    "contact": { "blueprint": "sales_contacts" }
  },
  "edges": [
    { "parent": "account", "child": "open_deal", "field": "AccountId", "filter": "IsClosed = false", "label": "Open deals" },
    { "parent": "account", "child": "closed_deal", "field": "AccountId", "filter": "IsClosed = true", "label": "Closed deals" },
    { "parent": "open_deal", "child": "role", "field": "OpportunityId", "label": "People", "opens": "contact" },
    { "parent": "account", "child": "contact", "field": "AccountId", "label": "Contacts" }
  ]
}
```

- **A node** is a stored blueprint's name, or `{ "blueprint": ..., "label": ..., "actions": [...] }`.
  The blueprint can also be a whole definition, or `{ "name": "stored_one", ...keys }` laid over a
  stored one. That is where `filters`, `parameters` and the `createable` flags go.
- **An edge down** lists the child's records whose `field` holds this record's Id. Under the hood the
  child gets that field as a fixed value, so the list holds only this record's children, New files
  the new record under it, and the field is not drawn on the child's form.
- **An edge up** shows the parent that the child's `field` points at, as a box to open, not to edit.
  Every edge goes both ways unless `"only": "down"` or `"only": "up"`.
- `label` names the list down; `labelUp` names the box up (the parent's node label when empty).
- `filter` narrows the list down. `{~account.Id}` in it is the Id of the latest `account` record on
  the trail, **filled in already quoted**: write `AccountId = {~account.Id}`, never
  `'{~account.Id}'`. Only `.Id` works. When the trail has not passed through that node, the list is
  not drawn and a note says so.
- `opens` makes a link row lead somewhere: `"opens": "contact"` goes to the record named by the
  child blueprint's column marked `open`. `{ "node": "contact", "path": "ContactId" }` instead adds
  a column `Contact.Name` and opens that. Use one way or the other: a path on top of the child's
  own `Contact.Name` column shows the name twice.
- `createable`, `updateable`, `deleteable` on an edge are laid over the child's blueprint there.
- `start` is the first node (the first listed when left out). `startFilter` narrows its list, and
  only there: at the start of the trail.
- On a record page the navigator starts at the record, at the first node whose blueprint lists it.

**Kinds:** to list one object's records apart (open and closed deals), give each kind its **own
node** and its own edge with a `filter`. If two edges join the same two nodes on the same field, the
child shows the same parent twice above it. Where you must, mark all but one `"only": "down"`.

**Actions** are buttons on a node's record. Each runs an invocable Apex method or a flow for that
record:

```json
"actions": [{ "label": "Close as lost", "type": "flow", "name": "Close_Lost", "confirm": "Close this deal as lost?" }]
```

- `recordInput` names the input that takes the record's Id; it is `recordId` when left out. The Id
  goes as text, so a flow's `recordId` variable is Text.
- `inputs` are fixed values for the other inputs.
- `namespace` is the action's package as the org sees it: `unif` for Unify's own `CloneAction`,
  none for the org's own.
- `openOutput` names an output that holds a record's Id to go to afterwards.
- `showWhen` is a filter over the node's records, written like one of a blueprint's `filters`:
  `"showWhen": "StageName != 'Closed Lost'"`. The button is drawn only on a record that meets it,
  and it is asked again each time the place is drawn. It only draws or hides the button: the flow
  must still refuse a record it should not act on, since a flow can be run from elsewhere. It takes
  no `{~alias.Id}`.

They run only from a **stored** structure, as the person.

**Have the Apex refuse with a message meant for the person.** An exception an Apex action throws,
on its own or from a flow, is shown as `<label> failed: <its message>`, without Salesforce's "An
Apex error occurred: Type:" in front. A `System` exception keeps its type. Catch a `DmlException`
and rethrow the action's own exception with `getDmlMessage(0)`, so the person reads the validation
message and not the whole DML sentence.

**Installed, Unify runs its own action and the org's flows, not the org's Apex** (checked with
0.3.0-14). Write Unify's own as
`{ "label": "Copy", "type": "apex", "namespace": "unif", "name": "CloneAction", "inputs": { "plan": "..." }, "openOutput": "copyId" }`.
An org's own autolaunched flow runs with no `namespace`. An org's own Apex `@InvocableMethod` is
refused: Salesforce does not find it from a package's code. Put it in an autolaunched flow (an
Action element) and name the flow; that was run. Tell the user when an action they want is Apex.
Another package's action is untried. In a scratch org where Unify is source, the org's own Apex is
Unify's, so `CloneAction` with no namespace runs there (`ReformActionsTest`). Installed it does not:
with no namespace it is taken for the org's own Apex and refused, so always write `"namespace": "unif"`
in a structure meant for an org where Unify is installed.

**Interviews** (`applications`, from 0.6.0) enter a record and the records under it on one screen,
saved together or not at all. An edge offers one beside its list's New:

```json
"applications": {
  "new_deal": { "label": "New deal and its people", "start": "open_deal", "steps": [
    { "node": "role", "under": "open_deal", "field": "OpportunityId", "label": "People", "least": 1 } ] } },
"edges": [
  { "parent": "account", "child": "open_deal", "field": "AccountId", "filter": "IsClosed = false",
    "label": "Open deals", "application": "new_deal" } ]
```

The deal is filed under the account, as the list's New would file it, and each role under the deal.
A role whose `ContactId` has a `create` makes its person on the same screen.

- `start` is a node, and the edge that offers the interview must have it as its child. The start
  record is filed under the place as the list's New would file it.
- On an edge with `opens`, the interview can start at the record the rows open (from 0.6.0-2):
  `"application": { "name": "onboard", "fill": { "Territory_Code__c": "Code__c" } }` gives the start's
  `Territory_Code__c` the place's `Code__c`. It is offered to whoever may make the start record, whether
  or not they may make the row; the org's own automation has to make the row from what was filled.
- Each step names a node; its blueprint draws the step's forms. `under` is an earlier step, or an
  earlier step and one of its lookups (`role.ContactId`: the record that lookup holds). `field` is
  the lookup on the step's records that takes that record's Id, and is kept off the form.
- `choose` fills a lookup with a record entered at an earlier step (`contact`), or one an earlier
  step's lookup holds (`role.ContactId`). The form offers those records by name, not a search.
  A record picked at that earlier lookup and not of the chosen lookup's object goes in as the
  record of the made object (`create`'s blueprint) whose `fill` field holds it: a Person Account
  whose `PersonContactId` is the contact picked.
- `least` is how many records a step needs under each record it is under. `name` tells two steps
  on one node apart; `label` is the step's heading.
- Steps may only refer to steps written before them, and are saved in that order. Write the
  interview in the flat form (nodes and edges): the nested form has no place for it.

The same structure can be written nested: a blueprint with `related` (children) and `lookups`
(parents), each `{ "field": ..., "blueprint": ... }` plus any edge key. Prefer nodes and edges: they
read more easily once there are more than three places.

## What fails without a word

Each of these was read from Reform's code. The offline check catches the ones marked *(check)*,
and `verify` the ones marked *(verify)*.

1. **An unknown key is ignored** *(check)*. `richText` for `richtext`, `filter` on a blueprint for
   `filters`, `visibility` for `visible`: the element becomes a spacer, or the rule disappears.
2. **A key a stored record cannot hold is lost** *(check)*: `filters`, `parameters` and the
   `createable` flags, written into a stored blueprint.
3. **Deploying checks nothing.** A blueprint naming a field that does not exist deploys, and the
   component draws what it can, with a note for the rest. The org's guard test checks every stored
   blueprint (its object, fields, rules, merge fields, columns, `create` and `pick` targets, and
   that the blueprints a structure names are stored), but only when the org's tests run *(verify:
   `REFUSED`)*. A structure's edges, `opens`, `{~alias}` and an inline node definition's fields are
   checked by neither: only by `verify` *(`EDGE` and `SENT`)* and by the navigator when a person
   opens it. An edge on a lookup to the wrong object just lists nothing. Prefer stored blueprints
   for anything with fields, so that the guard test checks them, and keep a node's overlay to
   filters, labels and flags.
4. **A key left out of a file is cleared.** A deployed file replaces the whole record. Deploy a
   blueprint from a bundle entry with no `columns`, and the columns it had are gone. An edit made in
   Setup is lost the next time the file is deployed. Keep the bundle, or its files, as the one place
   a blueprint is written. (The older skill's store kept what a left-out key held. Files do not.)
5. **A blueprint edited by hand in Setup is not checked** until the org's tests run (the guard
   test) or `verify` is run. Until then a mistake shows only where the component draws it.
6. **An overlay adds to lists** *(check when the stored blueprint is in the bundle or
   `--stored-file`; verify always)*. A node's `{ "name": "stored", "elements": [...] }` puts its
   elements *before* the stored ones, and does not replace them. Restating a stored field gives
   "already has an element". To change a stored element, send the field in `parameters`: that
   adjusts the existing element.
7. **A record made from a lookup cannot make another** *(check)*. A `create` that names a blueprint
   with a `create` of its own (itself included) is refused.
8. **A lookup value that names an ordinary record fails the guard test** *(check warns where it can
   tell)*. Reform looks the name up as the user, with sharing, in the object the lookup points at
   (`lookupTo`, else the first). The form finds the record, and so does `verify`, but the org's guard
   test sees no ordinary data: `defaultValue "Acme" names no Account`, on every deployment. Name only
   setup records (Profile, User, Group or queue, RecordType, UserRole) in a stored blueprint. A
   value that must name an ordinary record belongs in a node's `parameters`, which the guard test
   does not read (reasoned from the code, not yet tried: say so if you suggest it).
9. **`{~alias.Id}` is filled in quoted** *(check, verify)*. Quoting it again breaks the rule.
10. **`opens` with a `path` names the target's `Name` field** *(verify)*. `Case`, `Task` and share
    rows have none, so for them give `opens` the node only, and mark the child blueprint's own column
    `open` (`Cases.CaseNumber` on a case contact role).
11. **A fixed value filters, and is stamped.** Settings for a new record (`IsActive` false, a profile)
    belong in `hidden` fields with a `defaultValue`. A `fixedValue` there would also hide every row
    that does not match. The other way round, fixing `IsActive` to true to list only active users
    would also make every user created in that table active. When a table must be narrowed by a
    field that new records set differently, say so to the user rather than pick one silently.
12. **A child's lookup must hold the parent's own Id.** A Person Account's contact rows hold its
    contact's Id, not the account's, so they are not an edge down from the account.
13. **`updateable: false` hides the field on an existing record.** It does not draw it read-only.
    The navigator shows a record as plain values until Edit is pressed, but a field hidden this way
    is hidden there too.
14. **A new record's record type can be the platform's choice.** With no `recordTypeDeveloperName`
    and no `RecordTypeId` on the form, a user whose default is the master and who has several other
    record types (from permission sets) gets every active picklist value, and the platform picks the
    record type. Name one in the blueprint where the record type matters.
15. **A `showWhen` rule that cannot be read draws no button** (a misspelt field), with a note under
    the place *(check: it must be text; verify: the rule is read against the org)*.
16. **An interview with a mistake is not offered** *(check the steps' order and names; verify, and
    the guard test, the lookups)*. The navigator leaves it out and a note under the trail says why;
    the edge's list keeps only New. An interview offered from a structure given whole, not stored,
    is never drawn: it saves through the stored one.
17. **A chosen lookup offers only what is on the screen.** An interview's `choose` lists the records
    entered at the step it names, not the org's. A person already in the org is picked at a step
    whose lookup holds people (a contact role's contact) and chosen from there.

## Before finishing

- Did `check` pass, were the files deployed, and did `read` say that all is stored and checked?
- Does the org have its guard test, and do its files sit in the org's project?
- Is the installed Unify 0.5.0 or later, and does every key the user needs exist in it (the table
  above)? An interview needs 0.6.0.
- Is every table that should be narrowed narrowed: by an edge, a node's `filters`, a
  `startFilter`, or a `fixedValue` on a stored blueprint?
- Is every link row's edge given `opens`, so the person lands on the record they care about?
- Did you tell the user which component goes on which page, with which property, and which
  permission set their users need?
