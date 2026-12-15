@IsTest
private class ReformBlueprintsTest {
  private static Reform_Blueprint__mdt dealForm() {
    return new Reform_Blueprint__mdt(
      MasterLabel = 'Deal form',
      DeveloperName = 'Deal_Form',
      Sobject_Name__c = 'Opportunity',
      Label__c = 'Deal',
      Elements__c = '[{"field":{"name":"Name"}},{"visible":"Amount > 1000","field":{"name":"NextStep"}}]',
      Columns__c = '[{"name":"Name"},{"name":"Account.Name"}]'
    );
  }

  // The guard for a deployment of this package: the blueprints the org holds all resolve.
  @IsTest
  static void everyStoredBlueprintResolves() {
    Map<String, List<String>> wrong = ReformBlueprints.problems();
    Assert.isTrue(wrong.isEmpty(), 'Reform blueprints that do not resolve: ' + JSON.serialize(wrong));
  }

  @IsTest
  static void aBlueprintWithMistakesIsReportedByName() {
    Reform_Blueprint__mdt mistaken = dealForm();
    mistaken.DeveloperName = 'Mistaken';
    mistaken.Elements__c = '[{"field":{"name":"No_Such_Field__c"}},{"visible":"Amount >","field":{"name":"NextStep"}}]';
    ReformBlueprints.use(new List<Reform_Blueprint__mdt>{ dealForm(), mistaken });

    Map<String, List<String>> found = ReformBlueprints.problems();

    Assert.areEqual(new Set<String>{ 'Mistaken' }, found.keySet(), 'a blueprint with nothing wrong has no entry');
    String said = String.join(found.get('Mistaken'), ' | ');
    Assert.isTrue(said.contains('Element 1: Opportunity has no field named No_Such_Field__c'), said);
    Assert.isTrue(said.contains('Element 2: Cannot read the visible rule'), said);
  }

  @IsTest
  static void aBlueprintOfAnotherPackageIsNamedWithItsNamespace() {
    Reform_Blueprint__mdt theirs = dealForm();
    theirs.Sobject_Name__c = 'No_Such_Object__c';
    theirs.NamespacePrefix = 'acme';
    ReformBlueprints.use(new List<Reform_Blueprint__mdt>{ theirs });

    Assert.areEqual(new List<String>{ 'There is no object named No_Such_Object__c' }, ReformBlueprints.problems().get('acme__Deal_Form'));
  }

  @IsTest
  static void aStoredBlueprintIsFoundByNameInAnyCase() {
    ReformBlueprints.use(new List<Reform_Blueprint__mdt>{ dealForm() });

    Map<String, Reform_Blueprint__mdt> found = ReformBlueprints.stored(new Set<String>{ 'DEAL_FORM', ' deal_form ', 'nobody', null });

    Assert.areEqual(new Set<String>{ 'deal_form' }, found.keySet());
    Assert.areEqual('Opportunity', found.get('deal_form').Sobject_Name__c);
    Assert.isTrue(ReformBlueprints.stored(new Set<String>{ ' ' }).isEmpty(), 'no name, nothing to look for');
  }

  @IsTest
  static void theOrgsOwnBlueprintWinsOverAPackagesOfTheSameName() {
    Reform_Blueprint__mdt theirs = dealForm();
    theirs.NamespacePrefix = 'acme';
    theirs.Label__c = 'Theirs';
    Reform_Blueprint__mdt own = dealForm();
    own.Label__c = 'Own';
    ReformBlueprints.use(new List<Reform_Blueprint__mdt>{ own, theirs });

    Assert.areEqual('Own', ReformBlueprints.stored(new Set<String>{ 'deal_form' }).get('deal_form').Label__c);
  }

  // The query a stored blueprint is read with selects every field a definition is read from, in full:
  // getAll() would cut the long text off at 255 characters.
  @IsTest
  static void theQueryReadsEveryFieldOfADefinition() {
    Set<SObjectField> selected = new ReformBlueprintQuery().getDefaultFields();

    for (SObjectField field : new List<SObjectField>{
      Reform_Blueprint__mdt.DeveloperName,
      Reform_Blueprint__mdt.NamespacePrefix,
      Reform_Blueprint__mdt.Sobject_Name__c,
      Reform_Blueprint__mdt.Elements__c,
      Reform_Blueprint__mdt.Columns__c,
      Reform_Blueprint__mdt.Structure__c
    }) {
      Assert.isTrue(selected.contains(field), String.valueOf(field));
    }
    Assert.isTrue(ReformBlueprints.stored(new Set<String>{ 'no_blueprint_has_this_name' }).isEmpty(), 'read from the org when a test holds none');
  }

  @IsTest
  static void whatIsSentIsLaidOverTheStoredBlueprintItNames() {
    ReformBlueprints.use(new List<Reform_Blueprint__mdt>{ dealForm() });

    ReformDefinition resolved = ReformDefinition.resolve(
      new Map<String, Object>{ 'name' => 'deal_form', 'label' => 'My deal', 'filters' => new List<Object>{ 'Amount > 0' } }
    );

    Assert.areEqual('Opportunity', resolved.objectName, 'from the stored blueprint');
    Assert.areEqual('My deal', resolved.label, 'what is sent wins');
    Assert.areEqual(2, resolved.elements.size());
    Assert.areEqual(2, resolved.columns.size());
    Assert.areEqual(1, resolved.filters.size());

    ReformDefinition unstored = ReformDefinition.resolve(new Map<String, Object>{ 'name' => 'nobody', 'sobjectName' => 'Account' });
    Assert.areEqual('Account', unstored.objectName, 'a name with nothing stored behind it is just a name');
    Assert.isTrue(unstored.elements.isEmpty());
  }

  @IsTest
  static void aStructureMustReadAndNameStoredBlueprints() {
    ReformBlueprints.use(new List<Reform_Blueprint__mdt>{ dealForm() });

    Map<String, String> expected = new Map<String, String>{
      '{"nodes":' => 'Structure is not valid JSON',
      '[1, 2]' => 'Structure must be a JSON object',
      '{"nodes":{"deal":{"blueprint":"deal_form"},"gone":{"blueprint":"No_Such_Blueprint"}},"edges":[]}' => 'Structure names the blueprint No_Such_Blueprint',
      '{"name":"deal_form","related":[{"field":"AccountId","blueprint":{"name":"Missing_Too"}}]}' => 'Structure names the blueprint Missing_Too'
    };
    for (String written : expected.keySet()) {
      String said = String.join(ReformBlueprints.structureProblems(written), ' | ');
      Assert.isTrue(said.contains(expected.get(written)), written + ': ' + said);
    }

    // Stored names in any case, and inline blueprints with an object, are fine.
    String sound =
      '{"nodes":{"deal":{"blueprint":"DEAL_FORM"},"people":{"blueprint":{"name":"people","sobjectName":"Contact"}}},' +
      '"edges":[{"parent":"deal","child":"people","field":"AccountId"}]}';
    Assert.isTrue(ReformBlueprints.structureProblems(sound).isEmpty());
    Assert.isTrue(ReformBlueprints.structureProblems('  ').isEmpty(), 'no structure, nothing to check');

    // A stored navigator is checked with the rest.
    Reform_Blueprint__mdt navigator = dealForm();
    navigator.DeveloperName = 'Explore';
    navigator.Structure__c = '{"nodes":{"gone":{"blueprint":"No_Such_Blueprint"}},"edges":[]}';
    ReformBlueprints.use(new List<Reform_Blueprint__mdt>{ navigator });
    Assert.areEqual(new Set<String>{ 'Explore' }, ReformBlueprints.problems().keySet());
  }

  @IsTest
  static void whatAComponentSendsIsCheckedOverTheStoredBlueprint() {
    ReformBlueprints.use(new List<Reform_Blueprint__mdt>{ dealForm() });

    Assert.areEqual(
      new List<String>(),
      ReformBlueprints.problemsOf(new Map<String, Object>{ 'name' => 'deal_form', 'filters' => new List<Object>{ 'Amount > 0' } })
    );
    String said = String.join(
      ReformBlueprints.problemsOf(
        new Map<String, Object>{
          'name' => 'deal_form',
          'filters' => new List<Object>{ 'Amount >' },
          'elements' => new List<Object>{ new Map<String, Object>{ 'field' => new Map<String, Object>{ 'name' => 'Nope__c' } } }
        }
      ),
      ' | '
    );
    Assert.isTrue(said.contains('Element 1: Opportunity has no field named Nope__c'), said);
    Assert.isTrue(said.contains('filter'), said);
    Assert.areEqual(new List<String>{ 'There is no object named Nothing__c' }, ReformBlueprints.problemsOf(new Map<String, Object>{ 'sobjectName' => 'Nothing__c' }));
  }

  @IsTest
  static void aDomainHoldsBlueprints() {
    Assert.areEqual(1, new ReformBlueprints(new List<Reform_Blueprint__mdt>{ dealForm() }).records().size());
  }
}
