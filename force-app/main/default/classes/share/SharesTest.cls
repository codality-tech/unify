@IsTest
private class SharesTest {
  // The three levels a team is given on an account in the prototype this was lifted from: the
  // account, not its opportunities or cases.
  private static final Map<String, String> ACCOUNT_ONLY = new Map<String, String>{
    'AccountAccessLevel' => 'Edit',
    'OpportunityAccessLevel' => 'None',
    'CaseAccessLevel' => 'None'
  };

  private static Id someGroup() {
    return inj.IdUtil.generateId(Group.SObjectType);
  }

  private static List<String> namesOf(List<SObjectField> fields) {
    List<String> names = new List<String>();
    for (SObjectField field : fields) {
      names.add(String.valueOf(field));
    }
    return names;
  }

  private static Shares.GeneralException refusal(Callable attempt) {
    try {
      attempt.call(null, null);
    } catch (Shares.GeneralException expected) {
      return expected;
    }
    Assert.fail('expected a Shares.GeneralException');
    return null;
  }

  @IsTest
  static void anAccountNamesItsRecordByAccountIdAndGivesAccessFieldByField() {
    Shares.IShareObject shares = Shares.of(Account.SObjectType);

    Assert.areEqual(AccountShare.SObjectType, shares.token());
    Assert.areEqual(AccountShare.AccountId, shares.recordField());
    List<String> access = namesOf(shares.accessFields());
    Assert.isTrue(
      new Set<String>(access).containsAll(new Set<String>{ 'AccountAccessLevel', 'CaseAccessLevel', 'OpportunityAccessLevel' }),
      String.valueOf(access)
    );
    List<String> sorted = access.clone();
    sorted.sort();
    Assert.areEqual(sorted, access, 'in name order');

    Id accountId = inj.IdUtil.generateId(Account.SObjectType);
    Id groupId = someGroup();
    SObject row = shares.make(accountId, groupId, ACCOUNT_ONLY);

    Assert.isInstanceOfType(row, AccountShare.class);
    Assert.areEqual(
      new Map<String, Object>{
        'AccountId' => accountId,
        'UserOrGroupId' => groupId,
        'AccountAccessLevel' => 'Edit',
        'OpportunityAccessLevel' => 'None',
        'CaseAccessLevel' => 'None'
      },
      row.getPopulatedFieldsAsMap(),
      'each access field holds its own level, and the row cause is left for the platform to write as Manual'
    );
  }

  @IsTest
  static void oneLevelIsRefusedWhereAShareObjectHasSeveralAccessFields() {
    Shares.IShareObject shares = Shares.of(Account.SObjectType);
    Id accountId = inj.IdUtil.generateId(Account.SObjectType);

    Shares.GeneralException refused = refusal(new MakeOne(shares, accountId, someGroup(), 'Edit'));

    Assert.isTrue(refused.getMessage().startsWith('AccountShare gives access by AccountAccessLevel, '), refused.getMessage());
    Assert.isTrue(refused.getMessage().contains('OpportunityAccessLevel'), refused.getMessage());
  }

  @IsTest
  static void olderStandardObjectsNameTheRecordByTheirOwnId() {
    for (SObjectType objectType : new List<SObjectType>{
      Opportunity.SObjectType,
      Case.SObjectType,
      Contact.SObjectType,
      Lead.SObjectType
    }) {
      String name = String.valueOf(objectType);
      Shares.IShareObject shares = Shares.of(objectType);

      Assert.areEqual(name + 'Share', String.valueOf(shares.token()));
      Assert.areEqual(name + 'Id', String.valueOf(shares.recordField()));
      Assert.areEqual(new List<String>{ name + 'AccessLevel' }, namesOf(shares.accessFields()));
    }

    Id opportunityId = inj.IdUtil.generateId(Opportunity.SObjectType);
    Id userId = UserInfo.getUserId();
    SObject row = Shares.of(Opportunity.SObjectType).make(opportunityId, userId, 'Read');
    Assert.areEqual(
      new Map<String, Object>{ 'OpportunityId' => opportunityId, 'UserOrGroupId' => userId, 'OpportunityAccessLevel' => 'Read' },
      row.getPopulatedFieldsAsMap()
    );

    // A newer object that still names its record by its own Id: it is read from the fields, not
    // from a list. (Named at run time: its share object is there only while it is not public.)
    inj.IModel individual = Unify.s.model('Individual');
    if (individual != null && Unify.s.model('IndividualShare') != null) {
      Assert.areEqual('IndividualId', String.valueOf(Shares.of(individual.token()).recordField()));
    }
  }

  @IsTest
  static void newerStandardObjectsNameTheRecordByParentId() {
    // Named at run time, so the package does not depend on any of them; the first one this org
    // has a share object for is used. FinancialAccountShare and BranchUnitShare are of this kind.
    inj.IModel found;
    for (String candidate : new List<String>{ 'WorkOrder', 'ListEmail', 'Macro', 'QuickText', 'Location' }) {
      if (Unify.s.model(candidate) != null && Unify.s.model(candidate + 'Share') != null) {
        found = Unify.s.model(candidate);
        break;
      }
    }
    if (found == null) {
      return; // none of them is shared one by one here
    }

    Shares.IShareObject shares = Shares.of(found);
    Assert.areEqual(found.name() + 'Share', String.valueOf(shares.token()));
    Assert.areEqual('ParentId', String.valueOf(shares.recordField()));
    Assert.areEqual(new List<String>{ 'AccessLevel' }, namesOf(shares.accessFields()));

    Id recordId = inj.IdUtil.generateId(found.token());
    Id groupId = someGroup();
    SObject row = shares.make(recordId, groupId, 'Edit');
    Assert.areEqual(
      new Map<String, Object>{ 'ParentId' => recordId, 'UserOrGroupId' => groupId, 'AccessLevel' => 'Edit' },
      row.getPopulatedFieldsAsMap()
    );
  }

  @IsTest
  static void aCustomObjectsShareObjectIsNamedFromTheObject() {
    Assert.areEqual('Job__Share', Shares.shareNameOf('Job__c'));
    Assert.areEqual('ns__Job__Share', Shares.shareNameOf('ns__Job__c'));
    Assert.areEqual('AccountShare', Shares.shareNameOf('Account'));
    Assert.areEqual('FinancialAccountShare', Shares.shareNameOf('FinancialAccount'));

    // Reform_Private_Sample__c is privately shared, so it has a share object, found by that name
    // (with the package's prefix where the org has one).
    String name = Unify.s.model(Reform_Private_Sample__c.SObjectType).name();
    Shares.IShareObject samples = Shares.of(Reform_Private_Sample__c.SObjectType);

    Assert.areEqual(name.removeEnd('__c') + '__Share', String.valueOf(samples.token()));
    Assert.areEqual('ParentId', String.valueOf(samples.recordField()));
    Assert.areEqual(new List<String>{ 'AccessLevel' }, namesOf(samples.accessFields()));

    // Rollup_Sample_Parent__c is public read-only inside the org but private to external users, and
    // that is enough for a share object.
    String parents = Unify.s.model(Rollup_Sample_Parent__c.SObjectType).name();
    Assert.areEqual(parents.removeEnd('__c') + '__Share', String.valueOf(Shares.of(Rollup_Sample_Parent__c.SObjectType).token()));
  }

  @IsTest
  static void anObjectWithoutAShareObjectIsRefused() {
    // A task is shared by the record it is about, so there is no TaskShare.
    Shares.GeneralException refused = refusal(new Resolve(Task.SObjectType));

    Assert.isTrue(refused.getMessage().startsWith('Task has no share object (TaskShare)'), refused.getMessage());

    refused = refusal(new Resolve(AccountShare.SObjectType));
    Assert.isTrue(refused.getMessage().startsWith('AccountShare has no share object'), refused.getMessage());

    refused = refusal(new Resolve(null));
    Assert.areEqual('Shares.of needs an object type', refused.getMessage());
  }

  @IsTest
  static void aRowHoldsWhatWasAskedAndNothingElse() {
    Shares.IShareObject shares = Shares.of(Account.SObjectType);
    Id accountId = inj.IdUtil.generateId(Account.SObjectType);
    Id userId = UserInfo.getUserId();

    SObject manual = shares.make(accountId, userId, ACCOUNT_ONLY, 'manual');
    Assert.isFalse(manual.isSet('RowCause'), 'Manual is the platform\'s to write');

    SObject caused = shares.make(accountId, userId, new Map<String, String>{ 'accountaccesslevel' => 'Read', 'OpportunityAccessLevel' => 'Read', 'CaseAccessLevel' => 'None' }, 'Advisor__c');
    Assert.areEqual(
      new Map<String, Object>{
        'AccountId' => accountId,
        'UserOrGroupId' => userId,
        'AccountAccessLevel' => 'Read',
        'OpportunityAccessLevel' => 'Read',
        'CaseAccessLevel' => 'None',
        'RowCause' => 'Advisor__c'
      },
      caused.getPopulatedFieldsAsMap(),
      'a field is found whatever the case of its name'
    );

    SObject only = shares.make(accountId, userId, new Map<String, String>{ 'AccountAccessLevel' => 'Read' });
    Assert.areEqual(
      new Map<String, Object>{ 'AccountId' => accountId, 'UserOrGroupId' => userId, 'AccountAccessLevel' => 'Read' },
      only.getPopulatedFieldsAsMap(),
      'an access field not named is not filled in'
    );
  }

  @IsTest
  static void aRowIsRefusedWhenItCannotBeSaved() {
    Shares.IShareObject shares = Shares.of(Account.SObjectType);
    Id accountId = inj.IdUtil.generateId(Account.SObjectType);
    Id groupId = someGroup();

    Shares.GeneralException refused = refusal(new MakeMany(shares, accountId, groupId, new Map<String, String>{ 'AccessLevel' => 'Edit' }));
    Assert.isTrue(refused.getMessage().startsWith('AccountShare has no access field AccessLevel; its access fields are AccountAccessLevel'), refused.getMessage());

    refused = refusal(new MakeMany(shares, accountId, groupId, new Map<String, String>{ 'AccountId' => 'Edit' }));
    Assert.isTrue(refused.getMessage().startsWith('AccountShare has no access field AccountId'), 'the record field is not an access field');

    refused = refusal(new MakeMany(shares, accountId, groupId, new Map<String, String>()));
    Assert.isTrue(refused.getMessage().startsWith('A row of AccountShare needs the level of AccountAccessLevel'), refused.getMessage());

    Id contactId = inj.IdUtil.generateId(Contact.SObjectType);
    refused = refusal(new MakeMany(shares, contactId, groupId, ACCOUNT_ONLY));
    Assert.areEqual('A row of AccountShare needs a record of Account, not ' + contactId, refused.getMessage());

    refused = refusal(new MakeMany(shares, null, groupId, ACCOUNT_ONLY));
    Assert.areEqual('A row of AccountShare needs a record of Account, not null', refused.getMessage());

    refused = refusal(new MakeMany(shares, accountId, contactId, ACCOUNT_ONLY));
    Assert.areEqual('A row of AccountShare needs a user or a group, not ' + contactId, refused.getMessage());
  }

  @IsTest
  static void theRecordIsReadBackFromARow() {
    Shares.IShareObject shares = Shares.of(Account.SObjectType);
    Id accountId = inj.IdUtil.generateId(Account.SObjectType);

    Assert.areEqual(accountId, shares.recordOf(shares.make(accountId, someGroup(), ACCOUNT_ONLY)));
    Assert.isNull(shares.recordOf(null));

    Shares.GeneralException refused = refusal(new ReadBack(shares, new CaseShare()));
    Assert.areEqual('A row of CaseShare is not a row of AccountShare', refused.getMessage());
  }

  @IsTest
  static void queriesReadTheRowsOfRecordsOrToGranteesByRowCause() {
    Shares.IShareObject shares = Shares.of(Opportunity.SObjectType);
    Id opportunityId = inj.IdUtil.generateId(Opportunity.SObjectType);
    Id userId = UserInfo.getUserId();

    String ofRecords = shares.queryOf(new Set<Id>{ opportunityId }, 'Manual').toSoql();
    Assert.areEqual(
      'SELECT Id, OpportunityId, UserOrGroupId, RowCause, OpportunityAccessLevel FROM OpportunityShare' +
        ' WHERE (OpportunityId IN (\'' + opportunityId + '\') AND RowCause = \'Manual\')',
      ofRecords
    );

    String toUsers = shares.queryTo(new Set<Id>{ userId }, null).toSoql();
    Assert.areEqual(
      'SELECT Id, OpportunityId, UserOrGroupId, RowCause, OpportunityAccessLevel FROM OpportunityShare' +
        ' WHERE (UserOrGroupId IN (\'' + userId + '\'))',
      toUsers,
      'no row cause: every cause'
    );
  }

  @IsTest
  static void thePlatformTakesTheQueryOfAccountShares() {
    Account owned = new Account(Name = 'Shared');
    insert owned;
    Shares.IShareObject shares = Shares.of(Account.SObjectType);

    // Where accounts are public, as in a new org, they have no share rows at all; the query, with
    // every access field AccountShare has, must still be one the platform takes.
    for (SObject row : shares.queryOf(new Set<Id>{ owned.Id }, null).run()) {
      Assert.areEqual(owned.Id, shares.recordOf(row));
    }
  }

  @IsTest
  static void aRowIsSavedAsManualAndReadBackByRecordGranteeAndRowCause() {
    Group team = new Group(Name = 'Shares test', Type = 'Regular');
    System.runAs(new User(Id = UserInfo.getUserId())) {
      insert team; // a setup object, saved apart from the record
    }
    Reform_Private_Sample__c record = new Reform_Private_Sample__c(Name = 'Shared');
    insert record;
    Shares.IShareObject shares = Shares.of(Reform_Private_Sample__c.SObjectType);
    Set<Id> recordIds = new Set<Id>{ record.Id };

    insert shares.make(record.Id, team.Id, 'Read');

    List<SObject> manual = shares.queryOf(recordIds, 'Manual').run();
    Assert.areEqual(1, manual.size(), 'saved without a row cause, the row is Manual');
    Assert.areEqual(team.Id, manual[0].get('UserOrGroupId'));
    Assert.areEqual('Read', manual[0].get('AccessLevel'));
    Assert.areEqual('Manual', manual[0].get('RowCause'));

    List<SObject> owner = shares.queryOf(recordIds, 'Owner').run();
    Assert.areEqual(1, owner.size(), 'a private record has its owner\'s row');
    Assert.areEqual(UserInfo.getUserId(), owner[0].get('UserOrGroupId'));
    Assert.areEqual('All', owner[0].get('AccessLevel'));
    Assert.areEqual(2, shares.queryOf(recordIds, null).run().size(), 'every cause');

    List<SObject> toTeam = shares.queryTo(new Set<Id>{ team.Id }, 'Manual').run();
    Assert.areEqual(1, toTeam.size());
    Assert.areEqual(record.Id, shares.recordOf(toTeam[0]));
    Assert.isTrue(shares.queryTo(new Set<Id>{ team.Id }, 'Owner').run().isEmpty());
  }

  @IsTest
  static void aModelsApplicationRunsTheQueries() {
    Id accountId = inj.IdUtil.generateId(Account.SObjectType);
    AccountShare canned = new AccountShare(AccountId = accountId, UserOrGroupId = someGroup(), AccountAccessLevel = 'Edit');
    inj.MockScheme scheme = new inj.MockScheme().returning(AccountShare.SObjectType, new List<SObject>{ canned });
    inj.IApplication app = inj.Application.make(scheme);

    Shares.IShareObject shares = Shares.of(app.model(Account.SObjectType));
    List<SObject> rows = shares.queryOf(new Set<Id>{ accountId }, 'Manual').run();

    Assert.areEqual(1, rows.size());
    Assert.areEqual(accountId, shares.recordOf(rows[0]));
    Assert.areEqual(1, scheme.queries().size());
    Assert.isTrue(scheme.queries()[0].contains('FROM AccountShare WHERE (AccountId IN :a0 AND RowCause = :a1)'), scheme.queries()[0]);
    Assert.areEqual('Manual', scheme.bindMaps()[0].get('a1'));

    Shares.GeneralException refused = refusal(new ResolveModel(null));
    Assert.areEqual('Shares.of needs a model', refused.getMessage());
  }

  @IsTest
  static void aUserWhoCannotShareBuildsTheSameRowAsAnAdministrator() {
    Profile minimal = [SELECT Id FROM Profile WHERE Name = 'Minimum Access - Salesforce' LIMIT 1];
    User limited = new User(
      Alias = 'minacc',
      Email = 'minimal.access@example.com',
      EmailEncodingKey = 'UTF-8',
      LastName = 'Minimal',
      LanguageLocaleKey = 'en_US',
      LocaleSidKey = 'en_US',
      ProfileId = minimal.Id,
      TimeZoneSidKey = 'America/Los_Angeles',
      Username = 'minimal.access.' + Crypto.getRandomInteger() + '@example.com'
    );
    insert limited;
    Id accountId = inj.IdUtil.generateId(Account.SObjectType);
    Id groupId = someGroup();

    // The limited user first, so nothing is described before as an administrator.
    SObject theirs;
    List<SObjectField> theirFields;
    System.runAs(limited) {
      Shares.IShareObject shares = Shares.of(Account.SObjectType);
      theirs = shares.make(accountId, groupId, ACCOUNT_ONLY);
      theirFields = shares.accessFields();
    }
    Assert.areEqual(
      new Map<String, Object>{
        'AccountId' => accountId,
        'UserOrGroupId' => groupId,
        'AccountAccessLevel' => 'Edit',
        'OpportunityAccessLevel' => 'None',
        'CaseAccessLevel' => 'None'
      },
      theirs.getPopulatedFieldsAsMap()
    );
    Assert.isTrue(
      new Set<String>(namesOf(theirFields)).containsAll(new Set<String>{ 'AccountAccessLevel', 'CaseAccessLevel', 'OpportunityAccessLevel' }),
      String.valueOf(theirFields)
    );

    // The administrator's row, for good measure (describes are kept for the transaction, so this
    // half reuses what the limited user described).
    Shares.IShareObject shares = Shares.of(Account.SObjectType);
    SObject mine = shares.make(accountId, groupId, ACCOUNT_ONLY);
    Assert.areEqual(mine.getPopulatedFieldsAsMap(), theirs.getPopulatedFieldsAsMap());
    Assert.areEqual(shares.accessFields(), theirFields);
  }

  private class Resolve implements Callable {
    private SObjectType objectType;

    private Resolve(SObjectType objectType) {
      this.objectType = objectType;
    }

    public Object call(String action, Map<String, Object> args) {
      return Shares.of(objectType);
    }
  }

  private class ResolveModel implements Callable {
    private inj.IModel model;

    private ResolveModel(inj.IModel model) {
      this.model = model;
    }

    public Object call(String action, Map<String, Object> args) {
      return Shares.of(model);
    }
  }

  private class MakeOne implements Callable {
    private Shares.IShareObject shares;
    private Id recordId;
    private Id granteeId;
    private String level;

    private MakeOne(Shares.IShareObject shares, Id recordId, Id granteeId, String level) {
      this.shares = shares;
      this.recordId = recordId;
      this.granteeId = granteeId;
      this.level = level;
    }

    public Object call(String action, Map<String, Object> args) {
      return shares.make(recordId, granteeId, level);
    }
  }

  private class MakeMany implements Callable {
    private Shares.IShareObject shares;
    private Id recordId;
    private Id granteeId;
    private Map<String, String> levels;

    private MakeMany(Shares.IShareObject shares, Id recordId, Id granteeId, Map<String, String> levels) {
      this.shares = shares;
      this.recordId = recordId;
      this.granteeId = granteeId;
      this.levels = levels;
    }

    public Object call(String action, Map<String, Object> args) {
      return shares.make(recordId, granteeId, levels);
    }
  }

  private class ReadBack implements Callable {
    private Shares.IShareObject shares;
    private SObject row;

    private ReadBack(Shares.IShareObject shares, SObject row) {
      this.shares = shares;
      this.row = row;
    }

    public Object call(String action, Map<String, Object> args) {
      return shares.recordOf(row);
    }
  }
}
