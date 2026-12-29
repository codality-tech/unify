# CLAUDE.md

Guidance for Claude Code when working in this repository.

## What this is

**Unify**: solutions built with the Injectify framework, and the framework's subscriber test. Everything here compiles and runs against the installed package through its public API only. `README.md` describes the solutions: Reform (forms and tables from blueprints), Rollup (totals over lookups, from metadata rules), Clone (a record copied with the records beneath it, from metadata plans) and Import (CSV files loaded into records, from metadata formats).

The framework's source is the sibling repository `../injectify`. Its package is installed here under the namespace `inj`.

The repository has two halves. **`force-app/` is the Unify package** (unlocked, namespace `unif`, depends on Injectify; current release 0.6.0, `Unify@0.6.0-2`, `04tgK000000jwr3QAA`, promoted 2026-12-29 on `Injectify@0.4.0-1`; before it release 0.5.0, `Unify@0.5.0-2`, `04tgK000000jlFhQAI`, promoted 2026-12-21, then release 0.4.0, `Unify@0.4.0-4`, `04tgK000000e1obQAA`, promoted 2026-12-04, then release 0.3.0, `Unify@0.3.0-17`, `04tgK000000d429QAA`, promoted 2026-11-30, then `Unify@0.2.0-1`, `04tgK000000bMcfQAE`, promoted 2026-11-20, and the first release `Unify@0.1.0-1`, promoted 2026-11-18; `Unify@0.5.0-1` (`04tgK000000glovQAA`, built 2026-12-15 with tests run, 98% coverage, beta, not promoted) is the first build where blueprints become custom metadata (`Blueprint__mdt`) and `Reform_Blueprint__c`, its trigger, tab and layout are gone, with two new `global` methods. It was installed over 0.4.0-4 in another org: the old rows stayed, that org's 20 blueprints deployed as metadata and its 199 tests passed, its navigator was walked as an admin and as a user who is not one, and the builder's save deployed (that user was refused). `Unify@0.5.0-2` (`04tgK000000jlFhQAI`, built 2026-12-21 with tests run, 98% coverage, **promoted the same day as release 0.5.0**) is 0.5.0-1 with one change, in `reformScaffold`'s markup: a refused save no longer tells the person to turn on an Apex setting. It was installed over 0.5.0-1 in another org with Financial Services Cloud (not the one where the builder's save was tried), where the installed markup was read and `problems()` found nothing in its 20 blueprints; its tests were not run again and the builder was not clicked there. `Unify@0.6.0-1` (`04tgK000000jwCjQAI`, built 2026-12-22 with tests run, 97% coverage, beta, not promoted) adds the interview (`applications` on a structure, `ReformApplication.save`, `c-reform-application`). `Unify@0.6.0-2` (`04tgK000000jwr3QAA`, built 2026-12-22 with tests run, 97% coverage, **promoted 2026-12-29 as release 0.6.0**; installed in another org, whose 202 tests passed and where interviews were saved as its admin and as a user who is not one) lets an edge offer an interview that starts at the record its rows open (`fill`), and names a searched person in the choices; the next build is 0.6.1-1; a change that adds a blueprint key or a `global` moves the middle number, anything less the last, and a build with a patch number is still untried on this Dev Hub; 0.3.0's betas were `Unify@0.3.0-1` (`04tgK000000bWNVQA2`), `Unify@0.3.0-2` (`04tgK000000bWYnQAM`, the same plus the fix for a set-once parent) and `Unify@0.3.0-3` (`04tgK000000bX6fQAE`, the same plus the `Reform` permission set), built 2026-11-22 with Reform's lookup `create` and the list's Open action, not promoted; each installed in one org besides this one, where `reformPanel` was used on an app page with a stored blueprint; the other solutions are untried as installed). Then `Unify@0.3.0-4` (`04tgK000000bmKDQAY`) and `Unify@0.3.0-5` (`04tgK000000bmNRQAY`, the same plus `columnLimit` on the list), both built 2026-11-24 with Reform's navigator, `open` columns and `lookupTo`, both betas. 0.3.0-5 is installed in another org, where the navigator and the onboarding panels were driven in a browser. `Unify@0.3.0-6` (`04tgK000000bmqTQAQ`, built 2026-11-24, beta) adds `pick` (a lookup's record chosen from a stored blueprint's table, and New there saved on its own, which is how an inactive user is made from a member lookup) and lets a fixed field no record can be given (`UserType`) filter a table without breaking the form. `Unify@0.3.0-7` (`04tgK000000bn4zQAA`, built 2026-11-24, beta) adds the search box on every table: SOSL Ids through `searchQuery`, then `Id IN` within the table's own filters, or a `LIKE` where the object is not searchable. `Unify@0.3.0-8` (`04tgK000000bn6bQAA`, built 2026-11-24, beta) also searches the object each column's first lookup reaches, so a junction row is found by its linked record's name (`Id IN (...) OR AccountId IN (...)`). `Unify@0.3.0-14` (`04tgK000000cpr7QAA`, built 2026-11-29 with tests run, 98% coverage, beta) adds actions on a navigator's records (`ReformActions`, invocable actions written in a stored structure; installed, Unify's own `CloneAction` and the org's own flows run, and the org's own Apex is refused; `Unify@0.3.0-12`, `04tgK000000cpMTQAY`, ran only Unify's own action, by its bare name), the access lens (`ReformLens`, the `Reform_Access_Lens` permission set and custom permission), `c-reform-scaffold` (`ReformScaffold`, a structure drawn from the schema), `Shares` (moved from Injectify before it was released there), picklists narrowed to the record type (`reformEntry` reads the UI API; `ReformView.Form.recordTypeId` is the record's own, or for a new record the one its save stamps) and a Clone copy that keeps its record type only when the copier may use it. `Unify@0.3.0-15` (`04tgK000000d31FQAQ`, built 2026-11-30 with tests run, 98% coverage, beta) is 0.3.0-14 with one change: the refusal of an `apex` action with no namespace also says to add `"namespace": "unif"` for Unify's own action. `Unify@0.3.0-17` (`04tgK000000d429QAA`, built 2026-11-30 with tests run, 98% coverage, **promoted the same day as release 0.3.0**; installed in another org, where the panels and the navigator were driven in a browser) adds two things found by using Reform there: the access lens works out a level from the `Has*Access` answers and no longer from `MaxAccessLevel` (for a branch unit of Financial Services Cloud the platform answered All for a record the user could not read), and in the navigator a record saved or deleted in one list loads the place's other lists again, with a button that draws the place afresh. `Unify@0.3.0-16` (`04tgK000000d3qrQAA`) has the navigator change without the lens fix. `Unify@0.4.0-1` (`04tgK000000dScLQAU`, built 2026-12-01 with tests run, 98% coverage, beta, not promoted; installed in another org, where the rule was clicked as its admin and as a user who is not one, and the refusal as its admin) adds `showWhen` on a navigator's action (the button is drawn only on a record that meets the filter) and shows an Apex action's refusal as its own message, without Salesforce's "An Apex error occurred: Type:" before it. `Unify@0.4.0-2` (`04tgK000000dTgTQAU`, built 2026-12-01 with tests run, 98% coverage, beta, not promoted; installed in another org and clicked there as its admin and as a user who is not one) has the navigator show a record as plain values with an Edit button where the person may save it (`reformEntry`'s `view-first`, `ReformView.Form.canEdit`, `ReformApi.formWithNames`), has every form of a stored record send and write only what differs from what is stored, and adds a navigator sample to the Showcase tab. It has a fault: its form refuses a record the platform reports no access to, such as a share row, so that place cannot be opened. `Unify@0.4.0-3` (`04tgK000000dTtNQAU`, built 2026-12-01 with tests run, 98% coverage, beta, not promoted; installed in another org, where a share row, a member row, a task and a custom object's record were opened as its admin) is 0.4.0-2 with that fixed: such a record opens to be read, with no Edit. `Unify@0.4.0-4` (`04tgK000000e1obQAA`, built 2026-12-04 with tests run, 98% coverage, **promoted the same day as release 0.4.0**) is 0.4.0-3 plus the navigator's question before unsaved changes are drawn over (`reformEntry.unsaved`, `reformPanel.unsaved`, `reformNavigator.mayLose`); no Apex changed. It is installed in another org, where the question was clicked as its admin and as a user who is not one: before a row was opened, from the trail with a list's New form open, and before an action ran; the load-again button and the save that leaves a list's form alone were clicked only here, on the Showcase tab. The numbers 0.3.0-9 to -11 and -13 went to test builds from a local branch. **`subscriber/` is an org's own side**: source only, never packaged. In the scratch org both are deployed as source with no namespace, so neither side writes a `unif.` prefix.

| Need | Where |
| --- | --- |
| Every global type and method signature | `../injectify/docs/documentation/package_api.apex` |
| Guides (extension, query, work, async, testing) | `../injectify/docs/documentation/` |
| Framework source, when a signature is not enough | `../injectify/force-app/classes/` |

Read the API file before writing framework code. Do not guess at method names, and do not copy the documentation into this repository.

## Layout

```
force-app/main/default/     THE PACKAGE
  classes/            Unify (the application the solutions run on); Naming (finds a written object or field name)
  classes/reform/     Reform's server side and its tests
  classes/rollup/     Rollup's engine and its tests
  classes/clone/      Clone's engine and its tests
  classes/import/     Import's engine and its tests
  classes/share/      Shares (an object's share rows, worked out from its type) and its test
  lwc/                reformEntry, reformList, reformPanel, reformNavigator, reformApplication, reformScaffold, reformShowcase, importPanel
                      (each with __tests__); reformLens (a module the lists and navigator share)
  objects/            Blueprint__mdt (stored blueprints, as metadata); Reform_Private_Sample__c (privately shared, for tests);
                      Rollup_Rule__mdt; Rollup_Sample_Parent__c and Rollup_Sample_Child__c; Clone_Step__mdt;
                      Import_Format__mdt and Import_Column__mdt
  customMetadata/     The six sample rollup rules, the two steps of the sample clone plan, and the two
                      sample import formats with their columns
  triggers/           RollupSampleChildTrigger, RollupSampleParentTrigger
  permissionsets/     Import, Reform (what a user of the Reform components needs), Reform_Access_Lens, Reform_Showcase, Rollup_Sample
  customPermissions/  Reform_Access_Lens (checked by ReformLens before it answers)

skills/reform-blueprints/   A Claude Code skill: designing, checking and storing Reform blueprints and
                            structures. scripts/reform_bundle.py checks a bundle offline, writes the
                            blueprints as metadata files, writes the Apex that checks them once deployed
                            (and what the navigator will send), and reads sf's result; test_reform_bundle.py tests it
.claude-plugin/             The repository as a Claude Code plugin and marketplace (claude plugin validate .)

subscriber/main/default/    AN ORG'S OWN SIDE (source only)
  classes/            App (the org's entry point), Accounts, ExampleService, Scheme30/50/64,
                      BypassTriggers (the trigger switch an administrator assigns),
                      RefusingAction (an invocable action that always refuses; its test holds what a
                      navigator's button then tells the person, against the platform's own wording)
  classes/guides/     Tests that run the statements the framework's guides make
  classes/demo/       Demo, the print helper the demo scripts use
  flows/              Refusing_Action (an org's flow that calls the org's Apex, as a button needs
                      where Unify is installed)
  customMetadata/     Blueprint.refusals (the structure RefusingActionTest's navigator uses), and
                      Blueprint.interview_sample with its four blueprints (the README's interview example);
                      all checked by BlueprintsTest, the guard an org writes
  flexipages/, tabs/  Interview_Sample: a navigator over interview_sample, to click the interview
  permissionsets/     Interview_Sample shows that tab (assign it to whoever clicks it)
  triggers/           AccountTrigger
  customPermissions/  Bypass_Triggers, with a permission set of the same name
```

## Rules for the package

- **Nothing in `force-app/` names a class in `subscriber/`.** The package is built from `force-app/` alone. The solutions reach the framework through `Unify.s`, never `App.s`.
- **`global` is the promise.** An org calls only what the README's table lists: `RollupHandler`, `Rollups` (`changed`, `guardDelete`, `recalculate`, `sweep`), `RollupJobs.Nightly`, `Cloner.copy`, `CloneAction`, `Importer` (`load`, `check`), `ImportResult`, `Shares` (`of`, `IShareObject`, `GeneralException`), `ReformBlueprints` (`problems`, for the org's guard test, and `problemsOf`, for the reform-blueprints skill), `ReformApplication` (`save` and its `Outcome`, from 0.6.0, for an org's test of what an interview costs). Add a `global` when an org needs one; do not widen a class because it is convenient. `ReformBlueprints`, `ReformBlueprintQuery` and `RollupHandler` are `global` because the framework has to construct them.
- The package's own objects are wired in `Unify`: the blueprint's query and domain classes, and `RollupHandler` for the two sample objects. Their triggers call `Unify.s.tf().execute()`.
- A query the framework cannot express is written inline with a comment saying why, between `// code-analyzer-suppress(pmd:InjectifyInlineQuery)` and `// code-analyzer-unsuppress(pmd:InjectifyInlineQuery)`. The two in the package: `ReformLens` and `ReformEngine.access` read `UserRecordAccess`, which refuses `Id`, and the framework (0.4.0) always selects it.
- **Check before finishing:** `sf code-analyzer run --rule-selector Injectify --workspace force-app --workspace subscriber --view detail` (local; no org) reports any other inline query or save outside tests and scheme classes. `code-analyzer.yml` loads the rules from `../injectify`, so that repository must be checked out beside this one. The command exits 1 even when it finds nothing: read its summary.
- **A name that arrives as text goes through `Naming`**: `Naming.model(app, name)`, `Naming.field(model, name)`, and `Naming.inText(model, text)` for a filter or a dotted path before the framework parses it. Inside the package Unify's own objects and fields are `unif__...`, and the framework, in its own namespace, finds them by full name only; `Naming` tries a custom name as written and then with the package's namespace. Do not call `app.model(text)` or `model.fieldMap().get(text)` on a written name.
- **A packaged test never spells a custom API name in what it expects.** Messages, permissions and generated SOQL carry the namespace in a build: write `String.valueOf(Rollup_Sample_Child__c.SObjectType)` and `field.getDescribe().getName()`. Names a test *gives* as text (a filter, a blueprint) can stay bare; that is what `Naming` is for. None of this shows in the scratch org, which has no namespace: only a package build proves it.
- **The package's code finds invocable actions differently from an org's code.**
  - It finds its own action by the bare name only, in a package build and as installed. Under `unif` (three arguments, or `unif__CloneAction`) it is "not found", although an org's own Apex finds it that way. So a structure writes Unify's own as an org sees it, `"namespace": "unif"`, and `ReformActions` drops the namespace when it is the code's own (`OWN_NAMESPACE`, from the class's type name; `ReformActionsTest` checks it against describe).
  - It finds an org's own flow only with three arguments and an empty namespace (null and two arguments are "not found"), and a flow's text input refuses an Id, so the Id goes as text; an Apex `Id` input takes text.
  - It finds no Apex action of the org's own in any form tried (empty, null, bare, `c`; probe build 0.3.0-13), so `ReformActions` refuses one where it is installed. A flow that calls the org's Apex runs. `Type.forName` does find an org's class from the package's code, if an Apex hook is ever wanted.
- **An Apex action that throws is reported in Salesforce's words**, `An Apex error occurred: Type: message`, on its own and from a flow (where a line break follows). `ReformActions.plain` cuts the sentence and the type and keeps the message; a `System` exception keeps its type. The wording is the platform's, so `RefusingActionTest` in `subscriber/` runs a real throw both ways: it is the test that fails if Salesforce rewords it. It runs only in the scratch org, not in a package build.
- **A form's edit answer and its save share one check.** `ReformEngine.savesHere` (object permission and the blueprint's `updateable`/`createable`) and sharing's `HasEditAccess` decide both `ReformView.Form.canEdit` and whether `write` refuses, so the navigator's Edit button and the save behind it cannot disagree. Change them together or not at all. They differ in one thing on purpose: where `UserRecordAccess` reports no read access for a record the query has just read (it does so for every share row), `write` refuses and the form only answers `canEdit` false. A form being shown must not throw for want of that answer: 0.4.0-2 did, and no test or click had opened a share row.
- **A save is measured against the stored record.** `form()` keeps a clone of the record as stored, taken before the sent values are laid over it, and `write` skips the DML when no outgoing field differs (`differs`: text letter for letter, since Apex's `==` ignores case). `reformEntry` keeps the same idea on the page: `baseline` is refreshed only by an answer to a request that sent no changes (the server lays sent values over the record, so any other answer already holds them), and `outgoing` is what differs from it. `changes` stays what the user typed, so the screen never jumps back.
- **What draws over a form asks first, and only for a real change.** `reformEntry.unsaved` and `reformPanel.unsaved` are measured as a save is (`differing`: what was typed that is not what the form started from), so an open form or a value typed back raises no question. `reformNavigator.mayLose` asks before each move, the reload and an action. Anything new that redraws the place (calls `arrive`, or raises `version`) goes through it, and reads its event before the `await`: the event is spent by the time the person answers. After the record's own save there is nobody to ask, so `arrive(..., keeping)` reads the place again without drawing it afresh when a list's form still holds something. The question is `LightningConfirm`, never `beforeunload`: leaving the page is not caught.
- **An interview is saved per step, not per record** (`ReformApplication`). Each step's records that its lookups make go in one insert (read back in one query of the `fill` field), then the step's own records in one insert with `optAllOrNone = false`, under one savepoint (which counts as a DML statement), then everything is rolled back if anything was refused. `aStepCostsTheSameForOneRecordAsForSeveral` holds the counts flat; keep them so. A record's checks are `ReformEngine`'s own (`draft`, `prepared`, `outgoing`): an interview must not save what a form would refuse. A chosen record resolves as held, else as made, else by its made object's `fill` (one query), never by knowledge of an object (no Person Account code). The steps' declaration is checked three times, alike: `structure.js` (`applicationsOf`), `ReformApplication.problemsIn` (through `ReformBlueprints.problems()`, with the lookups), and `reform_bundle.py` (`check_applications`). Change them together. So is what an edge offers (`offered` and `offer_of`): named alone it starts at the edge's child, and with `fill` at the node the edge opens, where `reformNavigator.startableFrom` asks whether the person may make that record, since the list knows only its own kind.
- **Lookup names cost a query each.** `ReformApi.formWithNames` is `form` plus one query for each object the form's lookups point at (`namesOf`), and only `reformEntry` with `view-first` calls it. Two methods because `@AuraEnabled` methods cannot be overloaded.
- **An action's `showWhen` is the navigator's alone.** `reformNavigator` asks the server for the record through the node's blueprint with the rule as one more filter (a row back draws the button), and `ReformActions` never reads it: a flow can be run from elsewhere, so the action is its own guard. The server drops a filter it cannot read and reports it in the table's `problems`, which is how the navigator tells an unreadable rule from a met one.
- **A stored blueprint is metadata** (`Blueprint__mdt`). Not `Reform_Blueprint__mdt`: a custom metadata type shares its name with custom objects, and an org that still has the old `Reform_Blueprint__c` refuses that name ("That object name is already in use", tried in the scratch org 2026-12-15), as an org upgrading from 0.4.0 does until its admin deletes the old object (seen 2026-12-15: 0.4.0-4 to 0.5.0-1 kept `unif__Reform_Blueprint__c` and its 20 rows beside `unif__Blueprint__mdt`). Nothing runs when it is deployed, so its checks are `ReformBlueprints.problems()` (the org calls it from a test of its own; a package's tests do not run in an org's deploys) and `ReformScaffold.save`, which checks before it deploys. It is read with a query through `ReformBlueprintQuery`, never `getAll()`, which cuts long text at 255 characters; a query on it with long text counts against the query limit. Where an installed package and the org hold one name, the org's own wins (`NamespacePrefix` blank).
- **A test cannot insert metadata.** A test hands blueprints to `ReformBlueprints.use(...)` (each call adds), built in memory (`new Blueprint__mdt(DeveloperName = ..., Sobject_Name__c = ...)`); once a test has called it, the org's own records are not seen. `ReformScaffold.deployer` takes a test's own `Deployer`, as a test cannot deploy either (`ReformScaffoldTest.Recorder`).
- **The builder deploys.** `ReformScaffold.save` sends a `Metadata.CustomMetadata` record to `Metadata.Operations.enqueueDeployment` (no callback; the component asks `ReformApi.isStored` every two seconds for a minute). Only a person with Customize Application may save (`mayCustomize`, read from `PermissionSetAssignment`), since an Apex deployment does not check it. Tried in the scratch org 2026-12-15: a 9,993-character structure deployed and was read back whole by query, cut to 255 by `getAll()`. Tried as installed with 0.5.0-1, 2026-12-15, in an org where Deploy Metadata from Non-Certified Package Versions via Apex (`ApexSettings.enableNonCertifiedApexMdCrud`) was off: the save deployed, so that setting does not hold back an unlocked package; a Standard User was refused by `mayCustomize`. A refusal of the deployment, should one come, returns as `Saved.refusal` with the record as a file.
- **A lookup's value may name its record** (`ReformPlan.named`): metadata cannot hold an org's Ids, so a `defaultValue` or `fixedValue` that is not an Id is looked for by name in the object the lookup points at (`lookupTo` is bound before the overlay for that), as the user, with sharing. One query per such value. An org's guard test sees no data, so only a setup record's name passes it; the README says to name only those.
- The tests in `force-app/` must cover the package without help from `subscriber/`. They cannot switch off an org's triggers, so the example triggers on Account stay out of every test unless it sets `App.examplesInTests`.
- A sample object's trigger runs on `Unify.s`. A test in `subscriber/` that wants it off, or wants the org's bypass rule to apply to it, says so to `Unify.s.tf()` (`GuideWorkTest`, `BypassTriggersTest`).

## Rules for subscriber code

These are all proven by code in this repository.

- **Read and write through the framework.** Outside tests, every query is an `inj.IQuery` (or an aggregate query or a search) and every save is a unit of work: no `[SELECT ...]`, no `Database.query`, no bare `insert`/`update`/`delete`. An inline query never reaches the application's scheme, so sharing, user mode and `MockScheme` do not apply to it. The exceptions: tests (setting records up, checking what was saved), the scheme classes, and a query the framework cannot express, with a comment saying so. (A semi-join it can express, from Injectify 0.4.0: `App.s.iin(Account.Id, innerQuery)`.) Conditions and fields reach through lookups: `App.s.eq(new List<SObjectField>{ Contact.AccountId, Account.Industry }, 'Energy')`.
- Prefix every package type: `inj.IQuery`, `inj.BaseDomain`.
- Registry keys are `Account.class`, not `Account.SObjectType`.
- Query and domain classes are `global class`, with a `global` no-argument constructor. Hook overrides (`onBeforeUpsert`, `getDefaultFields`) can be `public override`.
- Call inherited behaviour directly: `records()`, `getChangedRecords(...)`. (`base()`, needed before package 0.3.0-2, still works.)
- A trigger body is one line: `App.s.tf().execute();`
- To switch triggers off for some users, give the application a rule: `App.s.tf().disableWhen(new BypassTriggers())`. The rule reads the custom permission `Bypass_Triggers`, so an administrator assigns a permission set and nothing is deployed (`BypassTriggersTest`). Keep the rule a class of this org, so that the permission it reads is this org's own.
- Of the framework's exceptions only `inj.Application.FactoryException` and the utility classes' exceptions are global. Catch the others as `Exception`.
- The framework's utility classes are in the package: `inj.RandomUtil`, `inj.FieldUtil`, `inj.IdUtil` and the rest. Do not copy them here.
- A query made through the framework is run by the application's scheme. A scheme with a sharing keyword of its own decides whose records are seen; one without takes the sharing of the class that built the query (`GuideAccessTest`). `RollupScheme` is the example of a scheme declared `without sharing`.
- Text kept in a custom metadata field loses the spaces at its ends, and `getAll()` cuts a long text area off at 255 characters.
- Apex names are case-insensitive. A local `account` hides `Account`, a field `kind` hides an enum `Kind`, a parameter `json` hides `JSON`, a local `importer` hides the class `Importer`. `by` is a reserved word.
- To save what can be saved and learn what could not, set `work.options().optAllOrNone = false` and read `work.failures()` or `work.failureOf(record)` after `apply()`. `Importer` is the example. Do not call `Database.insert` to get at the results.
- CSV text is read with `inj.CsvUtil.read`, and text becomes a field's value with `inj.FieldUtil.fromText`. Do not write either here.
- A custom metadata relationship field (`Import_Column__mdt.Format__c`) holds the Id of the record it points at when read with `getAll()`.

`App.cls` (in `subscriber/`) shows the registries:

```apex
s = inj.Application.make(
    new Scheme64(),
    new Map<Type, Type>{ ExampleService.IService.class => ExampleService.class },   // services
    new Map<Type, Type>{ Blueprint__mdt.class => ReformBlueprintQuery.class }, // queries
    new Map<Type, Type>{ Blueprint__mdt.class => ReformBlueprints.class },     // domains
    new Map<Type, Type>{ Rollup_Sample_Child__c.class => RollupHandler.class,         // triggers
                         Rollup_Sample_Parent__c.class => RollupHandler.class }
);
```

## Demo

`scripts/demo/` is the live demo: `seed.apex`, `reset.apex`, `01` to `07`, `play.apex`, sample CSVs in `data/`, and `run.py`, which runs a script with `sf apex run` and prints the lines written through `Demo`. Its `README.md` is the running order. When a solution's API or messages change, run the scripts again: they are not covered by the Apex tests. `run.py` contacts the org, so running it needs the same approval as any `sf` command.

## Orgs

- This repository deploys to the scratch org **`s-unify`** only. It is the default in `.sf/config.json`.
- Make `s-unify` with **`--no-namespace`**: `sf org create scratch --definition-file config/project-scratch-def.json --alias s-unify --set-default --no-namespace --duration-days 30 --target-dev-hub hub`. From this folder without it the org takes the namespace `unif`, and the tests that expect no prefix fail (9 did, 2026-12-22).
- Never deploy to `s-injectify` (the framework's org) or to any `ns-*` org.
- Do not run `sf org list`. Read `.sf/config.json` instead.
- Any `sf` command that contacts an org needs the user's explicit approval.

## Commands

The package must be installed in the org first. The version to install is the newest alias in `../injectify/sfdx-project.json`.

```bash
sf package install --package <04t id> --target-org s-unify --wait 20
sf project deploy start -d force-app -d subscriber --ignore-conflicts
sf apex test run -l RunLocalTests -c -w 30
```

- `sf` can exit 1 on success. Pass `--json` and read the result.
- Deploy when a feature is finished, not after each edit, and never while a test run is in progress.
- After deploying Apex, run all local tests.

Component tests need no org:

```bash
npm install --ignore-scripts --legacy-peer-deps --no-package-lock
npx sfdx-lwc-jest
```

## Tests

- Every Apex class has a test class, and every component a `__tests__` folder. Change them together.
- When a framework guide changes, the tests under `classes/guides/` are where its statements get checked.
- Keep `README.md` in step with the code. When Reform's keys or behaviour change, change the skill
  with them: SKILL.md's key tables, its version table and "What fails without a word", and the key lists
  in `reform_bundle.py` (`py -m unittest test_reform_bundle` from its folder). The script also copies
  some of Reform's own behaviour, which must follow it: `filled` and `name_column_for` (from
  `reformNavigator`'s `fill` and `nameColumnFor`), `navigator_checks` (what the navigator sends), the
  order in which its verify Apex labels where an element came from (`ReformDefinition.over` and
  `ReformPlan.applyParameters`), `name_problems` (the name rule in `ReformScaffold.save`), `record_file`
  (the file `ReformScaffold.recordFile` writes) `LIMITS` (the metadata type's field lengths), and the setup objects and lookups `check_named_values`
  treats as safe to name (`ReformPlan.named` reads as the user; a test sees only setup data). A package version is built only with the user's approval: `sf package version create --package Unify --code-coverage --installation-key-bypass --wait 30`.
