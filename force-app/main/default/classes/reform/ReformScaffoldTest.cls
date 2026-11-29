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

  /**
   * A user on the running user's profile who may edit a blueprint's structure. Saving one is done as
   * the person, and in an org where the profile has no access to the field (a package build) it fails.
   */
  private static User structureEditor() {
    User made = new User(
      ProfileId = UserInfo.getProfileId(),
      LastName = 'Editor',
      Alias = 'editor',
      Email = 'editor@scaffold.example.com',
      Username = 'editor.' + UserInfo.getOrganizationId() + '.' + System.now().getTime() + '@scaffold.example.com',
      TimeZoneSidKey = 'GMT',
      LocaleSidKey = 'en_US',
      EmailEncodingKey = 'UTF-8',
      LanguageLocaleKey = 'en_US'
    );
    // Users and permission sets are setup objects: saved as another "user" so the test can save records afterwards.
    System.runAs(new User(Id = UserInfo.getUserId())) {
      insert made;
      PermissionSet granted = new PermissionSet(Name = 'Scaffold_Test', Label = 'Scaffold Test');
      insert granted;
      insert new FieldPermissions(
        ParentId = granted.Id,
        SobjectType = Reform_Blueprint__c.SObjectType.getDescribe().getName(),
        Field = Reform_Blueprint__c.SObjectType.getDescribe().getName() + '.' + Reform_Blueprint__c.Structure__c.getDescribe().getName(),
        PermissionsRead = true,
        PermissionsEdit = true
      );
      insert new PermissionSetAssignment(AssigneeId = made.Id, PermissionSetId = granted.Id);
    }
    return made;
  }

  @IsTest
  static void aStructureIsSavedUnderANewNameAndANameTakenIsRefused() {
    System.runAs(structureEditor()) {
      String drawn = ReformApi.scaffold('Account', 1);

      Id saved = ReformApi.saveStructure('accounts_around', 'Account', drawn);

      Reform_Blueprint__c stored = [SELECT Api_Name__c, Sobject_Name__c, Structure__c FROM Reform_Blueprint__c WHERE Id = :saved];
      Assert.areEqual('Account', stored.Sobject_Name__c);
      Assert.areEqual(drawn, ReformApi.structure('accounts_around'), 'a navigator can now use it by name');
      try {
        ReformApi.saveStructure('Accounts_Around', 'Account', drawn);
        Assert.fail('refused');
      } catch (AuraHandledException refused) {
        Assert.areEqual('A blueprint named Accounts_Around is already stored', refused.getMessage());
      }
      try {
        ReformApi.saveStructure('  ', 'Account', drawn);
        Assert.fail('refused');
      } catch (AuraHandledException refused) {
        Assert.areEqual('Give the structure an API name', refused.getMessage());
      }
    }
  }
}
