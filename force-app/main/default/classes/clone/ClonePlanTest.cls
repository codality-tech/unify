/** What a plan says is wrong with its steps, and what it decides ahead of time for steps that are right. */
@IsTest
private class ClonePlanTest {
  private static CloneStep firm() {
    return new CloneStep('Firm').copying(Account.SObjectType);
  }

  private static CloneStep people() {
    return new CloneStep('People').under('Firm', Contact.AccountId);
  }

  private static String problemsOf(List<CloneStep> steps) {
    return String.join(ClonePlan.compile('Firm', steps).problems, '; ');
  }

  @IsTest
  static void aPlanIsATreeOfItsSteps() {
    ClonePlan plan = ClonePlan.compile(
      'Firm',
      new List<CloneStep>{
        people(),
        new CloneStep('Roles').under('Deals', OpportunityContactRole.OpportunityId),
        firm(),
        new CloneStep('Deals').under('Firm', Opportunity.AccountId),
        new CloneStep('Elsewhere').copying(Lead.SObjectType)
      }
    );

    Assert.isTrue(plan.isSound(), String.join(plan.problems, '; '));
    Assert.areEqual(Account.SObjectType, plan.root.model.token());
    Assert.isNull(plan.root.lookup);
    Assert.areEqual(2, plan.root.children.size());
    List<String> order = new List<String>();
    for (ClonePlan.Node node : plan.nodes()) {
      order.add(node.step.name);
    }
    Assert.areEqual(new List<String>{ 'Firm', 'People', 'Deals', 'Roles' }, order, 'the steps of this plan only, each after the one above it');
    Assert.areEqual(OpportunityContactRole.OpportunityId, plan.nodes()[3].lookup);
    Assert.areEqual('Deals', plan.nodes()[3].above.step.name);
  }

  @IsTest
  static void aPlanMustStartAtAStepWithNoParent() {
    Assert.areEqual('There is no step named Firm', problemsOf(new List<CloneStep>{ people() }));
    Assert.areEqual(
      'People does not start a plan: it sits under Firm',
      String.join(ClonePlan.compile('People', new List<CloneStep>{ firm(), people() }).problems, '; ')
    );
  }

  @IsTest
  static void namesThatDoNotResolveAreReportedWithTheirStep() {
    CloneStep noObject = firm();
    noObject.objectName = 'Nope__c';
    Assert.areEqual('Step Firm: unknown object Nope__c', problemsOf(new List<CloneStep>{ noObject, people() }), 'and the steps beneath are not looked at');

    CloneStep noLookup = people();
    noLookup.lookupField = null;
    Assert.areEqual('Step People: it has no lookup field to tie it to Firm', problemsOf(new List<CloneStep>{ firm(), noLookup }));

    CloneStep wrongLookup = people();
    wrongLookup.lookupField = 'Nope__c';
    Assert.areEqual('Step People: Contact has no field Nope__c', problemsOf(new List<CloneStep>{ firm(), wrongLookup }));

    CloneStep elsewhere = people();
    elsewhere.lookupField = 'ReportsToId';
    Assert.areEqual('Step People: Contact.ReportsToId does not point at Account', problemsOf(new List<CloneStep>{ firm(), elsewhere }));

    CloneStep skipsNothing = firm();
    skipsNothing.leaveOut = 'Rating, Nope__c';
    Assert.areEqual('Step Firm: Account has no field Nope__c', problemsOf(new List<CloneStep>{ skipsNothing }));
  }

  @IsTest
  static void filtersAreReadAndBelongBeneathTheStart() {
    Assert.areEqual(
      'Step Firm: the step that starts a plan takes no filter: the records to copy are named when the plan is run',
      problemsOf(new List<CloneStep>{ firm().matching('Rating = \'Hot\'') })
    );
    String unreadable = problemsOf(new List<CloneStep>{ firm(), people().matching('Email =') });
    Assert.isTrue(unreadable.startsWith('Step People: filter: '), unreadable);
    String unknown = problemsOf(new List<CloneStep>{ firm(), people().matching('Nope__c = 1') });
    Assert.isTrue(unknown.startsWith('Step People: filter: '), unknown);

    ClonePlan sound = ClonePlan.compile('Firm', new List<CloneStep>{ firm(), people().matching('Email != NULL AND Account.Rating = \'Hot\'') });
    Assert.isTrue(sound.isSound(), String.join(sound.problems, '; '));
    Assert.isNotNull(sound.nodes()[1].filter);
  }

  @IsTest
  static void valuesAreFieldsSetWithEqualsAndJoinedByAnd() {
    ClonePlan plan = ClonePlan.compile(
      'Firm',
      new List<CloneStep>{ firm().setting('Rating = \'Cold\' AND NumberOfEmployees = 12 AND AnnualRevenue = 1.5 AND Industry = NULL') }
    );
    Assert.isTrue(plan.isSound(), String.join(plan.problems, '; '));
    Map<SObjectField, Object> values = plan.root.values;
    Assert.areEqual('Cold', values.get(Account.Rating));
    Assert.isTrue(values.get(Account.NumberOfEmployees) instanceof Integer, 'a whole-number field is given a whole number');
    Assert.areEqual(12, values.get(Account.NumberOfEmployees));
    Assert.areEqual(1.5, values.get(Account.AnnualRevenue));
    Assert.isTrue(values.containsKey(Account.Industry), 'set to nothing, which is not the same as not set');
    Assert.isNull(values.get(Account.Industry));

    String notPlain = 'Step Firm: values must be fields of Account set with = and joined by AND';
    Assert.areEqual(notPlain, problemsOf(new List<CloneStep>{ firm().setting('Rating = \'Cold\' OR Rating = \'Hot\'') }));
    Assert.areEqual(notPlain, problemsOf(new List<CloneStep>{ firm().setting('NumberOfEmployees > 5') }));
    Assert.areEqual(notPlain, problemsOf(new List<CloneStep>{ firm().setting('NOT (Rating = \'Cold\')') }));
    Assert.areEqual(notPlain, problemsOf(new List<CloneStep>{ firm().setting('Owner.Name = \'Someone\'') }));
    String unreadable = problemsOf(new List<CloneStep>{ firm().setting('Rating =') });
    Assert.isTrue(unreadable.startsWith('Step Firm: values: '), unreadable);
    Assert.areEqual(
      'Step People: values: Birthdate takes a date such as 2026-12-31, not the date literal TODAY',
      problemsOf(new List<CloneStep>{ firm(), people().setting('Birthdate = TODAY') })
    );
  }

  /**
   * A user on the running user's profile who may read and edit the sample parent's fields. Where the
   * profile has no access to them (a fresh org, a package build), a field is left out for that.
   */
  private static User sampleEditor() {
    User made = new User(
      ProfileId = UserInfo.getProfileId(),
      LastName = 'Editor',
      Alias = 'editor',
      Email = 'editor@clone.example.com',
      Username = 'editor.' + UserInfo.getOrganizationId() + '.' + System.now().getTime() + '@clone.example.com',
      TimeZoneSidKey = 'GMT',
      LocaleSidKey = 'en_US',
      EmailEncodingKey = 'UTF-8',
      LanguageLocaleKey = 'en_US'
    );
    insert made;
    PermissionSet granted = new PermissionSet(Name = 'Clone_Plan_Test', Label = 'Clone Plan Test');
    insert granted;
    String parent = String.valueOf(Rollup_Sample_Parent__c.SObjectType);
    List<FieldPermissions> fields = new List<FieldPermissions>();
    for (SObjectField field : new List<SObjectField>{ Rollup_Sample_Parent__c.Child_Count__c, Rollup_Sample_Parent__c.Kinds__c, Rollup_Sample_Parent__c.Code__c }) {
      fields.add(new FieldPermissions(ParentId = granted.Id, SobjectType = parent, Field = parent + '.' + field.getDescribe().getName(), PermissionsRead = true, PermissionsEdit = true));
    }
    insert fields;
    insert new PermissionSetAssignment(AssigneeId = made.Id, PermissionSetId = granted.Id);
    return made;
  }

  @IsTest
  static void aCopyTakesWhatCanBeFilledInOnANewRecord() {
    Set<SObjectField> copied;
    System.runAs(sampleEditor()) {
      ClonePlan plan = ClonePlan.compile(
        'Parent',
        new List<CloneStep>{ new CloneStep('Parent').copying(Rollup_Sample_Parent__c.SObjectType).leavingOut(new Set<SObjectField>{ Rollup_Sample_Parent__c.Kinds__c }) }
      );
      copied = plan.root.copiedFields();
    }

    Assert.isTrue(copied.contains(Rollup_Sample_Parent__c.Name));
    Assert.isTrue(copied.contains(Rollup_Sample_Parent__c.Child_Count__c));
    Assert.isFalse(copied.contains(Rollup_Sample_Parent__c.Kinds__c), 'left out by the step');
    Assert.isFalse(copied.contains(Rollup_Sample_Parent__c.Code__c), 'a field that must be unique cannot be copied');
    Assert.isFalse(copied.contains(Rollup_Sample_Parent__c.OwnerId), 'the copy belongs to whoever makes it');
    Assert.isFalse(copied.contains(Rollup_Sample_Parent__c.Id));
    Assert.isFalse(copied.contains(Rollup_Sample_Parent__c.CreatedDate));
  }

  @IsTest
  static void aCopyIsANewRecordLikeItsOriginal() {
    ClonePlan plan = ClonePlan.compile(
      'Firm',
      new List<CloneStep>{ firm().suffixed(' II').setting('Rating = \'Cold\''), people().suffixed(' II') }
    );
    Account original = new Account(Id = inj.IdUtil.generateId(Account.SObjectType), Name = 'Acme', Rating = 'Hot', Industry = 'Energy');
    Contact person = new Contact(Id = inj.IdUtil.generateId(Contact.SObjectType), LastName = 'Ada', AccountId = original.Id);

    Account copy = (Account) plan.root.copyOf(original);
    Contact personCopy = (Contact) plan.nodes()[1].copyOf(person);

    Assert.isNull(copy.Id);
    Assert.areEqual('Acme II', copy.Name);
    Assert.areEqual('Cold', copy.Rating);
    Assert.areEqual('Energy', copy.Industry);
    Assert.areEqual('Hot', original.Rating, 'the original is not touched');
    Assert.isNull(personCopy.AccountId, 'the tie to the parent is left for the unit of work, which knows the parent\'s copy');
    Assert.areEqual('Ada', personCopy.LastName, 'a contact\'s name is not one field that can be written, so it takes no suffix');
  }

  // The org may have no record types, so the choice is tested over made-up ones, and the master
  // (which every object has) is checked against what describe reports.
  @IsTest
  static void aCopyKeepsItsRecordTypeOnlyWhenTheCopierMayUseIt() {
    ClonePlan.Node root = ClonePlan.compile('Firm', new List<CloneStep>{ firm() }).root;
    Id theirs = inj.IdUtil.generateId(Schema.SObjectType.RecordType.getSObjectType());
    Id another = inj.IdUtil.generateId(Schema.SObjectType.RecordType.getSObjectType());

    Assert.isTrue(root.keepsRecordType(theirs, new Set<Id>{ theirs }));
    Assert.isFalse(root.keepsRecordType(another, new Set<Id>{ theirs }), 'one the copier may not use is left for the platform to choose');
    Assert.isFalse(root.keepsRecordType(null, new Set<Id>{ theirs }), 'a master record names none, and the copy takes the copier\'s');
    for (Schema.RecordTypeInfo info : Account.SObjectType.getDescribe().getRecordTypeInfos()) {
      if (info.isMaster()) {
        Assert.isFalse(root.usableRecordTypes().contains(info.getRecordTypeId()), 'the master is never kept: the platform may refuse it');
      } else if (info.isActive() && info.isAvailable()) {
        Assert.isTrue(root.usableRecordTypes().contains(info.getRecordTypeId()));
      }
    }
  }
}
