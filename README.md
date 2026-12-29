# Unify

Solutions built with the Injectify framework. Each one is a working piece of an org, and together they are the framework's subscriber test: everything here compiles and runs against the installed package, through its public API only.

The repository has two halves:

- **`force-app/` is the Unify package** (unlocked, namespace `unif`, depending on Injectify): the four solutions, their sample objects and sample metadata, and `Unify`, the application they run on. Its current release is 0.6.0 (`Unify@0.6.0-2`, 2026-12-29), built on Injectify 0.4.0; before it came 0.5.0 (`Unify@0.5.0-2`, 2026-12-21), 0.4.0 (`Unify@0.4.0-4`, 2026-12-04), 0.3.0 (`Unify@0.3.0-17`, 2026-11-30), `Unify@0.2.0-1` and `Unify@0.1.0-1`. Release 0.6.0 adds interviews to Reform: several records entered on one screen and saved together (see `applications` under [Reform](#reform)); `Unify@0.6.0-1` was its beta, without an interview that starts at the record a list's rows open. Release 0.5.0 makes a stored blueprint custom metadata, `Blueprint__mdt`, in place of the rows of `Reform_Blueprint__c`, checked by an org's own test through `ReformBlueprints.problems()`; an org upgrading from 0.4.0 moves its rows itself (see [Stored blueprints are metadata](#stored-blueprints-are-metadata)). `Unify@0.5.0-1` was its beta, the same but for the builder's message when an org refuses its save. Release 0.4.0 added, in Reform's navigator: `showWhen` on an action, and an Apex action's refusal shown in its own words (see Actions on a record); a record shown as plain values with an Edit button, and every form writing only what differs from what is stored; and a question before a form's unsaved changes are drawn over. Release 0.3.0 added, in Reform: a lookup that makes its record, an Open action on lists, a row whose parent is set once, and the `Reform` permission set a user of the components needs; the navigator, `open` columns, `lookupTo`, `columnLimit` on lists, `pick` (a lookup's record chosen from a table) and a search box on every table; actions on a navigator's records (Unify's own action and the org's own flows: see Actions on a record), the access lens, and `reformScaffold` (a structure drawn from the schema). It also added `Shares`, and picklists narrowed to the record type; a copy keeps its record type only when the person copying may use it. The builds 0.3.0-1 to 0.3.0-16 were betas of 0.3.0, and 0.4.0-1 to 0.4.0-3 betas of 0.4.0: `Unify@0.4.0-1` had `showWhen` and the plain refusal, and `Unify@0.4.0-3` added the values with an Edit button and the save that writes only what differs. Do not use `Unify@0.4.0-2`, the first build of that: there a record the platform reports no access to, such as a share row, cannot be opened.
- **`subscriber/` is an org's own side**, deployed as source and never packaged: the org's entry point (`App`), example classes, the tests that check the framework's guides, and the demo.

Code in the examples below is written as it reads in this repository, without a prefix. In an org that installs the package, the solutions' names carry it: `unif.Cloner.copy(...)`, `unif.RollupHandler`, `unif__Rollup_Rule__mdt`.

Names written as text (in a rule, a plan, a format, a blueprint or a filter) are the org's own API names, as usual. A custom name that is not found as written is looked for once more among the package's own objects and fields, which is how the samples that ship with it run: their records say `Rollup_Sample_Child__c` and `Status__c != 'Closed'` in every org.

| Solution | What an org calls or uses |
| --- | --- |
| Reform | The components `reformPanel`, `reformNavigator`, `reformScaffold` and `reformShowcase`, `Blueprint__mdt` records, `ReformBlueprints.problems` and `ReformBlueprints.problemsOf` for an org's own checks, and `ReformApplication.save` with its `ReformApplication.Outcome` (from 0.6.0), for an org's test of what an interview costs |
| Rollup | `RollupHandler`, `Rollups.changed`, `Rollups.guardDelete`, `Rollups.recalculate`, `Rollups.sweep`, `RollupJobs.Nightly`, and `Rollup_Rule__mdt` records |
| Clone | `Cloner.copy`, the flow action `CloneAction`, and `Clone_Step__mdt` records |
| Import | `Importer.load`, `Importer.check`, `ImportResult`, the component `importPanel`, and `Import_Format__mdt` records with their columns |
| Shares | `Shares.of`, `Shares.IShareObject` and `Shares.GeneralException`: the share rows of any object, built and queried. Not a solution yet: the start of one |

Those Apex names are `global`. Everything else in the package is its own business and can change.

## Install

Both packages are released and install in any org. Injectify first, then Unify:

```bash
sf package install --package 04tgK000000bMZRQA2 --target-org <alias> --wait 20
sf package install --package 04tgK000000jwr3QAA --target-org <alias> --wait 20
```

The build ran the package's Apex tests in its namespace. Versions 0.1.0 and 0.2.0 have each been installed in an org of their own, and Reform has been used there as installed: `reformPanel` on an app page, drawing a form and a table for that org's own object from a stored blueprint, with a lookup, a rule and a merge field through a lookup, a save and a refused save. Rollup, Clone, Import and the Reform Showcase tab are still untried as installed. Release 0.3.0 was installed in an org with Financial Services Cloud and used there as an administrator: panels on an app page and on record pages (a record saved, and one made from a lookup with its row), the navigator over a stored structure (New and Edit in its lists, a flow as an action, the lists loading again and the button that draws the place afresh), and the access lens for a user who is not an administrator. An earlier build of 0.3.0 was clicked in a scratch org for the cases under [Actions on a record](#actions-on-a-record), and as a Standard User holding only `Reform`; on the released build, Unify's own `CloneAction` as an action and a user who is not an administrator were not clicked again. Release 0.4.0 was installed in a scratch org with Financial Services Cloud while still a beta (the same build) and clicked there as an administrator and as a user who is not one; what was clicked, and the two things clicked only where Unify is source, are under [A save writes what changed](#components). Release 0.5.0 was installed over 0.4.0 in another scratch org with Financial Services Cloud while still a beta (0.5.0-1, whose Apex is the same): the old rows stayed, that org's blueprints deployed as metadata and its tests passed, and its navigator was walked as an administrator and as a user who is not one. The released build was then installed over the beta there: its builder's message was read as installed, and `problems()` found nothing in the org's 20 blueprints. Release 0.6.0 was installed over its first beta in another scratch org with Financial Services Cloud, before it was promoted (the same build): that org's 202 tests passed, and interviews were saved there as an administrator and as a user who is not one.

> **Status:** early. Reform is rebuilt on the current framework: server side and Lightning components, both tested. Rollup and Clone are new: server side only, tested. Import is new: server side and a Lightning component, both tested.

## Reform

Forms and tables that an admin describes in a **blueprint** instead of a developer building them in a component.

A blueprint names an object and lists:

- **elements** of a form: fields, headings, rich text and spacers, each optionally shown only when a rule holds;
- **columns** of a table, which can cross lookups (`Account.Owner.Name`);
- **filters** that decide which records the table lists;
- **parameters**: field values fixed from outside, such as the account a related list belongs to. A fixed value filters the table and is stamped on every record the form saves. A field no record can be given, such as a user's `UserType`, only filters.

```json
{
  "sobjectName": "Opportunity",
  "elements": [
    { "field": { "name": "AccountId" } },
    { "width": 6, "field": { "name": "Name", "required": true } },
    { "width": 6, "field": { "name": "Amount" } },
    { "visible": "Amount > 100000", "field": { "name": "NextStep", "defaultValue": "Brief the account team" } },
    { "visible": "AccountId != null", "richtext": { "content": "Account owner: <b>{!Account.Owner.Name}</b>" } }
  ],
  "columns": [{ "name": "Name" }, { "name": "Account.Name", "label": "Account" }, { "name": "Amount" }],
  "filters": ["StageName != 'Closed Lost'"],
  "parameters": [{ "name": "StageName", "fixedValue": "Prospecting" }]
}
```

A blueprint is stored as a `Blueprint__mdt` record, sent by a component, or both: a component that sends `{ "name": "deal_form" }` plus a few keys of its own gets the stored blueprint with those keys laid over it.

### Stored blueprints are metadata

From version 0.5.0 a stored blueprint is a custom metadata record, `Blueprint__mdt` (`unif__Blueprint__mdt` in a subscriber org), not a data record. It lives in the org's source beside the objects it describes, deploys with them, reaches every sandbox, and can ship in the org's own package. Its name is the record's name (`DeveloperName`): a letter first, at most 40 letters, digits and underscores, no two underscores together and none at the end. Names are matched in any case. The fields are the keys above: `Sobject_Name__c`, `Label__c`, `Label_Plural__c`, `Naming_Field__c`, `Icon_Name__c`, `Record_Type_Developer_Name__c`, and the JSON of `Elements__c`, `Columns__c` and, for a navigator, `Structure__c`. In source, `customMetadata/unif__Blueprint.deal_form.md-meta.xml`:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<CustomMetadata xmlns="http://soap.sforce.com/2006/04/metadata" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema">
    <label>deal_form</label>
    <protected>false</protected>
    <values>
        <field>unif__Sobject_Name__c</field>
        <value xsi:type="xsd:string">Opportunity</value>
    </values>
    <values>
        <field>unif__Elements__c</field>
        <value xsi:type="xsd:string">[{"field":{"name":"Name"}},{"field":{"name":"Amount"}}]</value>
    </values>
</CustomMetadata>
```

Nothing runs when metadata is deployed, so nothing checks a blueprint then. Give the org a test of its own that does, and every deployment that runs the org's tests fails on a blueprint that does not resolve, with the reason:

```apex
@IsTest
private class BlueprintsTest {
  @IsTest
  static void everyBlueprintResolves() {
    Assert.areEqual(new Map<String, List<String>>(), unif.ReformBlueprints.problems());
  }
}
```

A deployment of blueprint files alone runs no tests: deploy them with `--test-level RunSpecifiedTests --tests BlueprintsTest` and a blueprint that does not resolve is refused with the test's reasons, and nothing is stored.

`ReformBlueprints.problems()` checks every stored blueprint (its object, fields, rules, merge fields and columns, and the blueprints a structure names) and returns what is wrong with each, by name; a blueprint of another package is named `ns__Name`. A test in the package itself would not do: an org's deployments do not run an installed package's tests. A blueprint edited by hand in Setup is not checked until the org's tests next run; until then a part that cannot be drawn shows its reason on the form. `ReformBlueprints.problemsOf(definition)` checks a definition as a component sends it, laid over the stored blueprint it names.

Metadata cannot hold an org's record Ids, so a lookup's `defaultValue` or `fixedValue` may name the record instead: `{ "field": { "name": "ProfileId", "hidden": true, "defaultValue": "Standard User" } }`. Reform finds the one record with that name in the object the lookup points at (the one `lookupTo` chose, or the first), at a query for each value written so, read as the user: a record they may not see is not found. A name that finds none or several is a problem with the element. An Id still works. Name only setup records this way, such as a profile, a user, a queue or a record type: an Apex test sees no other data, so the org's guard test fails on a blueprint that names an account or any other ordinary record.

Reform reads a blueprint with a query, which counts against the transaction's queries: `getAll()` would cut its long text off at 255 characters.

An org on 0.4.0 or earlier holds its blueprints as rows of `unif__Reform_Blueprint__c`, and upgrading does not move them: 0.5.0 no longer reads them. Before upgrading, export the rows (`sf data query` over the object's fields) and write each as a `unif__Blueprint` file under the row's name, then deploy the files once the upgrade is in. A lookup value that holds one of the org's Ids is best changed to the record's name on the way, so the file deploys to a sandbox too. The old object and its rows stay behind, unused, until an administrator deletes them (seen upgrading 0.4.0-4 to 0.5.0-1 with 20 rows).

For coding agents, [skills/reform-blueprints](skills/reform-blueprints/SKILL.md) is a skill for designing blueprints and structures, with what goes wrong without an error. Its script checks a bundle offline, writes the blueprints as metadata files to deploy, and writes the Apex that checks them once deployed: Reform's own checks, each edge against the org's schema, and what the navigator will send. In Claude Code, the repository is a plugin marketplace: `/plugin marketplace add codality-tech/unify`, then `/plugin install unify@unify`.

### A lookup that makes its record

A lookup can offer to make the record it points at instead of picking one: a new company while entering a contact, a new person while adding them to an account's contacts. The element names a stored blueprint for that record:

```json
{ "field": { "name": "AccountId", "create": { "blueprint": "new_company" } } }
{ "field": { "name": "ContactId", "create": { "blueprint": "new_person", "fill": "PersonContactId" } } }
```

- **In the form.** "New Company" (the made blueprint's label) appears beside the picker. `c-reform-panel` shows that record's own form in place of this one, and "Use this company" brings back a pill in the picker's place. Nothing is saved yet.
- **On save, both or neither.** One call writes the new record first, through its own blueprint and with the same checks, then fills the lookup from it and writes this record. A savepoint takes both back if either is refused, so a refused form leaves no record behind.
- **`fill`** is the field of the new record that fills the lookup, when that is not its Id. A Person Account fills a Contact lookup (an `AccountContactRelation`'s `ContactId`) from its `PersonContactId`, which exists only once the account is saved, so it is read back after the write.
- **Checked when the blueprint is saved.** The named blueprint must be stored and usable. Its object must be the lookup's, or `fill` must name a field of it that points at the lookup's. A record made from a lookup cannot make another, so a blueprint that names itself does not loop.
- **Only where the user may.** The offer is drawn only when the user can change the lookup and create the record.

`ReformCreateTest` covers each of these.

### A list that leads to the records its rows link

A table of junction rows (an account's contacts, a unit's customers) is a list of links: what the user wants to open is the record a row points at, not the row. A column says so with `open`:

```json
{ "name": "Contact.Account.Name", "label": "Person", "open": true }
```

- **The cell is a link** to the record the column's path reaches through its lookups: `Account.Name` opens the `AccountId` record, `Contact.Account.Name` opens the contact's account. A column with no lookup (`Name`) links to the row's own record.
- **The row's Open goes there too**: to the record of the first column marked `open`, or to the row itself when that lookup is empty. Edit and Delete still act on the row.
- **The server sends the Id with each row**, under the name the column's `opens` gives (`AccountId`), read in the same query and once however many columns ask for it.

`ReformPlanTest` and `ReformEngineTest` cover the paths and the rows, and the list's Jest tests the link and the Open.

### Searching a table

Every table has a search box above it (a host can leave it out with `hideSearch`; the navigator's record above does). Typing narrows the table, from its first page, a moment after the last key:

- **The table narrowed to the search's Ids.** The term (two characters or more) goes to one search (SOSL, through the framework's `searchQuery`, as the user) over the table's own object and over the object each column's first lookup reaches: Account for `Account.Name`, User for a member row's `BusinessUnitMember.Name` (a lookup to several objects counts for the one its element's `lookupTo` chose). It returns the Ids of at most 2,000 records. The table's own query then keeps the rows found, or whose lookup names a record found (`Id IN (...) OR AccountId IN (...)`), with every filter it already had: the blueprint's filters and fixed values, a related list's parent, a navigator edge's filter. So a list of junction rows is searched by the names of the records they link. A search that finds nothing lists nothing.
- **The search index lags.** A record made a few seconds ago may not be found yet.
- **Where the search reaches nothing** (neither the object nor any column's lookup is in the index), the term is looked for with `LIKE '%term%'` on the first text column, or else the name field. This has no lag. With neither, the term is ignored.
- A term of one character is ignored. `ReformEngineTest` covers the search, rows found through their lookups, the fallback and the filters, and the list's Jest tests the box.

### A lookup to several kinds of record

Some lookups can point at more than one object: a task's `WhoId` (a contact or a lead), a branch unit member's `BusinessUnitMemberId` (a user or a banker). The picker searches one, the first the schema lists, unless the element says which:

```json
{ "field": { "name": "WhoId", "lookupTo": "Lead" } }
```

The name is checked with the blueprint (`ReformBlueprints.problems()`, and on the form): it must be one of the objects the lookup points at, in any case, with or without a namespace.

### A lookup chosen from a table

Searching by name finds a record whose name the user knows. To see the records that may go in a lookup and choose one (the users who can join a team, say), the element names a stored blueprint whose table lists them:

```json
{ "field": { "name": "BusinessUnitMemberId", "lookupTo": "User", "pick": { "blueprint": "active_users" } } }
{ "field": { "name": "OwnerId", "pick": "active_users" } }
```

- **In the form.** "Choose from a list" appears under the picker, beside "New ..." when there is one. It opens the blueprint's table under the field, five rows a page, with its own columns and the rows its fixed values allow: those decide which records are on offer. The cursor goes to the table's search box. Clicking a row's name, or its Choose, fills the lookup and shows the record as a pill; removing the pill goes back to the picker. Close hides the table without choosing.
- **New in the table.** The table offers New wherever the user may create the object (a stored blueprint cannot switch it off yet), never Edit or Delete. The new record's form takes the place of this one, as for `create`, but it is saved there, on its own, and the lookup is filled with the saved record. It stays saved if the user then cancels this form: a user cannot be deleted, so its username is used up. That is the way to make a user from a lookup: a user is a setup object, and saving one in the same transaction as an ordinary record (a unit's member row) is refused (`MIXED_DML_OPERATION`), so `create` cannot make one. Give the user blueprint's settings as hidden defaults, not fixed values: a fixed value also filters the table, so `IsActive` fixed to `false` would list only inactive users.
- **Checked when the blueprint is saved.** The field must be a lookup, the named blueprint must be stored, and its object must be one the lookup takes, the one `lookupTo` chose when it names one.
- **Only where the user may.** The offer is drawn only when the user can change the lookup and read the table's object.
- **Not handled yet:** `fill` for a pick (a table of one object filling a lookup to another), and picking through a link row's open column: the row chosen is the lookup's record itself. A blueprint cannot pick from itself until it is stored once, since it is checked before it is saved. New in the table needs a host that shows the new record's form: `c-reform-panel` does (and so the navigator's lists do), but the navigator's form of the record it is on does not, as it does not for `create`.

`ReformPlanTest` covers the checks, `ReformEngineTest` the form, and the Jest tests of `reformEntry` and `reformPanel` the table, the choice and New.

### A whole data model on one screen

`c-reform-navigator` walks a **structure**: places (nodes, each a blueprint) and the ways between them (edges, each a lookup from a child's records to its parent's). It shows one record at a time, with its form, the records it belongs to (one per edge up) and the records that belong to it (a list per edge down, with New and Edit as the child's blueprint allows). Opening any of them moves there on the same screen, and a trail at the top goes back to any step. With no record (an app page) it starts with the start node's list; on a record page it starts at that record.

```json
{
  "start": "unit",
  "startFilter": "ParentBranchUnitId = null",
  "nodes": {
    "unit": { "blueprint": "units", "label": "Unit" },
    "member": { "blueprint": "unit_members" },
    "served": { "blueprint": "unit_customers" },
    "household": { "blueprint": { "name": "households", "pluralLabel": "Households" } },
    "account": { "blueprint": "accounts" }
  },
  "edges": [
    { "parent": "unit", "child": "unit", "field": "ParentBranchUnitId", "label": "Units under it" },
    { "parent": "unit", "child": "member", "field": "BranchUnitId", "label": "Members" },
    { "parent": "unit", "child": "served", "field": "BranchUnitId", "opens": { "node": "household", "path": "AccountId" } },
    { "parent": "household", "child": "account", "field": "Primary_Group__c", "label": "Accounts" }
  ]
}
```

- **Pure JSON; stored blueprints optional.** A node's blueprint is a stored one's name, a whole definition, or a definition laid over a stored one, as anywhere in Reform. The structure itself is handed to the component, or kept in a stored blueprint's `Structure__c` and named in the component's `structureName`. A stored structure is checked when it is saved: it must read as JSON, and every stored blueprint it names must be there.
- **Every edge goes both ways**, down from the parent and up from the child, so a blueprint can be its own child: units under units. `"only": "down"` or `"up"` keeps one.
- **Kinds** are several edges on one field, each with its own blueprint (accounts of two record types): each is a list of its own.
- **Link rows.** A child that only links two records (a membership, a customer row) says where it leads with `opens`: opening a row goes to the linked record, as that node. `path` names the lookup on the row; without it, the child blueprint's column marked `open` decides.
- **Filters that reach up the trail.** An edge's `filter` is a rule over the child's records, and `{~household.Id}` in it is the Id of the latest household on the trail. An edge that names a node the trail has not been through is not drawn, and the navigator says so.
- `createable`, `updateable` and `deleteable` on an edge are laid over the child's blueprint there.
- `label` names the list down, and `labelUp` the record up (the parent node's label when empty). The record up is shown to open, not to change, in its first two columns: its own place has its form.
- **A record is read before it is changed** (from 0.4.0-3). The record at a place is shown as plain values under its label: a lookup by its record's name, a picklist by its label, dates and amounts as the user's locale writes them. An **Edit** button opens the form, and it is there only where the server says the person may save the record. Save and Cancel go back to the values. Before it every place opens as a form.
- **Unsaved changes are asked about** (from 0.4.0-4). A form at a place may hold something typed and not saved: the record's own after Edit, or a list's New or Edit form. Going back along the trail, opening another record, loading the place again and running an action each ask first: OK goes on and loses what was typed, Cancel stays. An action says why it asks: it works on the record as it is stored.
  - Opening a form, or typing a value back, is not a change, so nothing is asked.
  - Saving the record's own form while a list's form is open leaves that form as it was typed; the place is read again around it.
  - Not asked: the form's own Cancel, and leaving the page itself (another tab, the browser's back), which is out of the navigator's reach.
  - Before 0.4.0-4 the changes were dropped without a word.
- **Lists keep up with each other.** A record saved or deleted in one list loads the place's other lists again, and the records it belongs to: what a save changes (a share a trigger made, a record that moved) may be what another list shows. The record's own form is left as it is. The button beside the trail draws the whole place afresh, for what a job or another person changed since.
- **Not handled yet:** a filter can use only a record's Id from the trail (`{~household.Id}`), not its other fields, and a child's lookup must hold the parent's own Id: a membership row's `ContactId` holds a Person Account's contact, not the account, so a person's membership rows are not an edge down from the person.

The same structure can be written nested, from the first blueprint down: a blueprint holds `related` (its children, `{ "field", "blueprint" }`) and `lookups` (its parents), and those hold their own. A blueprint met again by name is the same node.

Every form and list is Reform's own and runs as the user, so the navigator shows what the user may see and nothing else. `reformList` and `reformPanel` open rows in place for it (`openInPlace`) and on their record pages everywhere else. The component's tests are in `reformNavigator/__tests__`, and `ReformApiTest` and `ReformBlueprintsTest` cover the stored structure.

### An interview: several records on one screen

Release 0.6.0 (`Unify@0.6.0-2`) adds this. A stored structure can declare **applications**: interviews that enter a record and the records under it on one screen, saved together, all of them or none. An edge offers one beside its list's New, and it opens in the place's room, with the trail kept. Once it is saved the navigator moves to what it made, as a click on the list's new row would.

```json
"applications": {
  "onboard": {
    "label": "Onboard a company",
    "start": "company",
    "steps": [
      { "node": "person", "under": "company", "field": "AccountId", "label": "People", "least": 1 },
      { "node": "deal", "under": "company", "field": "AccountId", "label": "Deals" },
      { "node": "role", "under": "deal", "field": "OpportunityId", "label": "Contact roles",
        "choose": { "ContactId": "person" } } ] } },
"edges": [
  { "parent": "company", "child": "company", "field": "ParentId", "label": "Companies under it", "application": "onboard" } ]
```

- **Steps are nodes the structure already has**, and each node's blueprint draws its forms. `start` is the node of the one record the interview begins with, and the edge that offers it must have that node as its child: the start record is filed under the place as the list's New would file it.
- **An edge can offer one that starts at what its rows open** (from 0.6.0-2). Where the list holds link rows (`opens`), the interview can start at the record they link to, not at the row: `"application": { "name": "onboard", "fill": { "Territory_Code__c": "Code__c" } }`. No lookup of that record points at the place, so `fill` gives fields of the start the values of the place's own fields, and the org's automation makes the link row from them. It is offered to whoever may make the start record, even where the list shows them no New: use it where people may make the record and not the row. A place whose field is empty opens nothing and says so.
- **`under`** puts a step's records under the records of an earlier step, or under the record one of that step's lookups holds, written `step.Lookup`: a step after `role` written `"under": "role.ContactId"` would go under the person each contact role names, whether picked or made there. **`field`** is the lookup on the step's records that takes that record's Id; the form keeps it out of sight. A step with no field is tied to the screen only by what it chooses.
- **`choose`** fills a lookup with a record entered at an earlier step: the step's own records (`person`) or what one of their lookups holds (`role.ContactId`, the people the roles name). The form offers those records by name in place of a lookup search, beside its New button: a record made there by the name typed for it, one picked with the search by its `Name` as the UI API gives it to the user (from 0.6.0-2; 0.6.0-1 called it by the step and a number), and one with no name by the step and a number. A record made at that earlier lookup goes in as made when the chosen lookup takes its object (a Person Account made there, into a lookup to Account). A person picked there goes in as picked when the lookup takes it, and otherwise as the made object's record whose `fill` field holds it: the Person Account whose `PersonContactId` is the contact picked. No such record, or more than one, is refused.
- **`least`** is how many records a step needs under each record it is under (none when left out). The screen asks before it sends anything, and the server asks again.
- **`name`** names a step for `under` and `choose`; it is the node's name when left out, so a node used twice needs one. **`label`** is the step's heading on the screen, the blueprint's plural label when left out.
- A step may only be under, or choose from, a step written before it. The steps are saved in the order they are written, and a cycle cannot be written. `ReformBlueprints.problems()` checks all of this, so an org's guard test finds a mistake before anyone opens the screen; the screen leaves out an interview with a mistake, and says where it is.

**Saving.** Everything is written as the user, with the checks a form's save makes, under one savepoint. Each step costs the same for one record as for many: the records its lookups make go in one insert (read back in one query when the lookup takes a field of them), then the step's own records in another. A step is written so that every refused record of it is known, then everything is taken back, and each refusal is shown on its own form under the platform's or the trigger's own words. Nothing typed is lost. Checked here with values the platform refuses (an email that is not one), and as installed with a trigger's own refusal, which showed on the form of the record it was about.

`ReformApplication.save(structureName, applicationName, entered)` is `global`, so an org's own test can run a whole interview and hold what it costs its triggers. `entered` is the JSON the screen sends:

```json
{ "parameters": [ { "name": "ParentId", "fixedValue": "001..." } ],
  "records": [
    { "key": "r1", "step": "company", "values": { "Name": "Analytical Engines" } },
    { "key": "r2", "step": "person", "parent": "r1", "values": { "LastName": "Lovelace" } },
    { "key": "r3", "step": "deal", "parent": "r1", "values": { "Name": "First engine", "StageName": "Prospecting", "CloseDate": "2027-03-01" } },
    { "key": "r4", "step": "role", "parent": "r3", "values": { "ContactId": { "chosen": "r2" } } } ] }
```

A value is what a form sends: `{ "create": { ... } }` at a lookup that makes its record, `{ "chosen": "r2" }` at a chosen one.

It returns an `Outcome`: `saved`, the `startId`, and `refused`, a message for each refused record by its key. A declaration it cannot use throws, with what is wrong.

Like an action, an interview runs only from a **stored** structure: the screen sends the structure's name and the interview's, and the server reads the rest. A structure given to the navigator whole offers none.

**Not handled yet:**
- A chosen lookup offers only records entered on the screen, not records already in the org. Pick an existing person at a step whose lookup holds people (a contact role's contact), and choose them from there.
- A record made at a lookup cannot make a record at a lookup of its own (one level, as anywhere in Reform). Nesting comes from steps.
- An interview starts a new record. It does not open one that is stored, to add to it.

`ReformApplicationTest` holds the server's side, among it that a step costs the same for one record as for several, and `reformApplication/__tests__` the screen's. The example above is stored in `subscriber/` as `interview_sample` (with its four blueprints), so the org's guard test checks it, and the **Interview Sample** tab draws a navigator over it; the `Interview_Sample` permission set shows the tab.

Clicked where Unify is source, as the org's admin, on that tab (2026-12-22):
- The interview was offered beside New on "Companies under it" and on no other list. Save with no person said "People: add at least 1" and sent nothing.
- A phone number longer than its field was refused on the company's own form, with "Nothing was saved: one form says what to change." above, and nothing was kept.
- Saved whole: a company under the place, a person, a deal and a contact role whose person was chosen from the one entered above it; the navigator moved to the new company. A second interview made the role's person at its lookup ("New Person", then "Use this person").
- With something typed, the trail, the load-again button and the interview's Cancel each asked first; OK on load-again dropped the interview.
- An email the browser refuses stops the save on the screen, before the server is asked.

Clicked as installed (0.6.0-2, 2026-12-22, in another org), with an interview that starts at what the list's rows open:
- As a user who is not an admin and may not make the row: the list offered the interview and no New. A start record, two people (one new, one found by search and offered by name afterwards), a record owned by the first and a row under it naming the second were saved together, and the navigator moved to the start record.
- As the admin: a person a trigger refused was told on that person's form with nothing saved, and the corrected interview saved.

### Actions on a record

A node of a stored structure can carry `actions`: buttons on its record in the navigator, each running an invocable action (an Apex `@InvocableMethod` or a flow) for the record there.

```json
"account": { "blueprint": "accounts", "actions": [
  { "label": "Submit", "type": "flow", "name": "Submit_Account", "confirm": "Send it to the custodian?",
    "showWhen": "Status__c = 'Draft'" },
  { "label": "Copy", "type": "apex", "namespace": "unif", "name": "CloneAction",
    "inputs": { "plan": "Firm" }, "openOutput": "copyId" } ] }
```

- `type` is `apex` or `flow`, `name` is the class or the flow's API name, and `namespace` is the name's package as the org sees it: `unif` for Unify's own `CloneAction`, none for the org's own.
- `recordInput` is the input that takes the record's Id (`recordId` when left out), and `inputs` are fixed values for the others. The Id is sent as text: a flow's text `recordId` refuses an Id, and an Apex `Id` input takes text.
- `openOutput` names an output holding a record's Id, which the navigator moves to afterwards (the copy a clone made). Otherwise the place is drawn afresh, since the action may have changed the record.
- `confirm` is a question the person answers before the action runs.
- `showWhen` (from 0.4.0-1) is a filter over the node's records, written as a blueprint's `filters` are. The button is drawn only on a record that meets it. It is asked of the server each time the place is drawn, so a button that has done its work goes. An older Unify ignores the key and draws the button on every record.

An action runs only from a **stored** structure. The page sends the structure's name, the node and the label, and `ReformActions` reads the rest from the stored record, so a page cannot ask for anything else. A structure given to the navigator whole shows no buttons, and says so. The action runs as the person, for a record they can read (anything else is refused first), with what their own access allows; a flow runs by its own settings. A failure the action reports, such as an action name that does not exist, comes back as a message rather than an error. `ReformActionsTest` runs `CloneAction` this way.

**`showWhen` is a rule for the screen, not a guard.** `ReformActions` does not check it, and a flow can be run from other places than this button, so the action itself must refuse a record it should not act on. A rule the server cannot read (a field that does not exist) draws no button, and a note under the place says what the server said.

**A refusal is shown in the action's own words** (from 0.4.0-1). An Apex action refuses by throwing, and Salesforce reports `An Apex error occurred: Some.RefusedException: the message`, on its own and from a flow that called the Apex. The person is shown `Submit failed: the message`. A `System` exception keeps its type, and an error in any other shape is shown as it came. Before 0.4.0-1 the whole sentence is shown. `RefusingActionTest` in `subscriber/` holds this against the platform, through a flow and without one.

Clicked with 0.4.0-1 installed in a scratch org:
- The rule, as the org's admin and as a user who is not one (a Standard User holding `unif__Reform`): the button was drawn on a record that met it and not on one that did not, and it went as soon as its flow had changed the record.
- The refusal, as the admin only: a refusal from the org's Apex, reached through the org's flow, read `Submit to custodian failed:` and then the Apex's own message.
- A rule the server cannot read was not clicked. The server's answer to one was read in the scratch org where Unify is source (the record still comes back, with a problem that quotes the rule), and the component's tests cover what it does with that answer.

**What installed Unify can run.** Salesforce looks an action's name up from the namespace of the code that asks, so the package's code reaches less than an org's own Apex does. Checked with 0.3.0-14 installed in a scratch org, clicking each case as the org's admin:
- Unify's own `CloneAction`, written as above with `"namespace": "unif"`, made its copy.
- The org's own autolaunched flows ran, among them one that calls the org's own Apex action.
- The org's own Apex action is refused before it runs, with a message saying to call it from a flow. A probe build tried it with no namespace, an empty one and `c`, and the package's code found it in none of them, though the org's own Apex finds it.
- An action in another package is untried.

Installed, an `apex` action with no `namespace` always means the org's own, so `CloneAction` written that way is refused too. From 0.3.0-15 the message gives both ways out: add `"namespace": "unif"` for Unify's own action, or call the org's Apex from a flow. In 0.3.0-14 it names only the flow.

Where Unify is source, with no namespace, the org's own Apex is Unify's, and it runs. `ReformActionsTest` checks both cases.

### The access lens

A holder of the `Reform_Access_Lens` permission set sees **See access as** at the top of the navigator. Choose an active user, and:
- every list gets a first column, **Their access**, saying what that user can do with each row's record (Can't see, Read, Edit, Edit and delete, Full);
- the record the navigator is at says the same.

A sharing design is checked this way on the real records: does an advisor of one firm see this household, can the trust team edit it, can anyone see it who should not.

- **The record checked is the one the row opens.** A junction row is controlled by its parent, so its own access says little.
- **The answer is the platform's.** It comes from `UserRecordAccess`, two queries for each kind of record shown: one for the asker and one for the user chosen.
- **The level is what the answers reach without a gap**: read, then edit, delete, transfer and full, each only on top of the one before. `MaxAccessLevel` is not used. For a branch unit of Financial Services Cloud the platform answered All, there and in `HasAllAccess`, for a record the user could not read (seen at API 68), while its read and edit answers were right.
- **The asker sees nothing new.** Only records the asker can read are answered. Anyone without the permission is refused, and the server checks this, not the page.
- **No answer is "Not known", never "Can't see".** The platform answers for active users only, and not for some kinds of record, such as share rows.
- **The lens follows the page.** It is asked again for every page, search and user, and an answer to an earlier question is dropped.

`ReformLensTest` runs this as a user who is not an administrator. The query is written inline: the framework always selects `Id`, and `UserRecordAccess` refuses it.

### Any object on one screen

`c-reform-scaffold` (an app page, a home page or a tab) takes an object's API name and draws a navigator over a structure worked out from the schema (`ReformScaffold`). It shows the object, what it looks up to, and what looks up to it, one step or two out. Each node gets a blueprint made from its own fields: its name and required fields first as columns (four at most, a lookup shown by the name of the record it points at, under the lookup's label), and the fields a person can create on its form (twelve at most). An object that looks up to a node more than one way gets a list for each, named by its lookup (Authorization Form Consents (Consent Giver), (Related Record)). Drawing is never cached, so it shows the schema as it is now.

To keep the picture small and useful, the scaffold:
- takes at most 12 objects, and 6 objects each way from a node;
- ranks the org's own objects first, then those with a tab in an app the person can use, then by name;
- leaves out audit and system lookups (created by, owner, record type), lookups that point at several kinds of record, and history, share, feed and change-event objects;
- takes only what the person can see.

Nothing is stored until the person saves it under a name (`saveStructure`). Saving checks the structure as `problems()` would, refuses a name already taken, and deploys a `Blueprint__mdt` record through the Apex Metadata API (`Metadata.Operations.enqueueDeployment`). The deployment finishes a few seconds later; the component waits for it (`isStored`) and then says it is saved, or, after a minute, where to look (Setup, Deployment Status). Then a `c-reform-navigator` can show it by that name, and it can be edited: filters, labels, stored blueprints over its nodes, actions. To keep it in source, retrieve it like any other change made in Setup: `sf project retrieve start --metadata CustomMetadata:unif__Blueprint.accounts_around`. An org needs no setting for this: tried with 0.5.0-1 installed (an unlocked package, not security reviewed) in an org where Deploy Metadata from Non-Certified Package Versions via Apex was off, the record deployed in seconds. If a deployment is refused all the same, the component shows why and the record as a file, to add to the org's project and deploy. It is a starting point, not a finished design. `ReformScaffoldTest` draws Account.

### What the framework does here

| Reform needs | The framework provides |
| --- | --- |
| A rule written by an admin, `Amount > 100000` | `model.parseCondition(text)` turns it into a condition |
| The same kind of rule filtering a table and showing or hiding an element | One condition: compiled into the table's SOQL, evaluated in memory for the form |
| To know which fields a rule reads, so the form can react when they change | `model.compileCondition(rule).getPaths()` |
| `{!Account.Owner.Name}` in text, and columns across lookups | `model.path('Account.Owner.Name')`, then `path.getFieldValue(record)` |
| Queries with exactly the fields in use, run as the user | `model.query()`, `fields().add(paths)`, `withSharing(true)` |
| Saving and deleting as the user | `App.s.work().withSharing(true).track(record).apply()` and `purge` |
| Stored blueprints, read whole | A registered query class over the metadata type (a query, since `getAll()` cuts long text at 255 characters) |

### How it is put together

| Class | Does |
| --- | --- |
| `ReformDefinition` | Reads a blueprint from a record or a map. Knows nothing about the schema. |
| `ReformPlan` | Checks a definition against the schema: fields, rules, merge fields, columns. Mistakes become problems that say where they are; nothing throws. |
| `ReformEngine` | Computes a form or a page of a table from a plan, and saves and deletes. |
| `ReformView` | What a component receives. |
| `ReformApi` | The `@AuraEnabled` entry points: `form`, `table` and `tableWired` (each with an optional search term), `structure`, `remove`, `runAction`, `saveApplication`, `lensAllowed` and `recordAccess`, `scaffold`, `saveStructure` and `isStored`. |
| `ReformApplication` | An interview: its declaration read and checked against the structure's nodes, and every record of it saved together, or none. |
| `ReformActions` | Runs an action a stored structure writes on a node, for one record. |
| `ReformLens` | What another user can do with records the asker can read. |
| `ReformScaffold` | A structure worked out from the schema around one object, and saving it: checked, then deployed as metadata. |
| `ReformBlueprints`, `ReformBlueprintQuery` | Stored blueprints: found by name, and checked (`problems`, `problemsOf`), with the query class that reads them. |

### Components

| Component | Does |
| --- | --- |
| `c-reform-entry` | The form. Draws what the server computes, with an input to suit each field's type, and asks again when a `reactive` field changes. Fires `saved` (with the record's Id and name) and `cancel`, `createrecord` when the user asks to make a lookup's record, and `newrecord` when they ask for New in a lookup's table (`usePickedRecord` takes the saved record back). In an interview it is given `choices` (a lookup's records to choose from on the screen) and fires `entrychange`. With `view-first`, a stored record is shown as plain values with an Edit button; the navigator uses it that way. `unsaved` says whether it holds a change that is not saved, for a host about to draw over it. |
| `c-reform-list` | The table: the blueprint's columns, a page at a time, with Open (the record's page), New, Edit and Delete where the blueprint and the user's permissions allow. Fires `new` and `edit`. `openLabel` renames Open (Choose, under a lookup), and a search box narrows the rows (`hideSearch` leaves it out). |
| `c-reform-panel` | The two together. Add it to a page in the Lightning App Builder and give it a stored blueprint's API name. On a record page, also give it the lookup that points at the page's record (`AccountId`) and it becomes a related list: only that record's children, and new ones filed under it. A parent that can only be set when the row is made, such as a junction row's, is written then and left as stored on an edit. Panels on a record's page and on its children's pages let a user go down from a record to its children and theirs. The panel also shows the form of a record made from a lookup (`create`) or from a lookup's table (New, saved on its own). `unsaved` says whether a form open in it holds a change that is not saved. |
| `c-reform-navigator` | A whole data model on one screen: a structure of blueprints walked up and down, with a trail back (see above). Add it to an app page, a home page or a record page and give it the name of a stored blueprint that holds the structure. |
| `c-reform-application` | An interview's screen, which the navigator opens (see above): a form for each record, a heading for each step with Add, and one Save. Not placed on a page by itself. |
| `c-reform-scaffold` | Any object on one screen: a navigator over a structure drawn from the schema, which can be saved under a name (see above). |
| `c-reform-showcase` | Three sample blueprints to try and a navigator over accounts, their contacts and their deals, on the **Reform Showcase** tab. Assign the `Reform Showcase` permission set to see the tab. |

A component is given a blueprint as an object: a whole definition, `{ name: 'deal_form' }` for a stored one, or a stored one's name plus keys to lay over it.

A form is computed from the values a component holds and is never written until `save` is asked for, so a component can ask again after every change to a field marked `reactive`. Rules and merge fields that read through a lookup see the parent the user has just picked, not the one stored.

**A save writes what changed, and nothing when nothing did** (from 0.4.0-3). This holds for every form of a stored record, in a list's Edit as in the navigator.
- The form sends only the fields whose value differs from what is stored: a value typed and typed back is not sent. Its Save button waits until something differs. A new record's Save is always there.
- The server writes only the fields it was sent, plus any the blueprint fixes, and compares them with the stored record first. If none differs it writes nothing: no trigger runs and the record's last-modified stamp stays. Text is compared letter for letter, so a change of case is a change. The permission and required-field checks still run first.
- Before 0.4.0-3 every field the user touched was written, changed or not, and Save with nothing touched still updated the record.
- Not handled: a record someone else changed while the form was open is not noticed (only the fields this form changed are written over). Unsaved changes are asked about in the navigator only (from 0.4.0-4, see the navigator): a panel on a page of its own offers no way out of its form but Save and Cancel, and leaving the page is not caught anywhere.

Clicked with 0.4.0-2 installed in a scratch org, the build before the share-row fix. As the org's admin: records read as values (a lookup by name, a picklist by its label, checkboxes that cannot be changed), Edit opened the form with Save held back until a value was changed, and the save went back to the values; a list's Edit form held its Save back the same way. As a user who is not an admin: no Edit on two records they can open but not change, and Edit on a record they own. Dates, amounts, links and the save that writes nothing were looked at or tested where Unify is source (`ReformEngineTest`, the Showcase tab), not as installed.

With 0.4.0-3 installed there, as the admin: a share row, a membership row (its user by name, its date), a task and a custom object's record each opened as values; the share row offered no Edit.

With 0.4.0-4 installed there, the question about unsaved changes:
- As the admin: a form opened by Edit with nothing typed was left without a question. With a name typed, opening a row of a list asked, and Cancel kept what was typed. The form's own Cancel then dropped it and asked nothing. A list's New form with a name typed raised the same question from the trail. A share row still opened, with no Edit.
- As a user who is not an admin, on a record of their own: with a value typed and not saved, an action's button asked, in the action's wording, and Cancel kept the value; Save, and then the action ran. An action that refuses was shown in its own words. No Edit on a record they can open but not change.
- A list's Edit form on a page of its own (a panel, no navigator): Save held back until a value differed, lit when it did, and a save went through.
- Only where Unify is source (the Showcase tab): the question on the load-again button, and the record's own save leaving a list's open form as typed.

A picklist offers its record type's values, as the standard edit page does. The record type is the one the user picks on the form, else the record's own or the blueprint's `recordTypeDeveloperName`, else, for a new record, the user's default, and the new record is saved under it. A user whose profile's default is the master but who has one other record type from a permission set gets that one: describe and the UI API report the master as the default, yet the platform refuses the master to that user and would save under the other anyway. The values come from the UI API in the browser, because Apex sees only every active value. Where the UI API cannot answer, the form offers every active value. A value the record already holds stays on offer even when its record type does not list it.

Not handled: a user whose default is the master and who has several other record types from permission sets. The platform saves a new record under one of them without saying which, so the form offers every active value and leaves the choice to the platform. Name `recordTypeDeveloperName` in the blueprint, or put `RecordTypeId` on the form.

### Access

A user of a Reform form or table needs the `Reform` permission set (`unif__Reform` in a subscriber org), from version 0.3.0. It grants the one thing the components need, access to the Apex class `ReformApi`, and nothing else. Assign it directly or put it in a permission set group with the org's own sets, so that a later version can add to it without the org's sets changing. Without it, the panel says "You do not have access to the Apex class named 'ReformApi'". An administrator never sees that message: Author Apex opens every class. The access lens also needs `Reform_Access_Lens`, which grants the custom permission of the same name; give it to administrators and architects, not to everyone. Saving a structure from `reformScaffold` needs more: Customize Application, the permission that editing the record in Setup needs, from a profile or a permission set. Anyone else is told "Saving a structure needs the permission to customize the application, as editing it in Setup does". Whoever can write a structure decides which actions run. Reading a stored blueprint needs no permission: with 0.5.0-1 installed, a user holding a Standard User profile and `unif__Reform` (in a permission set group) walked a navigator over stored blueprints, and was refused the builder's save. Checked with 0.3.0-14 as a Standard User holding only `unif__Reform`: the navigator showed a stored structure and ran Unify's copy and the org's flows (one of them calling the org's Apex).

Reads and writes both run as the user. Reads apply sharing and field-level security, and a field or column the user cannot see is left out. Writes go through the framework's unit of work in user mode, so the platform refuses whatever the user may not do. Before that the engine checks the user's object and field permissions and their access to the record, so a refusal says what was refused, and it writes only the fields the blueprint names. A blueprint can also set `createable`, `updateable` or `deleteable` to `false`.

- **Permissions.** A user who cannot read the object is refused outright. A field the user cannot see is left out of tables and forms, and a rule or merge field that reads it comes out as if the field were empty. A field the user can see but not change is drawn read-only, and a value sent for it is ignored. `ReformAccessTest` runs each of these as a user with a minimal profile.
- **Sharing.** A record the user cannot see is not listed and cannot be opened. A record shared with them for reading opens but cannot be saved or deleted; one shared for editing can be saved but not deleted. `ReformSharingTest` runs these on `Reform_Private_Sample__c`, an object that exists for the purpose: it is shared privately, which the standard objects in a scratch org are not.

The form says whether it can be saved (`canEdit`, from 0.4.0-3), by the same checks the save makes: the object's permission, the blueprint's `updateable`, and sharing. In the navigator a record the user can open but not edit therefore shows its values and no Edit button. So does a record the platform reports no access to at all, such as a share row: it opens to be read (`ReformSharingTest`). Not handled: a form opened for editing elsewhere (a list's Edit, where the list has already left Edit out for an object the user cannot edit) does not grey itself for a record that sharing alone forbids; the save is refused with a message instead.

### Rules

Rules use SOQL's `WHERE` syntax: `=`, `!=`, `<`, `>`, `<=`, `>=`, `LIKE`, `IN`, `NOT IN`, `INCLUDES`, `EXCLUDES`, combined with `AND`, `OR`, `NOT` and parentheses. Fields can be reached through lookups: `Account.Owner.IsActive = true`.

## Rollup

Totals of child records, kept on the record their lookup points at. It is what a roll-up summary field does for a master-detail relationship, for any lookup.

A rule is a `Rollup_Rule__mdt` record, so an admin adds one in Setup and it deploys like any other metadata:

| Field | Holds |
| --- | --- |
| Child Object, Lookup Field | Whose records are rolled up, and the lookup that points at the parent: `Opportunity`, `AccountId` |
| Operation, Source Field | Count, Count Distinct, Sum, Average, Minimum or Maximum, and the child field it reads. A count needs no field; given one, it counts the children that have a value in it. |
| Parent Field | The field on the parent that receives the result |
| Filter | Optional. Which children count, in SOQL's `WHERE` syntax: `StageName = 'Closed Won' AND Amount > 0` |
| Timing | Immediate recalculates as part of the save. Queued recalculates moments later, in a job of its own. |
| Guard Parent Delete | Stops a parent from being deleted while the result is above zero |
| Active | An inactive rule is ignored |

The same rule can be written in code, which is how the tests give theirs:

```apex
new RollupRule('Open_Amount')
  .children(Opportunity.AccountId)
  .sum(Opportunity.Amount)
  .matching('IsClosed = FALSE')
  .writeTo(Account.AnnualRevenue);
```

### Wiring an object

A child object needs a trigger, and its body is the usual one line. With no domain class of its own, register `RollupHandler` for it in the org's own entry point, `App`:

```apex
trigger OpportunityTrigger on Opportunity(after insert, after update, after delete, after undelete) {
  App.s.tf().execute();
}

new Map<Type, Type>{ Opportunity.class => RollupHandler.class } // in App's trigger registry
```

The sample objects are wired the same way inside the package, on its own application (`Unify.s`), so they work as installed.

An object that already has a domain class calls `Rollups.changed(this, oldMap)` from its after-save hook and `Rollups.changed(this, null)` from its after-delete and after-undelete hooks. A parent whose deletion is guarded needs a `before delete` trigger the same way.

### What a save costs

However many children are saved and however many rules there are:

- one aggregate query for each set of rules that share a child object, lookup and filter;
- one query for the parents' present values, for each parent object;
- one update, of only the parents whose values differ.

`RollupHandlerTest` saves 200 children under three rules and counts two queries and one update. A change that cannot alter a result (no watched field changed, or the child is outside the filter before and after) costs no query at all.

When a transaction is running short of queries, an immediate rule is queued instead of run. When no job can be started, a queued rule is run at once.

### After the fact

- `Rollups.recalculate(parentIds)` recalculates every rule for those parents, now.
- `Rollups.sweep()` recalculates every rule over every parent: one batch per parent object, chained. Run it after adding a rule.
- `inj.Async.schedulable(new RollupJobs.Nightly()).run()` schedules a sweep every night at two, to correct what no trigger saw.

### What the framework does here

| Rollup needs | The framework provides |
| --- | --- |
| A filter an admin writes | `model.parseCondition(text)` |
| The same filter deciding, in a trigger, whether a changed child matters | `condition.evaluate(record)`, on the record as it is now and as it was |
| To know which fields a filter reads, so other changes are ignored | `model.compileCondition(filter).getPaths()` |
| One grouped query that serves several rules | `model.aggregateQuery()` with a function per rule, grouped by the lookup |
| The function a rule names, chosen at run time | `aggregate(inj.Enums.Aggregate, field)` |
| Two saves under one parent taking turns | `query.forUpdate(true)` on the parents, before the children are totalled |
| The children whose watched fields changed | `domain.getChangedRecords(oldMap, fields)` |
| Parents written in system mode, only where a value differs | `work().track(record).apply()` |
| A recalculation in a job of its own, batches one after another, a schedule | `inj.Async.queueable`, `queryable(...).then(...)`, `schedulable` |
| Totals that cover records the user cannot see | An application of its own, built on a scheme declared `without sharing` |
| A trigger handler any object can use | A `inj.BaseDomain` registered in the trigger registry |

### How it is put together

| Class | Does |
| --- | --- |
| `RollupRule` | A rule as plain data: API names, an operation, a filter. Read from a metadata record or built in code. |
| `RollupPlan` | A rule with its names resolved. Mistakes become problems an admin can act on: `Opportunity.StageName is not a number, so it cannot be summed or averaged`. |
| `RollupRules` | The active rules, read once per transaction at no query cost, each compiled when first needed. |
| `Rollups` | The engine: `changed`, `recalculate`, `sweep`, `guardDelete`. |
| `RollupJobs` | The queued recalculation, the sweep and its nightly schedule, as handlers for the framework's async engine. |
| `RollupScheme` | The scheme the rollup reads through, and the application built on it. |
| `RollupHandler` | The ready-made trigger handler. |

### Access

A total covers every child, whoever saves one, and is written to a parent that person may not edit. `RollupHandlerTest` shows both, with a user who can see one of a parent's two children and can only read the parent.

A query made through the framework is run by the application's scheme. A scheme with a sharing keyword of its own settles whose records are seen; one without takes the sharing of the class that built the query. The rollup has an application of its own, on a scheme declared `without sharing`, so its totals depend neither on which class happens to call it nor on the scheme the rest of the org chose. `GuideAccessTest` shows both cases.

### A rule that is wrong

A rule that cannot run is not skipped. The save that would have used it fails, and the message names the rule and what is wrong with it: a total that is silently out of date is worse than an error someone has to fix. Rules of other objects carry on.

`RollupRulesTest.everyStoredRuleCanRun` checks the rules stored in the org, so a deployment that runs the tests cannot bring in a rule that will not run.

### The sample

`Rollup_Sample_Parent__c` and `Rollup_Sample_Child__c`, with six rules between them, one for each operation. Assign the `Rollup Sample` permission set to see the **Rollup Sample Parents** tab; add children to a parent and watch its fields. Five are filled as part of the save and Kinds a moment later, since its rule is queued.

### Not handled

- A lookup that can point at more than one object (`WhatId`, `WhoId`) is refused.
- First, last and concatenated values: only what a SOQL aggregate can work out.
- A filter that reads through a lookup (`Account.Type = 'Customer'`) is honoured by the query, but a change to that related record does not recalculate anything. Only changes to the children do, until the next sweep.
- Changes no trigger sees: merged records, and data loaded with triggers switched off. A sweep corrects them.
- A filter longer than 255 characters.

The parents are read with a lock before their children are totalled, so two saves under one parent take turns, and the second totals what the first saved. A save that cannot get the lock in time fails with the platform's error.

Not tested: a parent with tens of thousands of children, the lock under real concurrent saves, and currency fields in an org with several currencies.

## Clone

Copies a record together with the records beneath it: an opportunity with its products and contact roles, a project with its tasks. A **plan** says what comes along, and an admin writes it in Setup.

A plan is a tree of `Clone_Step__mdt` records. The step with no parent starts the plan and gives it its name; each step beneath says which related records are copied too, to any depth.

| Field | Holds |
| --- | --- |
| Object | The object this step copies |
| Parent Step, Lookup Field | The step this one sits under, and the lookup that points at that step's object: `Deal`, `OpportunityId`. Both blank on the step that starts a plan. |
| Filter | Optional. Which of the related records are copied, in SOQL's `WHERE` syntax: `IsPrimary = TRUE` |
| Leave Out | Optional. Fields not to copy, separated by commas |
| Set Values | Optional. Values every copy is given, written as a condition the copy must meet: `StageName = 'Prospecting' AND Probability = 10`. A date is written as a date (`CloseDate = 2026-12-31`); a date literal such as `TODAY` is a range and is refused |
| Name Suffix | Optional. Added after the name of each copy: `(copy)` |
| Active | An inactive step is ignored, along with every step beneath it |

The same plan in code, which is how the tests give theirs:

```apex
new CloneStep('Deal').copying(Opportunity.SObjectType).suffixed('(copy)').setting('StageName = \'Prospecting\'');
new CloneStep('Deal_Roles').under('Deal', OpportunityContactRole.OpportunityId);
```

### Running one

```apex
Id copyId = Cloner.copy('Deal', opportunityId);
Map<Id, Id> copyIds = Cloner.copy('Deal', opportunityIds); // each copy's Id, by its original's
```

A flow runs one through the action **Copy a record with its related records** (`CloneAction`), so an admin can put it on a button without code.

### What gets copied

Every field the person can read and may fill in on a new record, except:

- fields the step leaves out;
- fields that must be unique;
- the owner: a copy belongs to whoever made it;
- a record type the person may not use. The copy then gets the record type a new record of theirs would get. A master record's copy always does, because the platform refuses the master to a user who has another record type.

Only the logic of that choice is tested here: the scratch org has no record types. With a record type the copier lacked, the copy used to fail on save ("Record Type ID: this ID value isn't valid for the user").

A lookup that is not the step's own still points where the original's did. A copied contact role points at the copy of its opportunity, and at the same contact as before.

### What a copy costs

One query for each step of the plan, however many records are copied, and one unit of work, which saves each object once, parents before the records that point at them. `ClonerTest` copies two accounts with their contacts, opportunities and contact roles in four queries and four saves.

### Access

The copy is made as the person asking for it, unlike a rollup:

- it holds the records they can see, and the fields they can read and may fill in;
- an object they cannot read contributes nothing;
- an object they can read but may not create stops the copy, with a message, before anything is saved;
- a record they cannot see is refused: `That Account does not exist, or you cannot see it`.

A copy is a duplicate by design, so duplicate rules that only warn are passed over. One that blocks still blocks.

### What the framework does here

| Clone needs | The framework provides |
| --- | --- |
| Children saved after their parents, each pointing at its parent's copy | `work.track(copy, lookupField, parentCopy)`: the unit of work orders the saves and fills in the lookups |
| The copy made as the user | `query.withSharing(true)` and `work().withSharing(true)` |
| A filter an admin writes | `model.parseCondition(text)` |
| Values an admin writes, checked against their fields and typed | The same parser: `StageName = 'Prospecting' AND Probability = 10` is read as a condition, and each comparison's field and value are taken from it |
| Duplicate rules that warn passed over | `work.options()`, the platform's own DML options |
| The name of any object | `model.nameField()` |

### How it is put together

| Class | Does |
| --- | --- |
| `CloneStep` | A step as plain data. Read from a metadata record or built in code. |
| `ClonePlan` | A plan with its names resolved, as a tree. Mistakes become problems that say which step they are about. |
| `ClonePlans` | The plans the org holds, read at no query cost. |
| `Cloner` | The engine: `copy`. |
| `CloneAction` | The action a flow calls. |

A plan that is wrong is refused when it is run, with what is wrong. `ClonePlansTest.everyStoredPlanCanRun` checks the stored plans, so a deployment that runs the tests cannot bring in one that will not run.

### The sample

The plan `Sample_Parent_Copy` copies a `Rollup_Sample_Parent__c` with its children that are not closed, and sets each copied child back to Open. It leaves the parent's totals out, and the Rollup solution works them out again from the copied children: `ClonerTest.theStoredSamplePlanRunsAndTheRollupsFollow` runs the two together.

### Not handled

- A lookup between two copied records that is not a step's own lookup (a task that depends on another task) still points at the original, not at its copy.
- Records that point at their own object (an account's child accounts) as a step beneath it: not tried.
- Files, notes and other records that hang off a record through a link object need a step of their own for the link.
- A name is given its suffix only where the name is one field that can be written. A contact's is not.
- There is no button yet: only the Apex calls and the flow action.

Not tested: a copy too large for one transaction.

## Import

Loads a CSV file into records. A **format** says what the file holds, and an admin writes it in Setup: no mapping screen to click through on every upload, and no script per file.

A format is an `Import_Format__mdt` record with `Import_Column__mdt` records beneath it.

| Format field | Holds |
| --- | --- |
| Object | The object the rows become |
| Operation | Create records, update records, or create or update |
| Match Field | The field that says which record a row is: `Id`, `Email`, an external Id. Any text field will do, not only an external Id. Blank for a format that only creates. |
| All Or Nothing | Checked: one row that fails stops the whole file. Unchecked: the other rows are saved. |
| Active | An inactive format cannot be run and is not offered |

| Column field | Holds |
| --- | --- |
| Format | The format the column belongs to |
| Header | The column's heading in the file; case does not matter. Blank gives every row the default. |
| Field | The field the column fills |
| Match Related By | For a lookup. A text field of the related object that the cell is matched against: `Name`. Blank when the cell holds an Id. |
| Default | Optional. The value a row takes where its cell is empty, or where the file has no such column. |
| Required | A row with nothing in this column fails |
| Position | Optional. Where the column comes when the format lists its headers. |

**A format with no columns reads the file by its headers.** A header that is a field's API name or its label fills that field, and a header like `Account.Name` fills the lookup by matching the related record on that field. Columns it cannot place are passed over and listed.

The same format in code, which is how the tests give theirs:

```apex
new ImportFormat('Contacts')
  .into(Contact.SObjectType)
  .creatingOrChanging(Contact.Email)
  .column('Email', Contact.Email)
  .column('Surname', Contact.LastName).required()
  .column('Company', Contact.AccountId, Account.Name)
  .column('Title', Contact.Title).otherwise('Member')
  .constant(Contact.LeadSource, 'Other');
```

### Running one

```apex
ImportResult done = Importer.load('Contacts', csvText);
ImportResult wouldBe = Importer.check('Contacts', csvText); // everything but the save
```

A result counts the rows created, updated and failed, lists each failure with its row number, and carries the failed rows as CSV text.

On a page, the **Import** tab (the `importPanel` component, behind the `Import` permission set) does the same: choose a format, choose a file, check it or import it. Placed on a page of its own, the component can be given one format to offer.

### Rows that fail

A row that cannot be read or saved fails by itself, and says why by row and column:

| Row | What is wrong |
| --- | --- |
| 3 | Born: "soon" is not a date; write it like 2026-01-31 |
| 5 | Company: no Account you can see has Account Name "Nowhere Ltd" |
| 6 | Company: 2 Accounts have Account Name "Twin" |
| 7 | Email: row 2 has "good@example.com" too |
| 9 | Last Name: data value too large: xxxxxxxx... (max length=80) |

The last of those is the org speaking: validation rules, triggers, required fields and duplicate rules are reported the same way.

The failed rows come back as a file: the columns they came with and one more, **Error**. Correct them and import that file; its Error column is not read. An all-or-nothing format saves no row unless every row can be saved, and still reports every row that is wrong, not only the first.

### What a cell may hold

| Field | Text it reads |
| --- | --- |
| Checkbox | true, yes, y, 1, false, no, n, 0, in any case |
| Number, currency, percent | `1234.5`, `-1234.5`, `1,234.5`; a percent may end in `%` |
| Date | `2026-01-31`, or the way the person's own locale writes a date |
| Date and time | `2026-01-31T14:30:00Z`, `2026-01-31 14:30` in the person's time zone, a date alone, or their locale's way |
| Time | `14:30` or `14:30:15` |
| Lookup | An Id, or the related record's value in the column's Match Related By field |
| Picklist | A value or its label, in any case |

- An empty cell leaves the field alone. A cell holding `#N/A` empties it.
- A comma is taken as a thousands separator only where it sits like one: `1,5` is refused, not read as 15.
- The file's separator is worked out from its first line: comma, semicolon, tab or bar. Quoted cells may hold separators, line breaks and doubled quotes.

### What an import costs

One query for each column that finds a related record, one to match the rows against existing records, one insert and one update, however many rows. `ImporterTest` loads 200 rows, half new and half existing, each with a company to find, in two queries and two saves.

One transaction takes as many rows as the org's limits allow. The component sends a longer file in parts of 200 rows, each a transaction of its own, and adds up the results. An all-or-nothing format is sent whole.

### Access

The import is made as the person asking for it, like a copy and unlike a rollup:

- rows are matched against the records they can see, and saved with their permissions;
- an object they may not create or change, or a field they may not fill in, stops the file with a message before anything is saved: `You cannot fill in Birthdate on Contacts`;
- a record they can see but may not edit fails as its own row;
- a field that can be written only on new records is left alone on the rows that update, one that can be written only on existing records is left out of the rows that create, and the result says so.

A row matched on anything but an Id is matched among the records the person can see. If the record exists and they cannot see it, a create-or-update format makes a new one.

### What the framework does here

| Import needs | The framework provides |
| --- | --- |
| The object and fields an admin names, checked | `App.s.model(name)`, `model.fieldMap()`, `model.scheme().getFieldDescribe(field)` |
| Related records found by any field, as the user | `model.query().withSharing(true)` with `iin(field, values)`: one query per column |
| Rows matched against existing records, as the user | The same query on the format's match field |
| A typed list to save | `model.spawnRecordList()` |
| The file as a header and rows, whatever its separator and quoting | `inj.CsvUtil.read(text)` |
| The text of a cell as the value its field takes, or a message a person can act on | `inj.FieldUtil.fromText(describe, text)` |
| The rows saved as the user, each passing or failing by itself | `App.s.work().withSharing(true)` with `options().optAllOrNone = false`, then `work.failureOf(record)` |
| The failed rows as a file | `inj.CsvUtil.toCsv(header, rows)` |

Reading CSV, turning text into values and reporting which records failed were not in the framework when Import was first built. Import did all three itself; building it showed the gaps, and package 0.2.7-5 closed them.

### How it is put together

| Class | Does |
| --- | --- |
| `ImportFormat` | A format as plain data. Read from metadata records or built in code. |
| `ImportPlan` | A format with its names resolved, and `layout(header)`, which fits it to one file. Mistakes become problems that say which column they are about. |
| `ImportFormats` | The formats the org holds, read at no query cost. |
| `Importer` | The engine: `load`, `check`. |
| `ImportResult` | What an import did. |
| `ImportApi` | The `@AuraEnabled` entry points: `formats`, `run`. |
| `importPanel` | The component. |

A format that is wrong is refused when it is run, with what is wrong. `ImportFormatsTest.everyStoredFormatCanRun` checks the stored formats, so a deployment that runs the tests cannot bring in one that will not run.

### The samples

- `Sample_Parents` creates `Rollup_Sample_Parent__c` records and names no columns: a file with a `Name` column is enough.
- `Sample_Children` creates or updates `Rollup_Sample_Child__c` records, matched on their name. Its Parent column finds the parent by name, and Status defaults to Open.

The Rollup solution's triggers fire as the rows are saved, so the parents' totals follow: `ImporterTest.theStoredSampleFormatsRunAndTheRollupsFollow` runs the two together. Both need the `Rollup_Sample` permission set as well, for access to the sample objects.

### Not handled

- Rows are matched on one field, which must be text or an Id. A number field, or two fields together, cannot be the match.
- Two rows of one file with the same match value: the second fails. Sent in parts, a row that repeats one from an earlier part updates the record that part made.
- Lookups that can point at more than one object (`WhatId`, `WhoId`) take Ids only.
- Address and location fields, and files.
- A number written the continental way (`1.234,5`) is refused.
- Deleting records.
- There is no flow action, and no background job: a file is loaded while the person waits.

Not tested: a file of tens of thousands of rows, the two download links (what they hold is tested; clicking them in a browser is not), and the component in any browser but Chrome.

## Shares

`Shares` works out an object's share object from the object's type, so one piece of code reads and writes the share rows of any object that has them, without a class per share table. It is the start of a sharing solution: the paths a record is shared along (a household's accounts to its advisor's team, say) come next, built on it.

```apex
Shares.IShareObject accountShares = Shares.of(Account.SObjectType);

// The account to the group, not its opportunities or cases
SObject row = accountShares.make(accountId, groupId, new Map<String, String>{
    'AccountAccessLevel' => 'Edit', 'OpportunityAccessLevel' => 'None', 'CaseAccessLevel' => 'None' });

// Where a share object has one access field, the level alone
SObject unit = Shares.of(FinancialAccount.SObjectType).make(financialAccountId, groupId, 'Edit');

List<SObject> manual = accountShares.queryOf(accountIds, 'Manual').run(); // the Manual rows of these accounts
List<SObject> toGroups = accountShares.queryTo(groupIds, null).run();      // the rows to these groups, of any cause
Id sharedId = accountShares.recordOf(manual[0]);
```

(A local named `shares` would hide the class: Apex names are case-insensitive.)

| Object | Share object | Field that names the record | Access fields |
| --- | --- | --- | --- |
| `Account` | `AccountShare` | `AccountId` | `AccountAccessLevel`, `OpportunityAccessLevel`, `CaseAccessLevel`, `ContactAccessLevel` |
| `Opportunity`, `Case`, `Contact`, `Lead`, `Individual` | `<Name>Share` | `<Name>Id` | `<Name>AccessLevel` |
| Most newer standard objects (`FinancialAccount`, `BranchUnit`, `WorkOrder`) | `<Name>Share` | `ParentId` | `AccessLevel` |
| A custom object, `Job__c` | `Job__Share` | `ParentId` | `AccessLevel` |

The share object is found by its name, and the field that names the record and the access fields are read from its fields (`token()`, `recordField()`, `accessFields()`).

- `make` sets the record, the user or group, and the levels you name, and nothing else. A level alone is refused where the share object has several access fields, so a level meant for the account is never given to its opportunities and cases as well.
- What a row gives is what you pass, never what the describe says the running user may set: a user who cannot share builds the same row as an administrator.
- The row cause is Manual unless you name another, such as an Apex sharing reason (`make(recordId, groupId, levels, 'Advisor__c')`). Manual is left off the row: a row saved without a cause is Manual.
- `queryOf` and `queryTo` select the record, the user or group, the row cause and every access field, and return an `inj.IQuery`: add conditions or a limit before `run()`. A null row cause reads every cause. Where accounts are Public Read/Write, as in a new org, `AccountShare` holds no rows at all, not even the owner's.
- `Shares.of(App.s.model(Account.SObjectType))` builds the queries through the org's own application, so its scheme runs them (an `inj.MockScheme` in a test). `Shares.of(Account.SObjectType)` uses `Unify.s`.
- `Shares.GeneralException` is thrown for an object without a share object, an access field the share object does not have, a record of another object, and an Id that is neither a user nor a group. A custom object has a share object while its default access, inside the org or to external users, is Private or Public Read Only: `Rollup_Sample_Parent__c` is Public Read Only inside and Private outside, and has one. A detail object and an activity have none.

`SharesTest` saves a Manual row on `Reform_Private_Sample__c` and reads it back by record, by group and by row cause. The scratch org has no namespace, so a share object found by name inside the package (`unif__Reform_Private_Sample__Share`) is proved only by a package build.

## Demo

`scripts/demo/` holds a demo that runs in the scratch org: a seed script, seven short anonymous Apex scripts (queries, conditions, the unit of work, partial success, Rollup, Clone, Import), a file to type into, and a runner that prints only what each script says. `Demo` (`subscriber/.../classes/demo/`) is the helper they print with: a query as SOQL and its rows as a table, and what a piece of work cost in queries and statements. See [`scripts/demo/README.md`](scripts/demo/README.md).

```bash
py scripts/demo/run.py seed
py scripts/demo/run.py 01
```

## Working on it

The Injectify package must be installed in the org first. Then both halves are deployed as source, to an org without a namespace:

```bash
sf package install --package 04tgK000000bMZRQA2 --target-org <alias> --wait 20
sf project deploy start -d force-app -d subscriber --ignore-conflicts
sf apex test run -l RunLocalTests -c
```

The package is built from `force-app/` alone, so nothing in it may name a class in `subscriber/`. The solutions reach the framework through `Unify.s`; the org's own code reaches it through `App.s`. The tests in `force-app/` cover the package by themselves.

The components have unit tests of their own, which need no org:

```bash
npm install --ignore-scripts --legacy-peer-deps
npx sfdx-lwc-jest
```
