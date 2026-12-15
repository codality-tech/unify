/**
 * A structure worked out from the schema. Account is the object: every org has it, with Contact
 * looking up to it and a lookup to itself (ParentId).
 */
@IsTest
private class ReformScaffoldTest {
  private static Map<String, Object> structure(String objectName, Integer steps) {
    return (Map<String, Object>) JSON.deserializeUntyped(ReformApi.scaffold(objectName, steps));
  }

  private static List<Map<String, Object>> edges(Map<String, Object> shape) {
    List<Map<String, Object>> found = new List<Map<String, Object>>();
    for (Object edge : (List<Object>) shape.get('edges')) {
      found.add((Map<String, Object>) edge);
    }
    return found;
  }

  private static Boolean hasEdge(Map<String, Object> shape, String parent, String child, String field) {
    for (Map<String, Object> edge : edges(shape)) {
      if (edge.get('parent') == parent && edge.get('child') == child && edge.get('field') == field) {
        return true;
      }
    }
    return false;
  }

  @IsTest
  static void anObjectDrawsWhatItLooksUpToAndWhatLooksUpToIt() {
    Map<String, Object> shape = structure(' Account ', 1);
    Map<String, Object> nodes = (Map<String, Object>) shape.get('nodes');

    Assert.areEqual('Account', shape.get('start'));
    Assert.isTrue(hasEdge(shape, 'Account', 'Contact', 'AccountId'), 'its contacts');
    Assert.isTrue(hasEdge(shape, 'Account', 'Account', 'ParentId'), 'a lookup to itself is an edge both ways');
    Assert.isTrue(nodes.containsKey('Contact'));
    Assert.isTrue(nodes.size() <= 12, 'kept small');

    Map<String, Object> account = (Map<String, Object>) ((Map<String, Object>) nodes.get('Account')).get('blueprint');
    Assert.areEqual('Account', account.get('sobjectName'));
    Assert.areEqual('Name', ((Map<String, Object>) ((List<Object>) account.get('columns'))[0]).get('name'), 'the name comes first');
    Map<String, Object> contact = (Map<String, Object>) ((Map<String, Object>) nodes.get('Contact')).get('blueprint');
    for (Object column : (List<Object>) contact.get('columns')) {
      Assert.areNotEqual('AccountId', ((Map<String, Object>) column).get('name'), 'a lookup is shown by the name it points at');
    }
    for (Map<String, Object> edge : edges(shape)) {
      Assert.isFalse(new Set<String>{ 'CreatedById', 'LastModifiedById', 'OwnerId' }.contains((String) edge.get('field')), 'no audit or owner lookups');
      Assert.isFalse(((String) edge.get('child')).endsWith('History') || ((String) edge.get('child')).endsWith('Share'), 'no history or share objects');
    }
  }

  @IsTest
  static void aStepFurtherReachesTheirNeighboursAndEveryEdgeIsBetweenNodes() {
    Map<String, Object> one = structure('Account', 1);
    Map<String, Object> two = structure('Account', 5);
    Map<String, Object> nodes = (Map<String, Object>) two.get('nodes');

    Assert.isTrue(nodes.size() >= ((Map<String, Object>) one.get('nodes')).size());
    Assert.isTrue(nodes.size() <= 12);
    Set<String> keys = new Set<String>();
    for (Map<String, Object> edge : edges(two)) {
      Assert.isTrue(nodes.containsKey((String) edge.get('parent')) && nodes.containsKey((String) edge.get('child')), String.valueOf(edge));
      Assert.isTrue(keys.add(edge.get('parent') + '|' + edge.get('child') + '|' + edge.get('field')), 'one edge per lookup');
    }
  }

  @IsTest
  static void aNameThatIsNoObjectIsRefused() {
    try {
      ReformApi.scaffold('No_Such_Thing__c', 1);
      Assert.fail('refused');
    } catch (AuraHandledException refused) {
      Assert.areEqual('There is no object named No_Such_Thing__c that you can see', refused.getMessage());
    }
  }

  // Takes what would be deployed, as a test cannot deploy; or refuses, as an org can.
  private class Recorder implements ReformScaffold.Deployer {
    List<Metadata.DeployContainer> sent = new List<Metadata.DeployContainer>();
    String refusal;

    public Id deploy(Metadata.DeployContainer container) {
      if (refusal != null) {
        throw new ReformEngine.ReformException(refusal);
      }
      sent.add(container);
      return '0Af000000000001';
    }
  }

  private static final String TYPE_NAME = String.valueOf(Reform_Blueprint__mdt.SObjectType).removeEnd('__mdt');
  private static final String STRUCTURE_FIELD = Reform_Blueprint__mdt.Structure__c.getDescribe().getName();

  private static String refusalOf(String apiName, String structure) {
    try {
      ReformApi.saveStructure(apiName, 'Account', structure);
      Assert.fail(apiName + ' should be refused');
    } catch (AuraHandledException refused) {
      return refused.getMessage();
    }
    return null;
  }

  @IsTest
  static void aStructureIsSentToBeDeployedUnderANewName() {
    ReformBlueprints.use(new List<Reform_Blueprint__mdt>());
    Recorder deploying = new Recorder();
    ReformScaffold.deployer = deploying;
    String drawn = ReformApi.scaffold('Account', 1);

    ReformScaffold.Saved saved = ReformApi.saveStructure('accounts_around', 'Account', drawn);

    Assert.areEqual('0Af000000000001', String.valueOf(saved.jobId).left(15));
    Assert.isNull(saved.refusal);
    Assert.areEqual(1, deploying.sent.size());
    Metadata.CustomMetadata record = (Metadata.CustomMetadata) deploying.sent[0].getMetadata()[0];
    Assert.areEqual(TYPE_NAME + '.accounts_around', record.fullName);
    Assert.areEqual('accounts_around', record.label);
    Map<String, Object> values = new Map<String, Object>();
    for (Metadata.CustomMetadataValue value : record.values) {
      values.put(value.field, value.value);
    }
    Assert.areEqual(drawn, values.get(STRUCTURE_FIELD));
    Assert.areEqual('Account', values.get(Reform_Blueprint__mdt.Sobject_Name__c.getDescribe().getName()));

    // The same record as a file, for a project's source.
    Assert.areEqual('customMetadata/' + TYPE_NAME + '.accounts_around.md-meta.xml', saved.fileName);
    Assert.isTrue(saved.file.contains('<field>' + STRUCTURE_FIELD + '</field>'), saved.file);
    Assert.isTrue(saved.file.contains(drawn.escapeXml()), 'the structure, escaped as XML text');

    // It is stored once the deployment is done, and a navigator can then use it by name.
    Assert.isFalse(ReformApi.isStored('accounts_around'), 'not yet: the deployment finishes later');
    ReformBlueprints.use(
      new List<Reform_Blueprint__mdt>{ new Reform_Blueprint__mdt(MasterLabel = 'accounts_around', DeveloperName = 'accounts_around', Sobject_Name__c = 'Account', Structure__c = drawn) }
    );
    Assert.isTrue(ReformApi.isStored('Accounts_Around'));
    Assert.areEqual(drawn, ReformApi.structure('accounts_around'));
    Assert.isFalse(ReformApi.isStored(' '));
  }

  @IsTest
  static void aNameTakenOrNotAnApiNameIsRefused() {
    ReformBlueprints.use(new List<Reform_Blueprint__mdt>{ new Reform_Blueprint__mdt(MasterLabel = 'taken', DeveloperName = 'taken', Sobject_Name__c = 'Account') });
    Recorder deploying = new Recorder();
    ReformScaffold.deployer = deploying;
    String drawn = ReformApi.scaffold('Account', 1);

    Assert.areEqual('A blueprint named Taken is already stored', refusalOf('Taken', drawn));
    Assert.areEqual('Give the structure an API name', refusalOf('  ', drawn));
    for (String wrong : new List<String>{ 'two words', '9lives', 'double__underscore', 'trailing_', 'x'.repeat(41) }) {
      Assert.isTrue(refusalOf(wrong, drawn).startsWith('An API name starts with a letter'), wrong);
    }
    Assert.isTrue(deploying.sent.isEmpty(), 'nothing was sent');
  }

  @IsTest
  static void aStructureThatDoesNotResolveIsNotSent() {
    ReformBlueprints.use(new List<Reform_Blueprint__mdt>());
    Recorder deploying = new Recorder();
    ReformScaffold.deployer = deploying;

    String refused = refusalOf('broken', '{"nodes":{"gone":{"blueprint":"No_Such_Blueprint"}},"edges":[]}');

    Assert.isTrue(refused.startsWith('The structure was not saved: Structure names the blueprint No_Such_Blueprint'), refused);
    Assert.isTrue(deploying.sent.isEmpty());
  }

  @IsTest
  static void anOrgThatRefusesTheDeploymentGivesTheFileInstead() {
    ReformBlueprints.use(new List<Reform_Blueprint__mdt>());
    Recorder deploying = new Recorder();
    deploying.refusal = 'Apex in this package may not deploy metadata here';
    ReformScaffold.deployer = deploying;
    String drawn = ReformApi.scaffold('Account', 1);

    ReformScaffold.Saved saved = ReformApi.saveStructure('accounts_around', 'Account', drawn);

    Assert.isNull(saved.jobId);
    Assert.areEqual('Apex in this package may not deploy metadata here', saved.refusal);
    Assert.isTrue(saved.file.contains(drawn.escapeXml()));
  }

  @IsTest
  static void onlyAPersonWhoMayCustomizeTheApplicationSaves() {
    ReformBlueprints.use(new List<Reform_Blueprint__mdt>());
    Recorder deploying = new Recorder();
    ReformScaffold.deployer = deploying;
    String drawn = ReformApi.scaffold('Account', 1);
    User plain = new User(
      ProfileId = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1].Id,
      LastName = 'Plain',
      Alias = 'plain',
      Email = 'plain@scaffold.example.com',
      Username = 'plain.' + UserInfo.getOrganizationId() + '.' + System.now().getTime() + '@scaffold.example.com',
      TimeZoneSidKey = 'GMT',
      LocaleSidKey = 'en_US',
      EmailEncodingKey = 'UTF-8',
      LanguageLocaleKey = 'en_US'
    );

    System.runAs(plain) {
      Assert.areEqual('Saving a structure needs the permission to customize the application, as editing it in Setup does', refusalOf('accounts_around', drawn));
    }
    Assert.isTrue(deploying.sent.isEmpty());
  }
}
