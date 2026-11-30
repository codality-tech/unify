/**
 * The access lens, asked by someone who is not an administrator: what a colleague can do with
 * records they share, records the asker cannot read are not answered, and nobody without the
 * permission is answered at all. Reform_Private_Sample__c is shared privately, so only shares stand
 * between a user and another person's record.
 */
@IsTest
private class ReformLensTest {
  // Two users on the Salesforce Platform licence, which a Developer org has more of than the full one.
  private static User user(String lastName, Boolean lens) {
    User made = new User(
      ProfileId = [SELECT Id FROM Profile WHERE Name = 'Standard Platform User'].Id,
      LastName = lastName,
      Alias = lastName.left(5).toLowerCase(),
      Email = lastName.toLowerCase() + '@lens.example.com',
      Username = lastName.toLowerCase() + '.' + UserInfo.getOrganizationId() + '.' + System.now().getTime() + '@lens.example.com',
      TimeZoneSidKey = 'GMT',
      LocaleSidKey = 'en_US',
      EmailEncodingKey = 'UTF-8',
      LanguageLocaleKey = 'en_US'
    );
    // Users and permission sets are setup objects: saved as another "user" so the test can save records afterwards.
    System.runAs(new User(Id = UserInfo.getUserId())) {
      insert made;
      PermissionSet granted = new PermissionSet(Name = 'Lens_Test_' + lastName, Label = 'Lens Test ' + lastName);
      insert granted;
      insert new ObjectPermissions(
        ParentId = granted.Id,
        SobjectType = String.valueOf(Reform_Private_Sample__c.SObjectType),
        PermissionsRead = true,
        PermissionsCreate = true,
        PermissionsEdit = true
      );
      List<PermissionSetAssignment> assigned = new List<PermissionSetAssignment>{
        new PermissionSetAssignment(AssigneeId = made.Id, PermissionSetId = granted.Id)
      };
      if (lens) {
        assigned.add(
          new PermissionSetAssignment(AssigneeId = made.Id, PermissionSetId = [SELECT Id FROM PermissionSet WHERE Name = :ReformLens.PERMISSION].Id)
        );
      }
      insert assigned;
    }
    return made;
  }

  // A record owned by the user running the test, shared with each user at the level given (or not at all).
  private static Id sample(String name, Map<User, String> sharedAs) {
    Reform_Private_Sample__c made = new Reform_Private_Sample__c(Name = name);
    insert made;
    List<Reform_Private_Sample__Share> shares = new List<Reform_Private_Sample__Share>();
    for (User shared : sharedAs.keySet()) {
      shares.add(new Reform_Private_Sample__Share(ParentId = made.Id, UserOrGroupId = shared.Id, AccessLevel = sharedAs.get(shared), RowCause = 'Manual'));
    }
    insert shares;
    return made.Id;
  }

  @IsTest
  static void theLensSaysWhatAColleagueCanDoWithRecordsTheAskerCanRead() {
    User architect = user('Architect', true);
    User colleague = user('Colleague', false);
    Id unseen = sample('Unseen', new Map<User, String>{ architect => 'Read' });
    Id read = sample('Read', new Map<User, String>{ architect => 'Read', colleague => 'Read' });
    Id edited = sample('Edited', new Map<User, String>{ architect => 'Read', colleague => 'Edit' });

    Map<Id, String> levels;
    System.runAs(architect) {
      Assert.isTrue(ReformApi.lensAllowed());
      levels = ReformApi.recordAccess(colleague.Id, new List<Id>{ unseen, read, edited });
    }

    Assert.areEqual('None', levels.get(unseen), 'shared with the architect only');
    Assert.areEqual('Read', levels.get(read));
    Assert.areEqual('Edit', levels.get(edited));
  }

  /**
   * For some objects the platform answers All, in MaxAccessLevel and in HasAllAccess, for a record the
   * user cannot read (a branch unit in Financial Services Cloud, seen at API 68). No object here does
   * that, so the answers are made up: the level is the highest one reached without a gap.
   */
  @IsTest
  static void theLevelIsWhatTheAnswersReachWithoutAGap() {
    Assert.areEqual('None', ReformLens.levelOf(answer(false, false, false, false, true, 'All')), 'All by itself, for a record that cannot be read');
    Assert.areEqual('Read', ReformLens.levelOf(answer(true, false, false, false, true, 'All')), 'read, and All by itself');
    Assert.areEqual('Edit', ReformLens.levelOf(answer(true, true, false, false, false, 'Edit')));
    Assert.areEqual('Delete', ReformLens.levelOf(answer(true, true, true, false, false, 'Delete')));
    Assert.areEqual('Transfer', ReformLens.levelOf(answer(true, true, true, true, false, 'Transfer')));
    Assert.areEqual('All', ReformLens.levelOf(answer(true, true, true, true, true, 'All')));
    Assert.areEqual('None', ReformLens.levelOf(answer(false, false, false, false, false, 'None')));
  }

  // An answer as the platform gives one. Its fields cannot be set, so it is read from JSON.
  private static UserRecordAccess answer(Boolean canRead, Boolean canEdit, Boolean canDelete, Boolean canTransfer, Boolean hasAll, String maxLevel) {
    return (UserRecordAccess) JSON.deserialize(
      JSON.serialize(
        new Map<String, Object>{
          'attributes' => new Map<String, Object>{ 'type' => 'UserRecordAccess' },
          'HasReadAccess' => canRead,
          'HasEditAccess' => canEdit,
          'HasDeleteAccess' => canDelete,
          'HasTransferAccess' => canTransfer,
          'HasAllAccess' => hasAll,
          'MaxAccessLevel' => maxLevel
        }
      ),
      UserRecordAccess.class
    );
  }

  @IsTest
  static void aRecordTheAskerCannotReadIsNotAnswered() {
    User architect = user('Architect', true);
    User colleague = user('Colleague', false);
    Id theirsOnly = sample('Theirs only', new Map<User, String>{ colleague => 'Edit' });
    Id both = sample('Both', new Map<User, String>{ architect => 'Read', colleague => 'Read' });

    Map<Id, String> levels;
    System.runAs(architect) {
      levels = ReformApi.recordAccess(colleague.Id, new List<Id>{ theirsOnly, both });
    }

    Assert.isFalse(levels.containsKey(theirsOnly), 'the lens never tells more than the asker can see');
    Assert.areEqual('Read', levels.get(both));
  }

  @IsTest
  static void aRecordThePlatformCannotAnswerForIsLeftOutNotReportedUnseen() {
    User architect = user('Architect', true);
    User colleague = user('Colleague', false);
    Id shared = sample('Shared', new Map<User, String>{ architect => 'Read', colleague => 'Read' });
    Id shareRow = [SELECT Id FROM Reform_Private_Sample__Share WHERE ParentId = :shared AND UserOrGroupId = :colleague.Id].Id;

    Map<Id, String> levels;
    System.runAs(architect) {
      levels = ReformApi.recordAccess(colleague.Id, new List<Id>{ shareRow, shared, null });
    }

    Assert.isFalse(levels.containsKey(shareRow));
    Assert.areEqual('Read', levels.get(shared), 'one kind the platform will not answer for does not take the others with it');
  }

  @IsTest
  static void withoutThePermissionNobodyIsAnswered() {
    User colleague = user('Colleague', false);
    Id shared = sample('Shared', new Map<User, String>{ colleague => 'Read' });

    System.runAs(colleague) {
      Assert.isFalse(ReformApi.lensAllowed());
      try {
        ReformApi.recordAccess(UserInfo.getUserId(), new List<Id>{ shared });
        Assert.fail('refused without the permission');
      } catch (AuraHandledException refused) {
        Assert.areEqual('Seeing another user\'s access needs the Reform Access Lens permission', refused.getMessage());
      }
    }
  }

  @IsTest
  static void nothingAskedIsNothingAnswered() {
    User architect = user('Architect', true);
    System.runAs(architect) {
      Assert.isTrue(ReformApi.recordAccess(architect.Id, new List<Id>()).isEmpty());
      Assert.isTrue(ReformApi.recordAccess(null, new List<Id>{ architect.Id }).isEmpty());
    }
  }
}
