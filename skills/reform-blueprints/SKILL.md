---
name: reform-blueprints
description: Design, write, check and store Reform blueprints and navigator structures for a Salesforce org that has the Unify package (namespace `unif`). That covers forms, tables, related lists, a lookup that makes or picks its record, and a whole data model walked up and down on one screen (`reformNavigator`). Use it whenever the user wants a form, list, related list or record explorer built with Reform. Also use it when they mention blueprints, `Reform_Blueprint__c`, structures, nodes and edges, `reformPanel` or `reformNavigator`, or ask to prototype a UI over an org's objects where Unify is installed, even when they do not say "Reform".
---

# Reform blueprints and structures

Reform draws forms and tables from JSON. You write no component.

- **A blueprint** names an object and lists a form's elements and a table's columns.
- **A structure** joins blueprints into a navigator: **nodes** (places a person stands, each a
  blueprint) and **edges** (each a lookup from a child's records to its parent's). A person walks it up
  and down on one screen.

Both are stored as `Reform_Blueprint__c` records and read by the components at run time.

The Unify README's Reform section is the full description. This skill is the working method, and it
covers what goes wrong without an error. Most mistakes in a blueprint are refused when it is saved.
Most mistakes in a structure are not, so check structures yourself.

## Where things are called what

| | In an org with Unify installed | In Unify's own scratch org (source, no namespace) |
| --- | --- | --- |
| Object | `unif__Reform_Blueprint__c` | `Reform_Blueprint__c` |
| Its fields | `unif__Api_Name__c`, `unif__Elements__c`, ... | `Api_Name__c`, `Elements__c`, ... |
| Component in a FlexiPage | `unif:reformNavigator`, `unif:reformPanel` | chosen in the Lightning App Builder |
| Permission set a user needs | `unif__Reform` | `Reform` |

The store script below works out the prefix for itself: its first line says which object it writes
to. Object and field names *inside* blueprints are the org's own (`Account`, `Property__c`) and
never take `unif__`.

## Check the version first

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

0.4.0-4 is the released 0.4.0 and installs anywhere, as does 0.3.0-17, the released 0.3.0. The builds before each, 0.3.0-1 to 0.3.0-16 and 0.4.0-1 to 0.4.0-3, are betas, which install only in scratch orgs and sandboxes. Tell the user
when what they want needs a version they do not have.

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
3. **Write a bundle file** (below): every stored blueprint, and the structure, in one JSON file. The
   script also reads blueprint records as an export holds them: a list keyed by field API name,
   with `unif__Elements__c` and the other JSON fields as text. Use whichever shape the project
   keeps; do not write a converter of your own.
4. **Check it offline:** `python ${CLAUDE_SKILL_DIR}/scripts/reform_bundle.py check bundle.json`. It
   reports what the org never will: unknown keys, keys a stored record cannot hold, edges and
   `{~alias}` that name no node, and blueprints saved in the wrong order. For blueprints the org
   already has, add `--stored-file <an export of them>` or `--stored name1,name2`.
5. **Dry-run it in the org.** Ask first: the `sf` step contacts the org.

   ```bash
   python ${CLAUDE_SKILL_DIR}/scripts/reform_bundle.py apex bundle.json --dry-run --out reform-dry.apex
   sf apex run --file reform-dry.apex --json > reform-dry.json
   python ${CLAUDE_SKILL_DIR}/scripts/reform_bundle.py read reform-dry.json
   ```

   Write the Apex with `--out`, not `>`: in PowerShell `>` writes UTF-16, which `sf` cannot read
   (`read` copes with UTF-16 either way). Run `sf` yourself rather than from a script of your own,
   so that the person sees each call that reaches the org. `read` prints the `REFORM` lines and
   exits with 1 when anything was refused, failed a check or could not be checked:
   - each blueprint is `SAVED`, or `REFUSED` with the platform's reasons (unknown fields, rules
     that do not parse, bad paths);
   - each edge is checked against the org's schema (`EDGE`): the field exists on the child, is a
     lookup, and points at the parent's object;
   - wherever the structure adds to a stored blueprint (a node's own definition, an edge's
     `filter` or `opens` path, the `startFilter`), what the navigator will send is laid over what
     the org holds and checked by Reform's own save (`SENT`). A clash with a stored element, a
     filter that does not parse (a quoted `{~alias.Id}`) or a column that does not resolve shows
     here. A filter is checked as a rule (it parses, its paths resolve), not run as SOQL.

   Everything is rolled back at the end. Fix the bundle and repeat until `read` says all is well.
6. **Store it:** the same without `--dry-run`. It updates a blueprint whose API name exists and
   inserts the rest, each in its own statement, in an order where a blueprint is saved before any
   that names it. On an update, a key in the entry is written, a key set to `null` clears its
   field, and a key left out keeps what is stored. The `SENT` checks run here too, and are rolled
   back.
7. **Place the component.** Use the Lightning App Builder, or a FlexiPage. The navigator takes
   `structureName` (and optionally `startNode`, `title`, `pageSize`); the panel takes
   `blueprintName`, and on a record page `parentField`.

   ```xml
   <componentInstance>
     <componentInstanceProperties><name>structureName</name><value>sales_explorer</value></componentInstanceProperties>
     <componentName>unif:reformNavigator</componentName>
     <identifier>unif_reformNavigator</identifier>
   </componentInstance>
   ```

   Users also need the `Reform` permission set (`unif__Reform`). It is enough to walk a stored structure and run its actions. Saving a structure (`reformScaffold`) needs create on `unif__Reform_Blueprint__c` and edit on its `Structure__c`, which `Reform` does not grant (checked with 0.3.0-14).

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

Each entry becomes one record. A stored record holds these keys and no others:

| Key | Field | |
| --- | --- | --- |
| `name` | `Api_Name__c` | Required and unique, in any case. Components name the blueprint by it. |
| `sobjectName` | `Sobject_Name__c` | Required, even on a record that only holds a structure. |
| `label`, `pluralLabel` | `Label__c`, `Label_Plural__c` | The object's own labels when left out. |
| `recordTypeDeveloperName` | `Record_Type_Developer_Name__c` | The table lists that record type only, and a new record's form is saved under it and offers its picklist values. |
| `namingField` | `Naming_Field__c` | The title field, for an object whose name field is not `Name`. |
| `iconName` | `Icon_Name__c` | An SLDS icon, `standard:account`. |
| `elements` | `Elements__c` | A JSON list, at most 20,000 characters. |
| `columns` | `Columns__c` | A JSON list, **at most 2,000 characters**: the script writes it compact. |
| `structure` | `Structure__c` | A JSON object, at most 131,072 characters. |

**`filters`, `parameters`, `createable`, `updateable` and `deleteable` cannot be stored.** They exist
only in a definition sent at run time: a structure's node lays them over a stored blueprint (below).
A table placed on its own (`reformPanel` with a `blueprintName`) can still be narrowed: a field
element with a `fixedValue` filters the table, and is stamped on every record the form saves.

**A value that differs from org to org** is written as a placeholder, which the store script fills
from the org: `{{profile:Standard User}}` is that profile's Id, and `{{org:TimeZoneSidKey}}` is a
field of the Organization record. A blueprint with one the script cannot fill is refused, with the
reason. A new user's settings are the usual case:
`{ "field": { "name": "ProfileId", "hidden": true, "defaultValue": "{{profile:Standard User}}" } }`.

`${CLAUDE_SKILL_DIR}/examples/sales.json` is a whole bundle on standard objects that stores
cleanly: accounts, contacts, open and closed deals, contact roles that open their contact, and
cases. Start from it.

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
  field's type, so `false`, `"false"`, `100` and `"100"` all work.
- `fixedValue` is a value the person cannot change:
  - it is stamped on every save;
  - the field is not drawn;
  - it also **filters the table** to rows that hold it;
  - on a field no record can be given (`IsClosed`, `UserType`), it only filters (0.3.0-6).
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

**Actions** (from 0.3.0-14) are buttons on a node's record. Each runs an
invocable Apex method or a flow for that record:

```json
"actions": [{ "label": "Close as lost", "type": "flow", "name": "Close_Lost", "confirm": "Close this deal as lost?" }]
```

- `recordInput` names the input that takes the record's Id; it is `recordId` when left out. The Id
  goes as text, so a flow's `recordId` variable is Text.
- `inputs` are fixed values for the other inputs.
- `namespace` is the action's package as the org sees it: `unif` for Unify's own `CloneAction`,
  none for the org's own.
- `openOutput` names an output that holds a record's Id to go to afterwards.
- `showWhen` (from 0.4.0-1) is a filter over the node's records, written like one of a blueprint's
  `filters`: `"showWhen": "StageName != 'Closed Lost'"`. The button is drawn only on a record that
  meets it, and it is asked again each time the place is drawn. It only draws or hides the button:
  the flow must still refuse a record it should not act on, since a flow can be run from elsewhere.
  It takes no `{~alias.Id}`.

They run only from a **stored** structure, as the person.

**Have the Apex refuse with a message meant for the person.** From 0.4.0-1 an exception an Apex
action throws, on its own or from a flow, is shown as `<label> failed: <its message>`, without
Salesforce's "An Apex error occurred: Type:" in front. A `System` exception keeps its type. Catch a
`DmlException` and rethrow the action's own exception with `getDmlMessage(0)`, so the person reads
the validation message and not the whole DML sentence.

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

The same structure can be written nested: a blueprint with `related` (children) and `lookups`
(parents), each `{ "field": ..., "blueprint": ... }` plus any edge key. Prefer nodes and edges: they
read more easily once there are more than three places.

## What fails without a word

Each of these was read from Reform's code. The offline check catches the ones marked *(check)*,
and the dry-run the ones marked *(dry-run)*.

1. **An unknown key is ignored** *(check)*. `richText` for `richtext`, `filter` on a blueprint for
   `filters`, `visibility` for `visible`: the element becomes a spacer, or the rule disappears.
2. **A key a stored record cannot hold is lost** *(check)*: `filters`, `parameters` and the
   `createable` flags, written into a stored blueprint.
3. **Saving a structure checks almost nothing.** It checks that the JSON parses and that every
   stored blueprint it names exists. Edges, `opens`, `{~alias}` and an inline node definition's
   fields are checked only when a person opens the navigator. An edge on a lookup to the wrong
   object just lists nothing *(dry-run: `EDGE` and `SENT`)*. Prefer stored blueprints for anything
   with fields, so the save checks them, and keep a node's overlay to filters, labels and flags.
4. **An overlay adds to lists** *(check when the stored blueprint is in the bundle or
   `--stored-file`; dry-run always)*. A node's `{ "name": "stored", "elements": [...] }` puts its
   elements *before* the stored ones, and does not replace them. Restating a stored field gives
   "already has an element". To change a stored element, send the field in `parameters`: that
   adjusts the existing element.
5. **Order of saving** *(check)*. A blueprint named by `create`, `pick` or a structure must be stored
   in an earlier statement than the one that names it; the store script orders them. A blueprint
   cannot `pick` from itself until it has been stored once.
6. **`{~alias.Id}` is filled in quoted** *(check, dry-run)*. Quoting it again breaks the rule.
7. **`opens` with a `path` names the target's `Name` field** *(dry-run)*. `Case`, `Task` and share
   rows have none, so for them give `opens` the node only, and mark the child blueprint's own column
   `open` (`Cases.CaseNumber` on a case contact role).
8. **A fixed value filters, and is stamped.** Settings for a new record (`IsActive` false, a profile)
   belong in `hidden` fields with a `defaultValue`. A `fixedValue` there would also hide every row
   that does not match. The other way round, fixing `IsActive` to true to list only active users
   would also make every user created in that table active. When a table must be narrowed by a
   field that new records set differently, say so to the user rather than pick one silently.
9. **A child's lookup must hold the parent's own Id.** A Person Account's contact rows hold its
   contact's Id, not the account's, so they are not an edge down from the account.
10. **`updateable: false` hides the field on an existing record.** It does not draw it read-only.
    (From 0.4.0-3 the navigator shows a record as plain values until Edit is pressed, but a field
    hidden this way is hidden there too.)
11. **A new record's record type can be the platform's choice.** With no `recordTypeDeveloperName`
    and no `RecordTypeId` on the form, a user whose default is the master and who has several other
    record types (from permission sets) gets every active picklist value, and the platform picks the
    record type. Name one in the blueprint where the record type matters.
12. **`showWhen` on an older Unify draws the button on every record** (before 0.4.0-1 the key is
    ignored). On 0.4.0-1 a rule that cannot be read (a misspelt field) draws no button, with a note
    under the place *(check: it must be text; dry-run: the rule is read against the org)*.

## Before finishing

- Did `check` pass, and did `read` say that the dry run saved and checked everything?
- Does every key the user needs exist in the installed Unify version (the table above)?
- Is every table that should be narrowed narrowed: by an edge, a node's `filters`, a
  `startFilter`, or a `fixedValue` on a stored blueprint?
- Is every link row's edge given `opens`, so the person lands on the record they care about?
- Did you tell the user which component goes on which page, with which property, and which
  permission set their users need?
