/**
 * The share object of a record's object, worked out from the schema, so one piece of code reads and
 * writes share rows for any object that has them, without a class per share table. It is the start of
 * a sharing solution; the paths a record is shared along come next.
 *
 *   unif.Shares.IShareObject shares = unif.Shares.of(Account.SObjectType);
 *   SObject row = shares.make(accountId, groupId, new Map<String, String>{
 *     'AccountAccessLevel' => 'Edit', 'OpportunityAccessLevel' => 'None', 'CaseAccessLevel' => 'None'
 *   });
 *   List<SObject> manual = shares.queryOf(accountIds, 'Manual').run();
 *
 * What is worked out:
 * - The share object: a standard object's is <Name>Share (AccountShare, FinancialAccountShare), a
 *   custom object's <Name>__Share (Job__c, Job__Share). An object without one is refused.
 * - The field that names the record: ParentId where the share object has it (every custom object and
 *   most newer standard ones), else <Name>Id (AccountShare.AccountId, CaseShare.CaseId,
 *   IndividualShare.IndividualId).
 * - The access fields: the fields whose names end in AccessLevel. AccountShare has several
 *   (AccountAccessLevel, OpportunityAccessLevel, CaseAccessLevel, ContactAccessLevel); most share
 *   objects have one (AccessLevel, or <Name>AccessLevel).
 *
 * What a row gives is never read from the schema: the caller names the level of each access field.
 * The describe answers "can this field be created" for the running user, and a row has to be the
 * same whoever's save builds it.
 */
global inherited sharing class Shares {
  private static final String MANUAL = 'Manual';
  private static final String ACCESS_SUFFIX = 'accesslevel';

  global class GeneralException extends Exception {
  }

  /** The share object of the type, through the application the solutions run on (Unify.s). */
  global static IShareObject of(SObjectType objectType) {
    if (objectType == null) {
      throw new GeneralException('Shares.of needs an object type');
    }
    return of(Unify.s.model(objectType));
  }

  /**
   * The share object of the model's object. Its queries are built through the model's application,
   * so they run through that application's scheme (a MockScheme in a test).
   */
  global static IShareObject of(inj.IModel model) {
    if (model == null) {
      throw new GeneralException('Shares.of needs a model');
    }
    return new ShareObject(model);
  }

  /** One object's share object, and the rows of it. */
  global interface IShareObject {
    /** The share object: AccountShare for Account. */
    SObjectType token();

    /** The field that names the record: ParentId, or <Name>Id on the older standard objects. */
    SObjectField recordField();

    /** The fields a row gives access by, in name order. */
    List<SObjectField> accessFields();

    /** A Manual row that gives the level by the one access field; refused where there are several. */
    SObject make(Id recordId, Id userOrGroupId, String level);

    /** A Manual row that gives each access field named its level. */
    SObject make(Id recordId, Id userOrGroupId, Map<String, String> levels);

    /** A row of the row cause; null or Manual leaves it to the platform, which writes Manual. */
    SObject make(Id recordId, Id userOrGroupId, Map<String, String> levels, String rowCause);

    /** The record a row of this share object is for. */
    Id recordOf(SObject share);

    /** The rows of the records, of the row cause (null for every cause). */
    inj.IQuery queryOf(Set<Id> recordIds, String rowCause);

    /** The rows to the users and groups, of the row cause (null for every cause). */
    inj.IQuery queryTo(Set<Id> userOrGroupIds, String rowCause);
  }

  public class ShareObject implements IShareObject {
    private inj.IModel shared; // the object whose records are shared
    private inj.IModel shareModel;
    private Map<String, SObjectField> fieldsByName;
    private SObjectField recordField;
    private SObjectField granteeField;
    private SObjectField causeField;
    private List<SObjectField> accessFields = new List<SObjectField>();

    private ShareObject(inj.IModel shared) {
      this.shared = shared;
      String shareName = shareNameOf(shared.name());
      shareModel = shared.core().model(shareName);
      fieldsByName = shareModel?.fieldMap() ?? new Map<String, SObjectField>();
      // A custom object's share object always has ParentId, so <Name>Id is only ever a standard name.
      recordField = fieldsByName.get('parentid') ?? fieldsByName.get(shared.name().toLowerCase() + 'id');
      granteeField = fieldsByName.get('userorgroupid');
      causeField = fieldsByName.get('rowcause');
      List<String> accessNames = new List<String>();
      for (String name : fieldsByName.keySet()) {
        if (name.endsWith(ACCESS_SUFFIX)) {
          accessNames.add(name);
        }
      }
      accessNames.sort();
      for (String name : accessNames) {
        accessFields.add(fieldsByName.get(name));
      }
      if (recordField == null || granteeField == null || causeField == null || accessFields.isEmpty()) {
        throw new GeneralException(
          shared.name() + ' has no share object (' + shareName + '), so its records cannot be shared one by one.' +
            ' A custom object has one while its default access, inside the org or outside it, is Private' +
            ' or Public Read Only; a detail object follows its master'
        );
      }
    }

    public SObjectType token() {
      return shareModel.token();
    }

    public SObjectField recordField() {
      return recordField;
    }

    public List<SObjectField> accessFields() {
      return accessFields.clone();
    }

    public SObject make(Id recordId, Id userOrGroupId, String level) {
      if (accessFields.size() != 1) {
        throw new GeneralException(
          token() + ' gives access by ' + namesOf(accessFields) + ': pass the level of each by its field'
        );
      }
      return make(recordId, userOrGroupId, new Map<String, String>{ String.valueOf(accessFields[0]) => level }, null);
    }

    public SObject make(Id recordId, Id userOrGroupId, Map<String, String> levels) {
      return make(recordId, userOrGroupId, levels, null);
    }

    public SObject make(Id recordId, Id userOrGroupId, Map<String, String> levels, String rowCause) {
      if (recordId == null || recordId.getSObjectType() != shared.token()) {
        throw new GeneralException('A row of ' + token() + ' needs a record of ' + shared.name() + ', not ' + recordId);
      }
      SObjectType granteeType = userOrGroupId?.getSObjectType();
      if (granteeType != User.SObjectType && granteeType != Group.SObjectType) {
        throw new GeneralException('A row of ' + token() + ' needs a user or a group, not ' + userOrGroupId);
      }
      if (levels == null || levels.isEmpty()) {
        throw new GeneralException('A row of ' + token() + ' needs the level of ' + namesOf(accessFields));
      }
      SObject row = token().newSObject();
      row.put(recordField, recordId);
      row.put(granteeField, userOrGroupId);
      for (String name : levels.keySet()) {
        SObjectField field = name == null ? null : fieldsByName.get(name.toLowerCase());
        if (!accessFields.contains(field)) {
          throw new GeneralException(
            token() + ' has no access field ' + name + '; its access fields are ' + namesOf(accessFields)
          );
        }
        row.put(field, levels.get(name));
      }
      // A row saved without a cause is Manual, as the prototype's rows were, so the cause is written
      // only when it is another.
      if (String.isNotBlank(rowCause) && !rowCause.equalsIgnoreCase(MANUAL)) {
        row.put(causeField, rowCause);
      }
      return row;
    }

    public Id recordOf(SObject share) {
      if (share == null) {
        return null;
      }
      if (share.getSObjectType() != token()) {
        throw new GeneralException('A row of ' + share.getSObjectType() + ' is not a row of ' + token());
      }
      return (Id) share.get(recordField);
    }

    public inj.IQuery queryOf(Set<Id> recordIds, String rowCause) {
      return rows(recordField, recordIds, rowCause);
    }

    public inj.IQuery queryTo(Set<Id> userOrGroupIds, String rowCause) {
      return rows(granteeField, userOrGroupIds, rowCause);
    }

    // The record, the user or group, the cause and the levels of each row that matches.
    private inj.IQuery rows(SObjectField key, Set<Id> ids, String rowCause) {
      inj.IQuery found = shareModel.query();
      Set<SObjectField> selected = new Set<SObjectField>{ recordField, granteeField, causeField };
      selected.addAll(accessFields);
      found.fields().add(selected);
      inj.ICore core = shareModel.core();
      found.filters().add(core.iin(key, ids ?? new Set<Id>()));
      if (String.isNotBlank(rowCause)) {
        found.filters().add(core.eq(causeField, rowCause));
      }
      return found;
    }
  }

  /** A standard object's share object is <Name>Share, a custom object's <Name>__Share. */
  @TestVisible
  private static String shareNameOf(String objectName) {
    return objectName.endsWithIgnoreCase('__c') ? objectName.left(objectName.length() - 3) + '__Share' : objectName + 'Share';
  }

  private static String namesOf(List<SObjectField> fields) {
    List<String> names = new List<String>();
    for (SObjectField field : fields) {
      names.add(String.valueOf(field));
    }
    return String.join(names, ', ');
  }
}
