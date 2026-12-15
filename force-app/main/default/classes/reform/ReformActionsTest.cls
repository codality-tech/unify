/**
 * Actions on a record: an invocable action written on a node of a stored structure, run for one
 * record. CloneAction is the action, with a plan held in memory, so the test needs no metadata.
 */
@IsTest
private class ReformActionsTest {
  // Unify's namespace as the org sees it, read from describe rather than the way the code reads it:
  // unif in a package build, blank where Unify is source.
  private static final String NAMESPACE = Reform_Blueprint__mdt.SObjectType.getDescribe().getName().removeEnd('Reform_Blueprint__mdt').removeEnd('__');

  // Unify's own action is written as an org writes it, with Unify's namespace.
  private static void store(List<Object> actions) {
    Map<String, Object> copy = new Map<String, Object>{ 'label' => 'Copy', 'type' => 'apex', 'namespace' => NAMESPACE, 'name' => 'CloneAction', 'inputs' => new Map<String, Object>{ 'plan' => 'Firm' }, 'openOutput' => 'copyId' };
    List<Object> all = new List<Object>{ copy };
    all.addAll(actions);
    String written = JSON.serialize(
      new Map<String, Object>{ 'start' => 'account', 'nodes' => new Map<String, Object>{ 'account' => new Map<String, Object>{ 'blueprint' => new Map<String, Object>{ 'sobjectName' => 'Account' }, 'actions' => all } } }
    );
    ReformBlueprints.use(new List<Reform_Blueprint__mdt>{ new Reform_Blueprint__mdt(MasterLabel = 'Explore', DeveloperName = 'explore', Sobject_Name__c = 'Account', Structure__c = written) });
    ClonePlans.use(new List<CloneStep>{ new CloneStep('Firm').copying(Account.SObjectType).suffixed(' (copy)') });
  }

  private static String refusal(String node, String label, Id recordId) {
    try {
      ReformApi.runAction('explore', node, label, recordId);
    } catch (AuraHandledException refused) {
      return refused.getMessage();
    }
    return null;
  }

  @IsTest
  static void theActionTheStructureWritesRunsForTheRecordAndSaysWhatToOpen() {
    store(new List<Object>());
    Account acme = new Account(Name = 'Acme');
    insert acme;

    ReformActions.Outcome outcome = ReformApi.runAction('explore', 'account', 'Copy', acme.Id);

    Assert.isTrue(outcome.succeeded, outcome.message);
    Assert.areEqual('Copy: done', outcome.message);
    Assert.areEqual('Acme (copy)', [SELECT Name FROM Account WHERE Id = :outcome.openId].Name);
  }

  @IsTest
  static void theActionsOwnFailureIsReportedNotThrown() {
    store(new List<Object>{ new Map<String, Object>{ 'label' => 'Broken', 'type' => 'apex', 'namespace' => NAMESPACE, 'name' => 'NoSuchActionAnywhere' } });
    Account acme = new Account(Name = 'Acme');
    insert acme;

    ReformActions.Outcome outcome = ReformApi.runAction('explore', 'account', 'Broken', acme.Id);

    Assert.isFalse(outcome.succeeded);
    Assert.isTrue(outcome.message.startsWith('Broken failed: '), outcome.message);
    Assert.isNull(outcome.openId);
  }

  @IsTest
  static void theCodeKnowsItsOwnNamespace() {
    Assert.areEqual(NAMESPACE, ReformActions.OWN_NAMESPACE);
  }

  // Salesforce does not find an org's own Apex action from a package's code, so installed it is
  // refused with what to do instead: a flow, or the namespace when the action is Unify's own.
  // Where Unify is source, the org's own is Unify's, and it runs.
  @IsTest
  static void anOrgsOwnApexIsRefusedWhereUnifyIsInstalled() {
    store(new List<Object>{ new Map<String, Object>{ 'label' => 'Submit', 'type' => 'apex', 'name' => 'NoSuchActionAnywhere' } });
    Account acme = new Account(Name = 'Acme');
    insert acme;

    if (String.isNotBlank(NAMESPACE)) {
      Assert.areEqual(
        'The action Submit has no namespace, so it names this org\'s own Apex, which installed Unify cannot run: call it from a flow and name the flow, or for Unify\'s own action add "namespace": "' + NAMESPACE + '"',
        refusal('account', 'Submit', acme.Id)
      );
    } else {
      Assert.isFalse(ReformApi.runAction('explore', 'account', 'Submit', acme.Id).succeeded);
    }
  }

  // An org's own flow is looked for, not refused; here there is none, so it fails as an action does.
  @IsTest
  static void anOrgsOwnFlowIsLookedFor() {
    store(new List<Object>{ new Map<String, Object>{ 'label' => 'Check', 'type' => 'flow', 'name' => 'No_Such_Flow_Anywhere' } });
    Account acme = new Account(Name = 'Acme');
    insert acme;

    ReformActions.Outcome outcome = ReformApi.runAction('explore', 'account', 'Check', acme.Id);

    Assert.isFalse(outcome.succeeded);
    Assert.isTrue(outcome.message.startsWith('Check failed: '), outcome.message);
  }

  // The sentence is Salesforce's, seen where an Apex action threw, on its own and from a flow (which
  // adds a line break); subscriber/RefusingActionTest holds it against the platform. Here: which
  // shapes are cut, and that nothing else is touched.
  @IsTest
  static void anApexRefusalIsToldInItsOwnWords() {
    Assert.areEqual('Acme is Open, not a draft.', ReformActions.plain('An Apex error occurred: SubmitAccountAction.RefusedException: Acme is Open, not a draft.'));
    Assert.areEqual('Acme is Open, not a draft.', ReformActions.plain('An Apex error occurred: SubmitAccountAction.RefusedException: Acme is Open, not a draft.\n'));
    Assert.areEqual('Not now.', ReformActions.plain('An Apex error occurred: ns.Outer.Inner.RefusedException: Not now.'));
    Assert.areEqual('Line one\nLine two: more', ReformActions.plain('An Apex error occurred: RefusedException: Line one\nLine two: more'));
    Assert.areEqual(
      'System.NullPointerException: Attempt to de-reference a null object',
      ReformActions.plain('An Apex error occurred: System.NullPointerException: Attempt to de-reference a null object'),
      'a System exception keeps its type'
    );
    for (String untouched : new List<String>{ 'The flow failed: something else', 'An Apex error occurred: not a type: text', 'Before. An Apex error occurred: X.RefusedException: text', '' }) {
      Assert.areEqual(untouched, ReformActions.plain(untouched));
    }
    Assert.areEqual('The flow failed: something else', ReformActions.plain(' The flow failed: something else\n'), 'only the space at its ends goes');
    Assert.isNull(ReformActions.plain(null));
  }

  @IsTest
  static void onlyAnActionTheStoredStructureWritesRuns() {
    store(new List<Object>{ new Map<String, Object>{ 'label' => 'Odd', 'type' => 'quickAction', 'name' => 'Anything' } });
    Account acme = new Account(Name = 'Acme');
    insert acme;

    Assert.areEqual('There is no action Delete everything on account in the structure explore', refusal('account', 'Delete everything', acme.Id));
    Assert.areEqual('There is no action Copy on person in the structure explore', refusal('person', 'Copy', acme.Id));
    Assert.areEqual('The action Odd needs a type (apex or flow) and a name', refusal('account', 'Odd', acme.Id));
    Assert.areEqual(1, [SELECT COUNT() FROM Account], 'nothing was copied');
  }

  @IsTest
  static void aRecordThePersonCannotReadIsRefused() {
    store(new List<Object>());
    Reform_Private_Sample__c hidden = new Reform_Private_Sample__c(Name = 'Hidden');
    insert hidden;
    User outsider = new User(
      ProfileId = [SELECT Id FROM Profile WHERE Name = 'Standard Platform User'].Id,
      LastName = 'Outsider',
      Alias = 'outsd',
      Email = 'outsider@actions.example.com',
      Username = 'outsider.' + UserInfo.getOrganizationId() + '.' + System.now().getTime() + '@actions.example.com',
      TimeZoneSidKey = 'GMT',
      LocaleSidKey = 'en_US',
      EmailEncodingKey = 'UTF-8',
      LanguageLocaleKey = 'en_US'
    );
    System.runAs(new User(Id = UserInfo.getUserId())) {
      insert outsider;
    }

    System.runAs(outsider) {
      Assert.areEqual('That record does not exist, or you cannot see it', refusal('account', 'Copy', hidden.Id));
    }
  }
}
