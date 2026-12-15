@IsTest
private class ReformEngineTest {
  private static final String DEAL =
    '{"sobjectName":"Opportunity","label":"Deal","elements":[' +
    '{"field":{"name":"AccountId"}},' +
    '{"field":{"name":"Name","required":true}},' +
    '{"field":{"name":"CloseDate"}},' +
    '{"field":{"name":"Amount"}},' +
    '{"visible":"Amount > 1000","field":{"name":"NextStep","defaultValue":"Call the buyer"}},' +
    '{"visible":"AccountId != null","richtext":{"content":"Account: <b>{!Account.Name}</b>"}},' +
    '{"heading":{"content":"Deal worth {!Amount}"}}],' +
    '"parameters":[{"name":"StageName","fixedValue":"Prospecting"}]}';

  private static ReformEngine engineFor(String written) {
    return new ReformEngine(ReformPlan.compile(ReformDefinition.fromMap((Map<String, Object>) JSON.deserializeUntyped(written))));
  }

  private static Account company(String name) {
    Account made = new Account(Name = name);
    insert made;
    return made;
  }

  private static ReformView.Part fieldPart(ReformView.Form form, String name) {
    for (ReformView.Part part : form.parts) {
      if (part.name == name) {
        return part;
      }
    }
    Assert.fail('The form has no part for ' + name);
    return null;
  }

  @IsTest
  static void aNewFormAppliesDefaultsFixedValuesAndRules() {
    ReformView.Form blank = engineFor(DEAL).form(null, false);

    Assert.areEqual('Opportunity', blank.objectName);
    Assert.areEqual('Deal', blank.label);
    Assert.isNull(blank.recordId);
    Assert.isFalse(blank.saved);
    Assert.areEqual(8, blank.parts.size());

    ReformView.Part nextStep = fieldPart(blank, 'NextStep');
    Assert.areEqual('Call the buyer', nextStep.value, 'the default');
    Assert.isFalse(nextStep.visible, 'no amount yet, so the rule does not hold');
    Assert.areEqual('STRING', nextStep.dataType);

    ReformView.Part stage = fieldPart(blank, 'StageName');
    Assert.areEqual('PICKLIST', stage.dataType);
    Set<String> stages = new Set<String>();
    for (ReformView.Choice choice : stage.options) {
      Assert.isFalse(String.isBlank(choice.label));
      stages.add(choice.value);
    }
    Assert.isTrue(stages.contains('Prospecting'), 'a picklist comes with its values: ' + stages);
    Assert.areEqual('Account', fieldPart(blank, 'AccountId').lookupTo, 'a lookup says what it points at');
    Assert.isFalse(fieldPart(blank, 'AccountId').label.endsWithIgnoreCase(' ID'), 'and is labelled for the record, not its Id');
    Assert.isNull(fieldPart(blank, 'Name').options);
    Assert.areEqual('Prospecting', stage.value);
    Assert.isFalse(stage.visible, 'a fixed field is set, not shown');

    Assert.isTrue(fieldPart(blank, 'Amount').reactive);
    Assert.isTrue(fieldPart(blank, 'AccountId').reactive);
    Assert.isFalse(fieldPart(blank, 'Name').reactive);
    Assert.isTrue(fieldPart(blank, 'Name').required);
    Assert.isTrue(fieldPart(blank, 'Name').visible);
    Assert.isFalse(fieldPart(blank, 'Name').readOnly);

    Assert.areEqual('RICH_TEXT', blank.parts[5].kind);
    Assert.isFalse(blank.parts[5].visible);
    Assert.areEqual('Account: <b></b>', blank.parts[5].content);
    Assert.areEqual('HEADING', blank.parts[6].kind);
    Assert.areEqual('Deal worth ', blank.parts[6].content);
  }

  @IsTest
  static void aFormRecomputesFromTheValuesItIsSent() {
    Account acme = company('Acme & <Sons>');

    ReformView.Form filled = engineFor(DEAL)
      .form(
        new Map<String, Object>{
          'accountid' => acme.Id,
          'Amount' => 2500,
          'NextStep' => '',
          'Description' => 'not in the blueprint',
          'No_Such_Field__c' => 'ignored'
        },
        false
      );

    ReformView.Part nextStep = fieldPart(filled, 'NextStep');
    Assert.isTrue(nextStep.visible, 'the amount now passes the rule');
    Assert.isNull(nextStep.value, 'sent blank, so the default does not apply');
    Assert.areEqual(acme.Id, fieldPart(filled, 'AccountId').value, 'field names match in any case');
    Assert.isTrue(filled.parts[5].visible);
    Assert.areEqual('Account: <b>Acme &amp; &lt;Sons&gt;</b>', filled.parts[5].content, 'the parent is loaded, and its value escaped');
    Assert.isTrue(filled.parts[6].content.startsWith('Deal worth 2'), filled.parts[6].content);
    Assert.areEqual(0, [SELECT COUNT() FROM Opportunity], 'nothing is written until asked');
  }

  @IsTest
  static void savingWritesOnlyWhatTheBlueprintNames() {
    Account acme = company('Acme');

    ReformView.Form saved = engineFor(DEAL)
      .form(
        new Map<String, Object>{
          'AccountId' => acme.Id,
          'Name' => 'Big deal',
          'CloseDate' => '2030-01-15',
          'Amount' => 5000,
          'Description' => 'not in the blueprint',
          'Probability' => 99
        },
        true
      );

    Assert.isTrue(saved.saved);
    Assert.isNotNull(saved.recordId);
    Opportunity stored = [
      SELECT Name, StageName, Amount, NextStep, CloseDate, Description, AccountId
      FROM Opportunity
      WHERE Id = :saved.recordId
    ];
    Assert.areEqual('Big deal', stored.Name);
    Assert.areEqual('Prospecting', stored.StageName, 'the fixed value');
    Assert.areEqual('Call the buyer', stored.NextStep, 'the default');
    Assert.areEqual(Date.newInstance(2030, 1, 15), stored.CloseDate);
    Assert.areEqual(acme.Id, stored.AccountId);
    Assert.isNull(stored.Description, 'a field with no element is not written');

    Assert.isTrue(fieldPart(saved, 'NextStep').visible, 'the view after a save is the stored record\'s');
    Assert.areEqual('Call the buyer', fieldPart(saved, 'NextStep').value);
    Assert.areEqual('Account: <b>Acme</b>', saved.parts[5].content);
  }

  @IsTest
  static void aRequiredFieldLeftEmptyStopsTheSave() {
    try {
      engineFor(DEAL).form(new Map<String, Object>{ 'CloseDate' => '2030-01-15' }, true);
      Assert.fail('the name is required');
    } catch (ReformEngine.ReformException refused) {
      Assert.isTrue(refused.getMessage().startsWith('Required: '), refused.getMessage());
      Assert.isTrue(refused.getMessage().contains(Opportunity.Name.getDescribe().getLabel()), refused.getMessage());
    }
    Assert.areEqual(0, [SELECT COUNT() FROM Opportunity]);
  }

  @IsTest
  static void anExistingRecordIsShownEditedAndSaved() {
    Account acme = company('Acme');
    Opportunity existing = new Opportunity(
      Name = 'Old name',
      StageName = 'Qualification',
      CloseDate = Date.newInstance(2030, 1, 1),
      Amount = 10,
      AccountId = acme.Id,
      NextStep = 'Wait'
    );
    insert existing;
    ReformEngine engine = engineFor(DEAL);

    ReformView.Form opened = engine.form(new Map<String, Object>{ 'Id' => existing.Id }, false);
    Assert.areEqual(existing.Id, opened.recordId);
    Assert.areEqual('Old name', fieldPart(opened, 'Name').value);
    Assert.areEqual('Wait', fieldPart(opened, 'NextStep').value, 'defaults are for new records');
    Assert.isFalse(fieldPart(opened, 'NextStep').visible);
    Assert.areEqual('Account: <b>Acme</b>', opened.parts[5].content);

    ReformView.Form edited = engine.form(new Map<String, Object>{ 'Id' => existing.Id, 'Amount' => 9000 }, false);
    Assert.isTrue(fieldPart(edited, 'NextStep').visible, 'the unsaved amount passes the rule');
    Assert.isTrue([SELECT Amount FROM Opportunity WHERE Id = :existing.Id].Amount == 10, 'and is still unsaved');

    ReformView.Form saved = engine.form(new Map<String, Object>{ 'Id' => existing.Id, 'Amount' => 9000, 'Name' => 'New name' }, true);
    Assert.isTrue(saved.saved);
    Opportunity stored = [SELECT Name, Amount, StageName, NextStep FROM Opportunity WHERE Id = :existing.Id];
    Assert.areEqual('New name', stored.Name);
    Assert.isTrue(stored.Amount == 9000, 'the amount was ' + stored.Amount);
    Assert.areEqual('Prospecting', stored.StageName, 'the fixed value is written on every save');
    Assert.areEqual('Wait', stored.NextStep, 'what was not sent is left alone');
  }

  // The form names the record type whose picklist values a component should offer: the record's own.
  // Which branch runs depends on the org: Account has a RecordTypeId field only where it has types.
  @IsTest
  static void anEditedRecordsFormNamesItsOwnRecordType() {
    String companyForm = '{"sobjectName":"Account","elements":[{"field":{"name":"Name"}},{"field":{"name":"Industry"}}]}';
    Id ownType;
    for (Schema.RecordTypeInfo info : Schema.SObjectType.Account.getRecordTypeInfos()) {
      if (!info.isMaster() && info.isActive() && info.isAvailable()) {
        ownType = info.getRecordTypeId();
      }
    }
    Account stored = new Account(Name = 'Acme');
    if (ownType != null) {
      stored.put('RecordTypeId', ownType);
    }
    insert stored;

    ReformView.Form edited = engineFor(companyForm).form(new Map<String, Object>{ 'Id' => stored.Id }, false);

    Assert.areEqual(ownType, edited.recordTypeId, 'the record\'s own record type, or none where Account has none');
  }

  @IsTest
  static void aNewRecordIsSavedUnderTheRecordTypeItsFormOffers() {
    String companyForm = '{"sobjectName":"Account","elements":[{"field":{"name":"Name"}},{"field":{"name":"Industry"}}]}';

    ReformView.Form blank = engineFor(companyForm).form(null, false);
    ReformView.Form saved = engineFor(companyForm).form(new Map<String, Object>{ 'Name' => 'Acme' }, true);

    Assert.isNotNull(saved.recordId, 'saved');
    if (blank.recordTypeId == null) {
      return; // Account has no record types here, or the platform chooses: the form offers every active value
    }
    Assert.areEqual(blank.recordTypeId, saved.recordTypeId, 'the save stamps the record type whose values the blank form offered');
    Assert.isFalse(
      Schema.SObjectType.Account.getRecordTypeInfosById().get(blank.recordTypeId).isMaster(),
      'never the master: the platform refuses it once a user has another record type'
    );
  }

  @IsTest
  static void aRecordThatIsNotThereIsReported() {
    Id nobody = Opportunity.SObjectType.getDescribe().getKeyPrefix() + '000000000001';
    try {
      engineFor(DEAL).form(new Map<String, Object>{ 'Id' => nobody }, false);
      Assert.fail('no such record');
    } catch (ReformEngine.ReformException missing) {
      Assert.isTrue(missing.getMessage().contains('does not exist'), missing.getMessage());
    }
  }

  @IsTest
  static void aTableListsFiltersSortsAndPages() {
    Account acme = company('Acme');
    Account globex = company('Globex');
    insert new List<Contact>{
      new Contact(LastName = 'Linus', Title = 'CTO', AccountId = globex.Id),
      new Contact(LastName = 'Ada', Title = 'CTO', AccountId = acme.Id),
      new Contact(LastName = 'Grace', Title = 'CEO', AccountId = acme.Id),
      new Contact(LastName = 'Zed', Title = 'CTO')
    };
    ReformEngine engine = engineFor(
      '{"sobjectName":"Contact","pluralLabel":"People",' +
        '"columns":[{"name":"LastName"},{"name":"Account.Name","label":"Company"},{"name":"Nope"}],' +
        '"filters":["Title = \'CTO\'"]}'
    );

    ReformView.Table first = engine.table(2, 0);

    Assert.areEqual('People', first.pluralLabel);
    Assert.isTrue(first.canCreate && first.canEdit && first.canDelete, 'nothing forbids it');
    Assert.areEqual(3, first.total, 'every match, not just this page');
    Assert.areEqual(2, first.rows.size());
    Assert.areEqual('Ada', first.rows[0].get('LastName'), 'sorted by the first column');
    Assert.areEqual('Acme', first.rows[0].get('Account.Name'), 'a column can cross a lookup');
    Assert.isNotNull(first.rows[0].get('Id'));
    Assert.areEqual('Linus', first.rows[1].get('LastName'));
    Assert.areEqual('Globex', first.rows[1].get('Account.Name'));
    Assert.areEqual(3, first.columns.size());
    Assert.areEqual('Company', first.columns[1].label);
    Assert.areEqual('STRING', first.columns[0].dataType);
    Assert.isFalse(first.columns[2].problems.isEmpty(), 'a bad column is reported and left out');
    Assert.isFalse(first.rows[0].containsKey('Nope'));

    ReformView.Table second = engine.table(2, 2);
    Assert.areEqual(1, second.rows.size());
    Assert.areEqual('Zed', second.rows[0].get('LastName'));
    Assert.isNull(second.rows[0].get('Account.Name'));

    ReformView.Table defaults = engine.table(null, -5);
    Assert.areEqual(50, defaults.pageSize);
    Assert.areEqual(0, defaults.skip);
    ReformView.Table capped = engine.table(5000, 99999);
    Assert.areEqual(200, capped.pageSize);
    Assert.areEqual(2000, capped.skip);
  }

  @IsTest
  static void aColumnMarkedOpenCarriesTheIdOfTheRecordItOpens() {
    Account acme = company('Acme');
    insert new List<Contact>{ new Contact(LastName = 'Ada', AccountId = acme.Id), new Contact(LastName = 'Zed') };
    // AccountId is also a column of its own: the name is read once.
    ReformEngine engine = engineFor(
      '{"sobjectName":"Contact","columns":[' +
        '{"name":"LastName","open":true},{"name":"Account.Name","label":"Company","open":true},{"name":"AccountId"}]}'
    );

    ReformView.Table listed = engine.table(null, null);

    Assert.areEqual('Id', listed.columns[0].opens, 'a field of the row opens the row');
    Assert.areEqual('AccountId', listed.columns[1].opens);
    Assert.isNull(listed.columns[2].opens);
    Assert.areEqual(2, listed.rows.size());
    Assert.areEqual('Ada', listed.rows[0].get('LastName'));
    Assert.areEqual(acme.Id, listed.rows[0].get('AccountId'), 'the row carries the Id of the record the column opens');
    Assert.isTrue(listed.rows[1].containsKey('AccountId'));
    Assert.isNull(listed.rows[1].get('AccountId'), 'and nothing when the lookup is empty');
  }

  @IsTest
  static void aLookupToSeveralObjectsSearchesTheOneTheBlueprintChose() {
    ReformView.Form chosen = engineFor('{"sobjectName":"Task","elements":[{"field":{"name":"WhoId","lookupTo":"Lead"}}]}').form(null, false);
    ReformView.Form first = engineFor('{"sobjectName":"Task","elements":[{"field":{"name":"WhoId"}}]}').form(null, false);

    Assert.areEqual('Lead', fieldPart(chosen, 'WhoId').lookupTo);
    Assert.areEqual(String.valueOf(Task.WhoId.getDescribe().getReferenceTo()[0]), fieldPart(first, 'WhoId').lookupTo, 'unchosen, the first');
  }

  @IsTest
  static void aLookupWithATableToPickFromNamesItInTheForm() {
    ReformBlueprints.use(
      new List<Reform_Blueprint__mdt>{
        new Reform_Blueprint__mdt(MasterLabel = 'companies', DeveloperName = 'companies', Sobject_Name__c = 'Account'),
        new Reform_Blueprint__mdt(MasterLabel = 'users', DeveloperName = 'users', Sobject_Name__c = 'User')
      }
    );
    String person =
      '{"sobjectName":"Contact","elements":[{"field":{"name":"LastName"}},' +
      '{"field":{"name":"AccountId","pick":"companies"}},' +
      '{"field":{"name":"CreatedById","pick":"users"}}]}';

    ReformView.Form blank = engineFor(person).form(null, false);

    Assert.areEqual('companies', fieldPart(blank, 'AccountId').pickBlueprint, 'the form says which table to choose from');
    Assert.isTrue(fieldPart(blank, 'CreatedById').readOnly);
    Assert.isNull(fieldPart(blank, 'CreatedById').pickBlueprint, 'only a lookup the user can change offers it');
    Assert.isNull(fieldPart(blank, 'LastName').pickBlueprint);
  }

  @IsTest
  static void aFixedValueFiltersTheTableAndPresetsTheForm() {
    Account acme = company('Acme');
    Account globex = company('Globex');
    insert new List<Contact>{ new Contact(LastName = 'Ada', AccountId = acme.Id), new Contact(LastName = 'Linus', AccountId = globex.Id) };
    ReformEngine engine = engineFor(
      '{"sobjectName":"Contact","elements":[{"field":{"name":"LastName"}}],"columns":[{"name":"LastName"}],' +
        '"parameters":[{"name":"AccountId","fixedValue":"' + acme.Id + '"}]}'
    );

    ReformView.Table listed = engine.table(null, null);
    Assert.areEqual(1, listed.total);
    Assert.areEqual('Ada', listed.rows[0].get('LastName'));

    ReformView.Form saved = engine.form(new Map<String, Object>{ 'LastName' => 'Grace', 'AccountId' => globex.Id }, true);
    Assert.areEqual(acme.Id, [SELECT AccountId FROM Contact WHERE Id = :saved.recordId].AccountId, 'fixed wins over what is sent');
    Assert.areEqual(2, engine.table(null, null).total);
  }

  @IsTest
  static void aFixedFieldNoRecordCanBeGivenOnlyFiltersTheTable() {
    Assert.isFalse(Contact.IsDeleted.getDescribe().isCreateable(), 'the test needs a field no new record takes');
    ReformEngine engine = engineFor(
      '{"sobjectName":"Contact","elements":[{"field":{"name":"LastName"}},{"field":{"name":"IsDeleted","fixedValue":"false"}}]}'
    );

    ReformView.Form saved = engine.form(new Map<String, Object>{ 'LastName' => 'Ada' }, true);

    Assert.isTrue(saved.saved, 'the form is drawn and saved without it');
    Assert.areEqual(1, engine.table(null, null).total, 'and the table is filtered by it');
  }

  @IsTest
  static void aSearchNarrowsTheTableToTheIdsItFindsAndKeepsItsFilters() {
    Account acme = company('Acme');
    Account globex = company('Globex');
    List<Contact> people = new List<Contact>{
      new Contact(LastName = 'Ada', AccountId = acme.Id),
      new Contact(LastName = 'Adele', AccountId = globex.Id),
      new Contact(LastName = 'Linus', AccountId = acme.Id)
    };
    insert people;
    ReformEngine everyone = engineFor('{"sobjectName":"Contact","columns":[{"name":"LastName"}]}');
    ReformEngine atAcme = engineFor(
      '{"sobjectName":"Contact","columns":[{"name":"LastName"}],"parameters":[{"name":"AccountId","fixedValue":"' + acme.Id + '"}]}'
    );
    // A search finds nothing in a test unless it is told what to find.
    Test.setFixedSearchResults(new List<Id>{ people[0].Id, people[1].Id });

    ReformView.Table found = everyone.table(null, null, 'ad');
    Assert.areEqual(2, found.total, 'the rows the search found');
    Assert.areEqual('Ada', found.rows[0].get('LastName'));
    Assert.areEqual(1, atAcme.table(null, null, 'ad').total, 'and only those the blueprint lists');
    Assert.areEqual(3, everyone.table(null, null, 'a').total, 'a term of one character is ignored');
    Assert.areEqual(3, everyone.table(null, null, '  ').total);

    Test.setFixedSearchResults(new List<Id>());
    ReformView.Table none = everyone.table(null, null, 'zz');
    Assert.areEqual(0, none.total, 'nothing found, nothing listed');
    Assert.isTrue(none.rows.isEmpty());
  }

  @IsTest
  static void aSearchAlsoFindsRowsThroughTheRecordsTheirColumnsLookUp() {
    Account acme = company('Acme');
    Account globex = company('Globex');
    List<Contact> people = new List<Contact>{
      new Contact(LastName = 'Ada', AccountId = acme.Id),
      new Contact(LastName = 'Linus', AccountId = acme.Id),
      new Contact(LastName = 'Grace', AccountId = globex.Id),
      new Contact(LastName = 'Zed')
    };
    insert people;
    String byCompany = '{"sobjectName":"Contact","columns":[{"name":"LastName"},{"name":"Account.Name"}]';
    // The search finds the account Acme and the contact Grace.
    Test.setFixedSearchResults(new List<Id>{ acme.Id, people[2].Id });

    ReformView.Table found = engineFor(byCompany + '}').table(null, null, 'ac');
    ReformView.Table filtered = engineFor(byCompany + ',"filters":["LastName != \'Linus\'"]}').table(null, null, 'ac');
    ReformView.Table ownOnly = engineFor('{"sobjectName":"Contact","columns":[{"name":"LastName"}]}').table(null, null, 'ac');

    Set<Object> names = new Set<Object>();
    for (Map<String, Object> row : found.rows) {
      names.add(row.get('LastName'));
    }
    Assert.areEqual(new Set<Object>{ 'Ada', 'Linus', 'Grace' }, names, 'the contacts of the account found, and the contact found');
    Assert.areEqual(2, filtered.total, 'and the filters still apply');
    Assert.areEqual(1, ownOnly.total, 'with no column through a lookup, only the rows found themselves');
  }

  @IsTest
  static void whereTheSearchDoesNotReachATermIsLookedForInTheFirstTextColumn() {
    Account acme = company('Acme');
    insert new List<Contact>{ new Contact(LastName = 'Ada', AccountId = acme.Id), new Contact(LastName = 'Linus', AccountId = acme.Id) };
    ReformEngine.likeOnly = true;

    ReformView.Table byColumn = engineFor('{"sobjectName":"Contact","columns":[{"name":"CreatedDate"},{"name":"LastName"}]}')
      .table(null, null, 'lin');
    ReformView.Table byName = engineFor('{"sobjectName":"Contact","columns":[{"name":"CreatedDate"}]}').table(null, null, 'ada');
    ReformView.Table filtered = engineFor(
        '{"sobjectName":"Contact","columns":[{"name":"LastName"}],"filters":["AccountId = null"]}'
      )
      .table(null, null, 'ada');

    Assert.areEqual(1, byColumn.total, 'LastName, the first text column');
    Assert.areEqual(1, byName.total, 'with no text column, the name');
    Assert.areEqual(0, filtered.total, 'and the filters still apply');
  }

  @IsTest
  static void deletingRespectsTheBlueprint() {
    Account acme = company('Acme');
    List<Contact> people = new List<Contact>{ new Contact(LastName = 'Gone'), new Contact(LastName = 'Kept') };
    insert people;

    Assert.isFalse(engineFor('{"sobjectName":"Contact","deleteable":false}').table(1, 0).canDelete);
    engineFor('{"sobjectName":"Contact"}').remove(people[0].Id);
    Assert.areEqual(0, [SELECT COUNT() FROM Contact WHERE Id = :people[0].Id]);

    for (Integer attempt = 0; attempt < 3; attempt++) {
      try {
        if (attempt == 0) {
          engineFor('{"sobjectName":"Contact","deleteable":false}').remove(people[1].Id);
        } else if (attempt == 1) {
          engineFor('{"sobjectName":"Contact"}').remove(acme.Id);
        } else {
          engineFor('{"sobjectName":"Contact"}').remove(null);
        }
        Assert.fail('attempt ' + attempt);
      } catch (ReformEngine.ReformException refused) {
        Assert.isFalse(String.isBlank(refused.getMessage()));
      }
    }
    Assert.areEqual(1, [SELECT COUNT() FROM Contact WHERE Id = :people[1].Id]);
  }

  @IsTest
  static void theBlueprintCanForbidCreatingAndEditing() {
    ReformEngine readOnly = engineFor(
      '{"sobjectName":"Contact","createable":false,"updateable":false,"elements":[{"field":{"name":"LastName"}}]}'
    );
    Contact existing = new Contact(LastName = 'Ada');
    insert existing;

    for (Map<String, Object> sent : new List<Map<String, Object>>{
      new Map<String, Object>{ 'LastName' => 'New' },
      new Map<String, Object>{ 'Id' => existing.Id, 'LastName' => 'Changed' }
    }) {
      try {
        readOnly.form(sent, true);
        Assert.fail('the blueprint forbids it');
      } catch (ReformEngine.ReformException refused) {
        Assert.isTrue(refused.getMessage().startsWith('You cannot'), refused.getMessage());
      }
    }
    Assert.areEqual('Ada', [SELECT LastName FROM Contact WHERE Id = :existing.Id].LastName);
  }

  // A save writes only when something would change: measured by the statements it costs, so that
  // neither a trigger nor a last-modified stamp is at stake.
  @IsTest
  static void aSaveThatWouldChangeNothingWritesNothing() {
    Contact existing = new Contact(LastName = 'ada', Title = 'Engineer');
    insert existing;
    ReformEngine engine = engineFor('{"sobjectName":"Contact","elements":[{"field":{"name":"LastName","required":true}},{"field":{"name":"Title"}}]}');
    Integer before = Limits.getDmlStatements();

    ReformView.Form same = engine.form(new Map<String, Object>{ 'Id' => existing.Id, 'LastName' => 'ada', 'Title' => 'Engineer' }, true);
    Assert.isTrue(same.saved, 'it answers as a save does');
    Assert.areEqual(before, Limits.getDmlStatements(), 'what was sent is what is stored');

    engine.form(new Map<String, Object>{ 'Id' => existing.Id }, true);
    Assert.areEqual(before, Limits.getDmlStatements(), 'nothing was sent');

    try {
      engine.form(new Map<String, Object>{ 'Id' => existing.Id, 'LastName' => '', 'Title' => 'Engineer' }, true);
      Assert.fail('a required field left empty is refused before anything else');
    } catch (ReformEngine.ReformException refused) {
      Assert.areEqual('Required: Last Name', refused.getMessage());
    }

    engine.form(new Map<String, Object>{ 'Id' => existing.Id, 'LastName' => 'Ada' }, true);
    Assert.isTrue(Limits.getDmlStatements() > before, 'a change of case is a change');
    Contact stored = [SELECT LastName, Title FROM Contact WHERE Id = :existing.Id];
    Assert.isTrue(stored.LastName.equals('Ada'), stored.LastName);
    Assert.areEqual('Engineer', stored.Title);

    Integer afterRename = Limits.getDmlStatements();
    engine.form(new Map<String, Object>{ 'Id' => existing.Id, 'Title' => null }, true);
    Assert.isTrue(Limits.getDmlStatements() > afterRename, 'a value emptied is a change');
    Assert.isNull([SELECT Title FROM Contact WHERE Id = :existing.Id].Title);
  }

  // For a component that shows a record as plain values: a lookup's Id says nothing, so the form can
  // be asked to name each lookup's record. The name is the object's own name field.
  @IsTest
  static void aFormAskedForNamesNamesEachLookupsRecord() {
    Account acme = company('Acme');
    Contact ada = new Contact(LastName = 'Ada', AccountId = acme.Id);
    insert ada;
    ReformEngine people = engineFor(
      '{"sobjectName":"Contact","elements":[{"field":{"name":"LastName"}},{"field":{"name":"AccountId"}},{"field":{"name":"ReportsToId"}}]}'
    );

    ReformView.Form named = people.form(new Map<String, Object>{ 'Id' => ada.Id }, false, true);
    Assert.areEqual('Acme', fieldPart(named, 'AccountId').valueName);
    Assert.isNull(fieldPart(named, 'ReportsToId').valueName, 'an empty lookup has no name');
    Assert.isNull(fieldPart(named, 'LastName').valueName, 'and neither has a field that is no lookup');
    Assert.isNull(fieldPart(people.form(new Map<String, Object>{ 'Id' => ada.Id }, false), 'AccountId').valueName, 'only when asked');

    Account other = company('Other');
    ReformView.Form changed = people.form(new Map<String, Object>{ 'Id' => ada.Id, 'AccountId' => other.Id }, false, true);
    Assert.areEqual('Other', fieldPart(changed, 'AccountId').valueName, 'a lookup just changed is named by what it holds now');

    ReformView.Form saved = people.form(new Map<String, Object>{ 'Id' => ada.Id, 'AccountId' => other.Id }, true, true);
    Assert.areEqual('Other', fieldPart(saved, 'AccountId').valueName, 'and the form after a save is named too');

    // A case has no Name: it is called by its number.
    Case parent = new Case(Subject = 'Parent');
    insert parent;
    Case child = new Case(Subject = 'Child', ParentId = parent.Id);
    insert child;
    ReformView.Form ofCase = engineFor('{"sobjectName":"Case","elements":[{"field":{"name":"Subject"}},{"field":{"name":"ParentId"}}]}')
      .form(new Map<String, Object>{ 'Id' => child.Id }, false, true);
    Assert.areEqual([SELECT CaseNumber FROM Case WHERE Id = :parent.Id].CaseNumber, fieldPart(ofCase, 'ParentId').valueName);
  }

  // The form says whether it can be saved, by what the save itself checks.
  @IsTest
  static void aFormSaysWhetherItCanBeSaved() {
    Contact existing = new Contact(LastName = 'Ada');
    insert existing;
    ReformEngine open = engineFor('{"sobjectName":"Contact","elements":[{"field":{"name":"LastName"}}]}');
    ReformEngine closed = engineFor('{"sobjectName":"Contact","createable":false,"updateable":false,"elements":[{"field":{"name":"LastName"}}]}');

    Assert.isTrue(open.form(null, false).canEdit, 'a new record');
    Assert.isTrue(open.form(new Map<String, Object>{ 'Id' => existing.Id }, false).canEdit, 'a stored one');
    Assert.isFalse(closed.form(null, false).canEdit, 'the blueprint forbids creating');
    Assert.isFalse(closed.form(new Map<String, Object>{ 'Id' => existing.Id }, false).canEdit, 'and editing');
  }

  @IsTest
  static void anEngineNeedsAUsablePlan() {
    try {
      engineFor('{"sobjectName":"No_Such_Object__c"}');
      Assert.fail('no object');
    } catch (ReformEngine.ReformException refused) {
      Assert.isTrue(refused.getMessage().contains('No_Such_Object__c'), refused.getMessage());
    }
    try {
      new ReformEngine(null);
      Assert.fail('no plan');
    } catch (ReformEngine.ReformException refused) {
      Assert.areEqual('A plan is required', refused.getMessage());
    }
  }
}
