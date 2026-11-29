/**
 * Actions on a record: an invocable action written on a node of a stored structure, run for one
 * record. CloneAction is the action, with a plan held in memory, so the test needs no metadata.
 */
@IsTest
private class ReformActionsTest {
  // A subscriber names the package's namespace on its action. The org that owns the namespace (a
  // package build) does not find its own action under it, so there the action goes by its bare name.
  private static final String NAMESPACE = namespaceToWrite();

  private static String namespaceToWrite() {
    String className = ReformActionsTest.class.getName();
    String own = className.contains('.') ? className.substringBefore('.') : null;
    return own == null || own == [SELECT NamespacePrefix FROM Organization].NamespacePrefix ? null : own;
  }

  private static void store(List<Object> actions) {
    Map<String, Object> copy = new Map<String, Object>{ 'label' => 'Copy', 'type' => 'apex', 'name' => 'CloneAction', 'inputs' => new Map<String, Object>{ 'plan' => 'Firm' }, 'openOutput' => 'copyId' };
    if (NAMESPACE != null) {
      copy.put('namespace', NAMESPACE);
    }
    List<Object> all = new List<Object>{ copy };
    all.addAll(actions);
    String written = JSON.serialize(
      new Map<String, Object>{ 'start' => 'account', 'nodes' => new Map<String, Object>{ 'account' => new Map<String, Object>{ 'blueprint' => new Map<String, Object>{ 'sobjectName' => 'Account' }, 'actions' => all } } }
    );
    insert new Reform_Blueprint__c(Name = 'Explore', Api_Name__c = 'explore', Sobject_Name__c = 'Account', Structure__c = written);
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
    store(new List<Object>{ new Map<String, Object>{ 'label' => 'Broken', 'type' => 'apex', 'name' => 'NoSuchActionAnywhere' } });
    Account acme = new Account(Name = 'Acme');
    insert acme;

    ReformActions.Outcome outcome = ReformApi.runAction('explore', 'account', 'Broken', acme.Id);

    Assert.isFalse(outcome.succeeded);
    Assert.isTrue(outcome.message.startsWith('Broken failed: '), outcome.message);
    Assert.isNull(outcome.openId);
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
