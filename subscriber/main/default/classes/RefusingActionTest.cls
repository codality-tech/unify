/**
 * What a person is told when an org's action refuses, from a navigator's button. Salesforce puts
 * words of its own around an Apex exception ("An Apex error occurred: Type: "), on its own and from
 * a flow, where a line break follows too. ReformActions cuts them, and since the words are the
 * platform's, this is the test that would fail if Salesforce changed them.
 */
@IsTest
private class RefusingActionTest {
  private static Id stored() {
    List<Object> actions = new List<Object>{
      new Map<String, Object>{ 'label' => 'By flow', 'type' => 'flow', 'name' => 'Refusing_Action' },
      new Map<String, Object>{ 'label' => 'By Apex', 'type' => 'apex', 'name' => 'RefusingAction' }
    };
    String written = JSON.serialize(
      new Map<String, Object>{ 'start' => 'account', 'nodes' => new Map<String, Object>{ 'account' => new Map<String, Object>{ 'blueprint' => new Map<String, Object>{ 'sobjectName' => 'Account' }, 'actions' => actions } } }
    );
    insert new Reform_Blueprint__c(Name = 'Refusals', Api_Name__c = 'refusals', Sobject_Name__c = 'Account', Structure__c = written);
    Account acme = new Account(Name = 'Acme');
    insert acme;
    return acme.Id;
  }

  // The usual case where Unify is installed: the org's Apex, reached through the org's flow.
  @IsTest
  static void aFlowsApexRefusesInItsOwnWords() {
    Id acme = stored();

    ReformActions.Outcome outcome = ReformApi.runAction('refusals', 'account', 'By flow', acme);

    Assert.isFalse(outcome.succeeded);
    Assert.areEqual('By flow failed: ' + RefusingAction.MESSAGE, outcome.message);
  }

  // Where Unify is source, the org's Apex is Unify's own and runs without a flow.
  @IsTest
  static void anApexActionRefusesInItsOwnWords() {
    Id acme = stored();

    ReformActions.Outcome outcome = ReformApi.runAction('refusals', 'account', 'By Apex', acme);

    Assert.isFalse(outcome.succeeded);
    Assert.areEqual('By Apex failed: ' + RefusingAction.MESSAGE, outcome.message);
  }
}
