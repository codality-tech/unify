/**
 * Turns a compiled blueprint into a form or a table.
 *
 * A form is computed from the values a component holds: the stored record (when editing) with those
 * values laid over it, fixed values and defaults applied, the parents its rules and merge fields
 * read loaded, and then each element's value, visibility and text worked out in memory. Nothing is
 * written until save is asked for, so a component can ask again after every change.
 *
 * Reads run as the user (sharing and field security), and so do writes: the unit of work is put in
 * user mode, so the platform refuses whatever the user may not do. Before that this class checks
 * the user's object and field permissions and their access to the record itself, so a refusal
 * comes with a message a person can act on, and it writes only fields the blueprint names and the
 * user may write.
 *
 * A lookup whose element can make its record ("create") is sent that record's values in place of an
 * Id, as { "create": { ... } }. On save the new record is written first, through its own plan and
 * with the same checks, and the lookup is filled from it; a savepoint takes both back if either is
 * refused, so a refused form leaves no record behind.
 *
 * A lookup with a table to choose from ("pick") only names that table's blueprint in the form; the
 * component lists it as any table, and the record chosen is sent as an ordinary Id.
 */
public with sharing class ReformEngine {
  public class ReformException extends Exception {
  }

  private static final Integer DEFAULT_PAGE = 50;
  private static final Integer LARGEST_PAGE = 200;
  // SOQL's OFFSET goes no further.
  private static final Integer FARTHEST_SKIP = 2000;
  // A search term shorter than this is ignored, and a search returns at most this many Ids.
  private static final Integer SHORTEST_SEARCH = 2;
  private static final Integer MOST_SEARCHED = 2000;
  // For tests: look for the term with LIKE, as on an object the search index does not cover.
  @TestVisible
  private static Boolean likeOnly = false;

  private ReformPlan plan;
  private inj.IModel model;

  public ReformEngine(ReformPlan plan) {
    if (plan == null || !plan.isUsable()) {
      throw new ReformException(plan == null ? 'A plan is required' : String.join(plan.problems, '; '));
    }
    this.plan = plan;
    model = plan.model;
    // Sharing alone would still count and list the records of an object the user may not read.
    if (!model.describe().isAccessible()) {
      throw new ReformException('You cannot see ' + plan.pluralLabel);
    }
  }

  // Forms

  /**
   * The form for the values a component holds. An Id among them means an existing record. With
   * save, the record is written first and the form is the saved record's.
   */
  public ReformView.Form form(Map<String, Object> sent, Boolean save) {
    return form(sent, save, false);
  }

  /**
   * The same, and with names, each lookup's record is named (ReformView.Part.valueName): for a
   * component that shows the record as plain values, where a lookup's Id says nothing.
   */
  public ReformView.Form form(Map<String, Object> sent, Boolean save, Boolean names) {
    Map<SObjectField, Map<String, Object>> toMake = new Map<SObjectField, Map<String, Object>>();
    Map<String, Object> given = accepted(withoutRecordsToMake(sent, toMake));
    SObject offered = model.spawnRecord(given);
    Boolean editing = offered.Id != null;
    SObject working = offered;
    // The record as it is stored, kept apart from what the user changed: what a save is measured against.
    SObject asStored;
    if (editing) {
      working = stored(offered.Id);
      asStored = working.clone(true, true, true, true);
      for (String fieldName : given.keySet()) {
        // A field set once, when the record is made (a junction row's parent), cannot even be put
        // on a stored record in memory: the platform throws "not editable".
        if (fieldName != 'Id' && plan.partFor(Naming.field(model, fieldName)).describe.isUpdateable()) {
          working.put(fieldName, offered.get(fieldName));
        }
      }
    }
    settle(working, editing, given.keySet());
    attachParents(working);
    if (save == true) {
      Id savedId = toMake.isEmpty() ? write(working, editing, given.keySet(), asStored) : writeWithMade(working, editing, given.keySet(), toMake);
      ReformView.Form afterSave = form(new Map<String, Object>{ 'Id' => savedId }, false, names);
      afterSave.saved = true;
      return afterSave;
    }
    return view(working, editing, names == true);
  }

  /** Writes a new record from the values a component holds, as a form's save would. Returns its Id. */
  public Id create(Map<String, Object> sent) {
    Map<String, Object> given = accepted(sent);
    given.remove('Id');
    SObject working = model.spawnRecord(given);
    settle(working, false, given.keySet());
    attachParents(working);
    return write(working, false, given.keySet(), null);
  }

  // The sent values without the records to make from lookups, which are put in toMake. A record to
  // make is sent under its lookup's name as { "create": { ... } }; a lookup that cannot make one
  // is refused rather than ignored, since the user meant something by it.
  private Map<String, Object> withoutRecordsToMake(Map<String, Object> sent, Map<SObjectField, Map<String, Object>> toMake) {
    if (sent == null) {
      return null;
    }
    Map<String, Object> rest = new Map<String, Object>();
    for (String key : sent.keySet()) {
      Object value = sent.get(key);
      if (!(value instanceof Map<String, Object> || value instanceof Map<Object, Object>)) {
        rest.put(key, value);
        continue;
      }
      SObjectField field = Naming.field(model, key);
      ReformPlan.Part part = field == null ? null : plan.partFor(field);
      if (part == null || !part.usable() || part.creates == null) {
        throw new ReformException(key + ' cannot make a record here');
      }
      toMake.put(part.field, ReformDefinition.keyed(ReformDefinition.keyed(value).get('create')));
    }
    return rest;
  }

  // Makes each record a lookup asked for, fills the lookup from it, then writes this record; all of
  // it or none. Returns this record's Id.
  private Id writeWithMade(SObject working, Boolean editing, Set<String> given, Map<SObjectField, Map<String, Object>> toMake) {
    Set<String> touched = new Set<String>(given);
    Savepoint before = Database.setSavepoint();
    try {
      for (SObjectField lookup : toMake.keySet()) {
        ReformPlan.Part part = plan.partFor(lookup);
        if (!(editing ? part.describe.isUpdateable() : part.describe.isCreateable())) {
          throw new ReformException('You cannot set ' + part.label + ' here');
        }
        ReformEngine maker = new ReformEngine(part.creates);
        Id madeId = maker.create(toMake.get(lookup));
        working.put(part.field, part.fill == null ? madeId : maker.madeValue(madeId, part.fill));
        touched.add(part.describe.getName());
      }
      attachParents(working);
      // A record was made for this one, so there is something to write whatever else changed.
      return write(working, editing, touched, null);
    } catch (Exception refused) {
      Database.rollback(before);
      throw refused;
    }
  }

  // A field of a record just made, read back as the user: a Person Account's PersonContactId exists
  // only once the account is saved.
  private Object madeValue(Id recordId, SObjectField field) {
    inj.IQuery one = model.query();
    one.fields().add(new Set<SObjectField>{ field });
    one.addCondition(Unify.s.condId(new Set<Id>{ recordId }));
    SObject found = one.withSharing(true).fetch();
    Object value = found?.get(field);
    if (value == null) {
      throw new ReformException('The new ' + plan.label + ' has no ' + field.getDescribe().getLabel());
    }
    return value;
  }

  // The sent values the blueprint lets through: the Id, and fields that have a usable element and
  // that the user could write. Keys become the fields' API names; blank text becomes null.
  private Map<String, Object> accepted(Map<String, Object> sent) {
    Map<String, Object> kept = new Map<String, Object>();
    for (String key : sent == null ? new Set<String>() : sent.keySet()) {
      Object value = sent.get(key);
      Boolean blank = value == null || (value instanceof String && String.isBlank((String) value));
      if (key.equalsIgnoreCase('Id')) {
        if (!blank) {
          kept.put('Id', value);
        }
        continue;
      }
      SObjectField field = Naming.field(model, key);
      ReformPlan.Part part = field == null ? null : plan.partFor(field);
      if (part != null && part.usable() && (part.describe.isCreateable() || part.describe.isUpdateable())) {
        kept.put(part.describe.getName(), blank ? null : value);
      }
    }
    return kept;
  }

  // The record as stored, with every field the form shows or reads that the user may see.
  private SObject stored(Id recordId) {
    Set<SObjectField> wanted = new Set<SObjectField>();
    for (ReformPlan.Part part : plan.parts) {
      if (part.kind == ReformPlan.Kind.FIELD && part.usable()) {
        wanted.add(part.field);
      }
    }
    wanted.addAll(plan.fieldsRead);
    // The record's own record type decides which picklist values the form offers.
    SObjectField typeField = recordTypeField();
    if (typeField != null) {
      wanted.add(typeField);
    }
    Set<SObjectField> visibleFields = new Set<SObjectField>();
    for (SObjectField field : wanted) {
      if (field.getDescribe().isAccessible()) {
        visibleFields.add(field);
      }
    }
    inj.IQuery one = model.query();
    one.fields().add(visibleFields);
    // A parent behind a lookup that is set once is read with the record: it cannot be attached to a
    // stored record afterwards, and it cannot change in an edit anyway.
    Set<inj.IPath> throughFixed = new Set<inj.IPath>();
    for (inj.IPath path : plan.pathsRead) {
      List<SObjectField> steps = path.fieldSequence();
      if (steps.size() > 1 && !steps[0].getDescribe().isUpdateable() && path.describe().isAccessible()) {
        throughFixed.add(path);
      }
    }
    if (!throughFixed.isEmpty()) {
      one.fields().add(throughFixed);
    }
    one.addCondition(Unify.s.condId(new Set<Id>{ recordId }));
    SObject found = one.withSharing(true).fetch();
    if (found == null) {
      throw new ReformException('That ' + plan.label + ' does not exist, or you cannot see it');
    }
    return found;
  }

  // Fixed values always apply. Defaults apply to a new record, for fields the component did not send.
  // A stored record keeps the fields that are set once: its parent on a related list is already the
  // fixed one, and putting it again would throw. A fixed field no record can be given (a user's
  // UserType) only filters the table: putting it on a new record throws too.
  private void settle(SObject working, Boolean editing, Set<String> given) {
    for (ReformPlan.Part part : plan.parts) {
      if (part.kind != ReformPlan.Kind.FIELD || !part.usable() || part.describe.isCalculated() || part.describe.isAutoNumber()) {
        continue;
      }
      if (part.isFixed && !(editing ? part.describe.isUpdateable() : part.describe.isCreateable())) {
        continue;
      }
      if (part.isFixed) {
        working.put(part.field, part.fixedValue);
      } else if (part.hasDefault && !editing && !given.contains(part.describe.getName())) {
        working.put(part.field, part.defaultValue);
      }
    }
  }

  // Loads the parents that rules and merge fields read through, by the lookup values the working
  // record holds now. A lookup the user has just changed therefore shows its new parent.
  private void attachParents(SObject working) {
    Map<SObjectType, Set<Id>> idsByType = new Map<SObjectType, Set<Id>>();
    Map<SObjectType, Set<inj.IPath>> readsByType = new Map<SObjectType, Set<inj.IPath>>();
    Map<SObjectField, SObjectType> typeByLookup = new Map<SObjectField, SObjectType>();
    for (SObjectField lookup : plan.parentPaths.keySet()) {
      if (working.Id != null && !lookup.getDescribe().isUpdateable()) {
        continue; // read with the stored record
      }
      Id parentId = lookup.getDescribe().isAccessible() || working.Id == null ? (Id) working.get(lookup) : null;
      Set<inj.IPath> reads = readable(plan.parentPaths.get(lookup));
      if (parentId == null || reads.isEmpty()) {
        continue;
      }
      SObjectType parentType = reads.iterator().next().source().token();
      typeByLookup.put(lookup, parentType);
      if (!idsByType.containsKey(parentType)) {
        idsByType.put(parentType, new Set<Id>());
        readsByType.put(parentType, new Set<inj.IPath>());
      }
      idsByType.get(parentType).add(parentId);
      readsByType.get(parentType).addAll(reads);
    }
    for (SObjectType parentType : idsByType.keySet()) {
      inj.IQuery parents = Unify.s.model(parentType).query();
      parents.fields().add(readsByType.get(parentType));
      parents.addCondition(Unify.s.condId(idsByType.get(parentType)));
      Map<Id, SObject> byId = new Map<Id, SObject>(parents.withSharing(true).run());
      for (SObjectField lookup : typeByLookup.keySet()) {
        SObject parent = typeByLookup.get(lookup) == parentType ? byId.get((Id) working.get(lookup)) : null;
        if (parent != null) {
          working.putSObject(lookup, parent);
        }
      }
    }
  }

  private static Set<inj.IPath> readable(Set<inj.IPath> paths) {
    Set<inj.IPath> allowed = new Set<inj.IPath>();
    for (inj.IPath path : paths) {
      if (path.describe().isAccessible()) {
        allowed.add(path);
      }
    }
    return allowed;
  }

  // Whether the object's permissions and the blueprint let the user save here at all. The save
  // refuses by this and by sharing, and the form says whether it can be saved by the same two
  // (mayBeSaved), so a button and the save behind it cannot disagree.
  private Boolean savesHere(Boolean editing) {
    DescribeSObjectResult described = model.describe();
    return editing ? described.isUpdateable() && plan.definition.updateable != false : described.isCreateable() && plan.definition.createable != false;
  }

  // For a form that is being shown, so it does not refuse: the record is already read, with sharing.
  // Where the platform has no answer for a record (a share row: it reports no access to those at
  // all), the form opens to be read and offers no save. The save itself still refuses.
  private Boolean mayBeSaved(SObject working, Boolean editing) {
    if (!savesHere(editing)) {
      return false;
    }
    if (!editing) {
      return true;
    }
    UserRecordAccess answer = answered(working.Id);
    return answer != null && answer.HasEditAccess == true;
  }

  // Checks the user's permissions and the blueprint's required fields, then writes only the fields
  // the blueprint names and the user may write. Returns the record's Id.
  //
  // With the record as stored, a save that would change nothing writes nothing: no trigger runs and
  // the record's last-modified stamp stays. The checks still run first.
  private Id write(SObject working, Boolean editing, Set<String> given, SObject asStored) {
    SObject outgoing = outgoing(working, editing, given, asStored);
    if (outgoing == null) {
      return working.Id;
    }
    Unify.s.work().withSharing(true).track(outgoing).apply();
    return outgoing.Id;
  }

  // What a save writes: the checks, then a record holding only the fields the blueprint names and
  // the user may write. Null when a stored record would not change.
  private SObject outgoing(SObject working, Boolean editing, Set<String> given, SObject asStored) {
    if (!savesHere(editing)) {
      throw new ReformException('You cannot ' + (editing ? 'edit' : 'create') + ' ' + plan.pluralLabel + ' here');
    }
    if (editing && !access(working.Id).HasEditAccess) {
      throw new ReformException('You cannot edit this ' + plan.label);
    }
    List<String> missing = new List<String>();
    Boolean changes = !editing || asStored == null;
    SObject outgoing = editing ? model.token().newSObject(working.Id) : model.token().newSObject();
    for (ReformPlan.Part part : plan.parts) {
      if (part.kind != ReformPlan.Kind.FIELD || !part.usable()) {
        continue;
      }
      Object value = part.describe.isAccessible() || !editing ? working.get(part.field) : null;
      Boolean empty = value == null || (value instanceof String && String.isBlank((String) value));
      if (part.required && empty && shows(part, working, editing)) {
        missing.add(part.label);
      }
      Boolean writable = editing ? part.describe.isUpdateable() : part.describe.isCreateable();
      Boolean touched = part.isFixed || given.contains(part.describe.getName()) || (!editing && !empty);
      if (writable && touched) {
        outgoing.put(part.field, value);
        // A field the user cannot read is taken to differ: there is nothing to measure it against.
        changes = changes || !part.describe.isAccessible() || differs(asStored.get(part.field), value);
      }
    }
    if (!missing.isEmpty()) {
      throw new ReformException('Required: ' + String.join(missing, ', '));
    }
    if (!changes) {
      return null;
    }
    // A new record is saved under the record type whose picklist values its form offered, unless the
    // user chose one on the form. The blueprint's record type wins over both, as its table lists only that.
    if (!editing) {
      Id chosen = (Id) outgoing.getPopulatedFieldsAsMap().get('RecordTypeId');
      Id stamped = plan.recordTypeId ?? chosen ?? recordTypeOf(working);
      if (stamped != null) {
        outgoing.put('RecordTypeId', stamped);
      }
    }
    return outgoing;
  }

  // Drafts: new records that another class writes together (ReformApplication)

  /**
   * A new record from the values a form holds, not yet written. `tied` holds the lookups the writer
   * fills itself (a parent's Id, a record chosen from elsewhere), which need no element of their own.
   * The records its lookups ask to have made are in toMake, for the writer to make and then fill().
   */
  public class Draft {
    public SObject working;
    public Set<String> given = new Set<String>();
    public Map<SObjectField, Object> tied = new Map<SObjectField, Object>();
    public Map<SObjectField, Map<String, Object>> toMake = new Map<SObjectField, Map<String, Object>>();
  }

  /** A draft of a new record: the values as a form sends them, and the lookups the writer fills. */
  public Draft draft(Map<String, Object> sent, Map<SObjectField, Object> tied) {
    Draft drafted = new Draft();
    Map<String, Object> given = accepted(withoutRecordsToMake(sent, drafted.toMake));
    given.remove('Id');
    drafted.working = model.spawnRecord(given);
    drafted.given.addAll(given.keySet());
    for (SObjectField field : (tied ?? new Map<SObjectField, Object>()).keySet()) {
      drafted.tied.put(field, tied.get(field));
      drafted.given.add(field.getDescribe().getName());
    }
    settle(drafted.working, false, drafted.given);
    // After the fixed values: the writer's tie is what the record belongs to.
    for (SObjectField field : drafted.tied.keySet()) {
      drafted.working.put(field, drafted.tied.get(field));
    }
    return drafted;
  }

  /** A lookup of the draft takes the record made for it (see toMake), or the field of it named fill. */
  public void fill(Draft drafted, SObjectField lookup, Object value) {
    ReformPlan.Part part = plan.partFor(lookup);
    if (part == null || !part.describe.isCreateable()) {
      throw new ReformException('You cannot set ' + (part?.label ?? lookup.getDescribe().getLabel()) + ' here');
    }
    drafted.working.put(lookup, value);
    drafted.given.add(part.describe.getName());
  }

  /** The plan of the record a lookup makes, and its field the lookup takes (null: the made record's Id). */
  public ReformPlan madeBy(SObjectField lookup) {
    return plan.partFor(lookup)?.creates;
  }

  public SObjectField fillOf(SObjectField lookup) {
    return plan.partFor(lookup)?.fill;
  }

  /**
   * The draft as it will be inserted, after the checks a form's save makes: refused with a
   * ReformException that says why. The lookups the writer ties need the user's permission to set
   * them, as any field does, and are written whether or not the blueprint shows them.
   */
  public SObject prepared(Draft drafted) {
    attachParents(drafted.working);
    SObject ready = outgoing(drafted.working, false, drafted.given, null);
    for (SObjectField field : drafted.tied.keySet()) {
      DescribeFieldResult described = field.getDescribe();
      if (!described.isCreateable()) {
        throw new ReformException('You cannot set ' + described.getLabel().removeEndIgnoreCase(' ID') + ' here');
      }
      ready.put(field, drafted.working.get(field));
    }
    return ready;
  }

  /** A field of each record just made, read back as the user in one query: a Person Account's PersonContactId. */
  public Map<Id, Object> madeValues(Set<Id> recordIds, SObjectField field) {
    Map<Id, Object> valueById = new Map<Id, Object>();
    if (recordIds.isEmpty()) {
      return valueById;
    }
    inj.IQuery made = model.query();
    made.fields().add(new Set<SObjectField>{ field });
    made.addCondition(Unify.s.condId(recordIds));
    for (SObject found : made.withSharing(true).run()) {
      if (found.get(field) != null) {
        valueById.put(found.Id, found.get(field));
      }
    }
    return valueById;
  }

  // Whether a value to be written is another value than the one stored. Text is compared letter
  // for letter: Apex's == takes alpha and Alpha for the same, and a change of case is a change.
  private static Boolean differs(Object stored, Object sent) {
    if (stored instanceof String && sent instanceof String) {
      return !((String) stored).equals((String) sent);
    }
    return stored != sent;
  }

  // What sharing lets the user do with one record, for something they are about to do to it: a
  // record they cannot read is refused. Object permissions are checked separately.
  private UserRecordAccess access(Id recordId) {
    UserRecordAccess answer = answered(recordId);
    if (answer == null) {
      throw new ReformException('That ' + plan.label + ' does not exist, or you cannot see it');
    }
    return answer;
  }

  // The platform's answer for one record, or null where it says the user cannot read it or says nothing.
  private UserRecordAccess answered(Id recordId) {
    // Inline: the framework always selects Id (Injectify 0.4.0), and UserRecordAccess refuses it.
    // code-analyzer-suppress(pmd:InjectifyInlineQuery)
    List<UserRecordAccess> found = [
      SELECT RecordId, HasReadAccess, HasEditAccess, HasDeleteAccess
      FROM UserRecordAccess
      WHERE UserId = :UserInfo.getUserId() AND RecordId = :recordId
    ];
    // code-analyzer-unsuppress(pmd:InjectifyInlineQuery)
    return found.isEmpty() || !found[0].HasReadAccess ? null : found[0];
  }

  private ReformView.Form view(SObject working, Boolean editing, Boolean names) {
    ReformView.Form shown = new ReformView.Form();
    shown.objectName = model.name();
    shown.label = plan.label;
    shown.recordId = working.Id;
    shown.recordTypeId = recordTypeOf(working);
    shown.saved = false;
    shown.canEdit = mayBeSaved(working, editing);
    shown.problems = plan.problems.clone();
    shown.parts = new List<ReformView.Part>();
    Map<Id, String> nameById = names ? namesOf(working, editing) : new Map<Id, String>();
    for (ReformPlan.Part part : plan.parts) {
      ReformView.Part drawn = new ReformView.Part();
      drawn.kind = part.kind.name();
      drawn.width = part.width;
      drawn.problems = part.problems.clone();
      drawn.visible = part.usable() && shows(part, working, editing);
      if (part.usable() && part.kind == ReformPlan.Kind.FIELD) {
        DescribeFieldResult described = part.describe;
        Boolean seen = described.isAccessible() || !editing;
        drawn.name = described.getName();
        drawn.label = part.label;
        drawn.dataType = described.getType().name();
        drawn.helpText = described.getInlineHelpText();
        drawn.required = part.required;
        drawn.reactive = part.reactive;
        drawn.readOnly = !(editing ? described.isUpdateable() : described.isCreateable());
        drawn.value = seen ? working.get(part.field) : null;
        Schema.DisplayType shape = described.getType();
        if (shape == Schema.DisplayType.PICKLIST || shape == Schema.DisplayType.MULTIPICKLIST) {
          drawn.options = choices(described);
        } else if (shape == Schema.DisplayType.REFERENCE && !described.getReferenceTo().isEmpty()) {
          drawn.lookupTo = String.valueOf(part.lookupTo ?? described.getReferenceTo()[0]);
          drawn.valueName = drawn.value == null ? null : nameById.get((Id) drawn.value);
          if (part.creates != null && !drawn.readOnly && part.creates.model.describe().isCreateable()) {
            drawn.createBlueprint = part.creates.definition.name;
            drawn.createLabel = 'New ' + part.creates.label;
          }
          if (part.pickBlueprint != null && !drawn.readOnly && part.picks.getDescribe().isAccessible()) {
            drawn.pickBlueprint = part.pickBlueprint;
          }
        }
      } else if (part.usable() && part.content != null) {
        drawn.content = merged(part, working);
      }
      shown.parts.add(drawn);
    }
    return shown;
  }

  // The name of the record each lookup holds, read as the user: one query for each object the
  // lookups point at. A record the user cannot see has none, and neither has an object with no name.
  private Map<Id, String> namesOf(SObject working, Boolean editing) {
    Map<SObjectType, Set<Id>> idsByType = new Map<SObjectType, Set<Id>>();
    for (ReformPlan.Part part : plan.parts) {
      if (part.kind != ReformPlan.Kind.FIELD || !part.usable() || part.describe.getType() != Schema.DisplayType.REFERENCE) {
        continue;
      }
      Id held = part.describe.isAccessible() || !editing ? (Id) working.get(part.field) : null;
      if (held == null) {
        continue;
      }
      SObjectType target = held.getSObjectType();
      if (!idsByType.containsKey(target)) {
        idsByType.put(target, new Set<Id>());
      }
      idsByType.get(target).add(held);
    }
    Map<Id, String> nameById = new Map<Id, String>();
    for (SObjectType target : idsByType.keySet()) {
      SObjectField nameField = nameFieldOf(target);
      if (nameField == null || !target.getDescribe().isAccessible() || !nameField.getDescribe().isAccessible()) {
        continue;
      }
      inj.IQuery named = Unify.s.model(target).query();
      named.fields().add(new Set<SObjectField>{ nameField });
      named.addCondition(Unify.s.condId(idsByType.get(target)));
      for (SObject found : named.withSharing(true).run()) {
        Object name = found.get(nameField);
        if (name != null) {
          nameById.put(found.Id, String.valueOf(name));
        }
      }
    }
    return nameById;
  }

  private static Map<SObjectType, SObjectField> nameFields = new Map<SObjectType, SObjectField>();

  // The field an object is called by: Name on most, and where there is none, the one describe marks
  // (a case's number, a task's subject).
  private static SObjectField nameFieldOf(SObjectType target) {
    if (!nameFields.containsKey(target)) {
      Map<String, SObjectField> fields = target.getDescribe().fields.getMap();
      SObjectField found = fields.get('Name');
      if (found == null || !found.getDescribe().isNameField()) {
        found = null;
        for (SObjectField each : fields.values()) {
          if (each.getDescribe().isNameField()) {
            found = each;
            break;
          }
        }
      }
      nameFields.put(target, found);
    }
    return nameFields.get(target);
  }

  // The object's record type field, or null when it has no record types.
  private SObjectField recordTypeField() {
    return model.describe().fields.getMap().get('RecordTypeId');
  }

  // The record type whose picklist values the form offers: the record's own (as stored, or as the
  // user just set it), else the blueprint's, else for a new record the one its save will stamp. Null
  // offers every active value.
  private Id recordTypeOf(SObject working) {
    if (recordTypeField() == null) {
      return null;
    }
    Id own = (Id) working.getPopulatedFieldsAsMap().get('RecordTypeId');
    return own ?? plan.recordTypeId ?? (working.Id == null ? usualRecordType() : null);
  }

  // The record type a new record gets when nobody names one. That is the user's default, except when
  // the default is the master and the user has another record type (from a permission set): describe
  // still reports the master, but the platform refuses it and saves under the other one. With one
  // other, Reform names it, so the form offers its values and the save stamps it. With several it
  // cannot tell which the platform would pick, and names none.
  private Id usualRecordType() {
    List<Id> others = new List<Id>();
    for (Schema.RecordTypeInfo info : model.describe().getRecordTypeInfos()) {
      if (info.isMaster() || !info.isActive() || !info.isAvailable()) {
        continue;
      }
      if (info.isDefaultRecordTypeMapping()) {
        return info.getRecordTypeId();
      }
      others.add(info.getRecordTypeId());
    }
    return others.size() == 1 ? others[0] : null;
  }

  // A picklist's active values. They are the object's, not a record type's: Apex cannot see the
  // latter. The form narrows them to the record type's through the UI API, and falls back to these.
  private static List<ReformView.Choice> choices(DescribeFieldResult described) {
    List<ReformView.Choice> offered = new List<ReformView.Choice>();
    for (Schema.PicklistEntry entry : described.getPicklistValues()) {
      if (entry.isActive()) {
        ReformView.Choice choice = new ReformView.Choice();
        choice.value = entry.getValue();
        choice.label = entry.getLabel();
        offered.add(choice);
      }
    }
    return offered;
  }

  // Whether a part is on show: its rule holds, and for a field, the blueprint offers it for this
  // kind of edit and the user may see it. A rule that cannot be evaluated hides the part.
  private Boolean shows(ReformPlan.Part part, SObject working, Boolean editing) {
    if (part.kind == ReformPlan.Kind.FIELD) {
      Boolean offered = !part.hidden && !part.isFixed && (editing ? part.onUpdate : part.onCreate);
      if (!offered || !part.describe.isAccessible()) {
        return false;
      }
    }
    if (part.showWhen == null) {
      return true;
    }
    try {
      return part.showWhen.evaluate(working) == true;
    } catch (Exception unreadable) {
      return false;
    }
  }

  // The part's text with each {!path} replaced by the value there. Values going into rich text
  // are escaped, so a record's data cannot add markup.
  private String merged(ReformPlan.Part part, SObject working) {
    String filled = part.content;
    for (String placeholder : part.mergePaths.keySet()) {
      inj.IPath path = part.mergePaths.get(placeholder);
      String written = '';
      try {
        written = display(path.getFieldValue(working), path.describe().getSoapType());
      } catch (Exception unread) {
        written = '';
      }
      filled = filled.replace(placeholder, part.kind == ReformPlan.Kind.RICH_TEXT ? written.escapeHtml4() : written);
    }
    return filled;
  }

  private static String display(Object value, Schema.SoapType valueType) {
    if (value == null) {
      return '';
    }
    if (valueType == Schema.SoapType.DATE) {
      return ((Date) value).format();
    }
    if (valueType == Schema.SoapType.DATETIME) {
      return ((Datetime) value).format();
    }
    if (value instanceof Integer) {
      return ((Integer) value).format();
    }
    if (value instanceof Long) {
      return ((Long) value).format();
    }
    if (value instanceof Decimal) {
      return ((Decimal) value).format();
    }
    if (value instanceof Double) {
      return Decimal.valueOf((Double) value).format();
    }
    return String.valueOf(value);
  }

  // Tables

  /** A page of the records the blueprint lists, with the count of all that match. */
  public ReformView.Table table(Integer pageSize, Integer skip) {
    return table(pageSize, skip, null);
  }

  /**
   * The same, narrowed by what the user typed in the table's search: to the rows a search (SOSL)
   * finds, or whose column's first lookup names a record it finds (a junction row found by its
   * account's name). Where the search reaches none of these, to the rows whose first text column
   * (else name) contains the term. A term shorter than two characters is ignored.
   */
  public ReformView.Table table(Integer pageSize, Integer skip, String typed) {
    ReformView.Table shown = new ReformView.Table();
    shown.objectName = model.name();
    shown.label = plan.label;
    shown.pluralLabel = plan.pluralLabel;
    shown.problems = plan.problems.clone();
    DescribeSObjectResult allowed = model.describe();
    shown.canCreate = allowed.isCreateable() && plan.definition.createable != false;
    shown.canEdit = allowed.isUpdateable() && plan.definition.updateable != false;
    shown.canDelete = allowed.isDeletable() && plan.definition.deleteable != false;
    shown.pageSize = Math.min(Math.max(pageSize ?? DEFAULT_PAGE, 1), LARGEST_PAGE);
    shown.skip = Math.min(Math.max(skip ?? 0, 0), FARTHEST_SKIP);
    shown.columns = new List<ReformView.Column>();

    // Every value a row carries, by name: the columns', and the Ids of the records columns open.
    // One path per name, so a name asked for twice is read once.
    Map<String, inj.IPath> pathByName = new Map<String, inj.IPath>();
    inj.IPath sortBy;
    for (ReformPlan.Column column : plan.columns) {
      ReformView.Column drawn = new ReformView.Column();
      drawn.name = column.name;
      drawn.label = column.label;
      drawn.problems = column.problems.clone();
      if (column.path != null && !column.path.describe().isAccessible()) {
        drawn.problems.add('You cannot see ' + column.name);
      }
      if (drawn.problems.isEmpty()) {
        drawn.dataType = column.path.describe().getType().name();
        pathByName.put(column.name, column.path);
        if (sortBy == null && column.path.describe().isSortable()) {
          sortBy = column.path;
        }
        if (column.opens != null && column.opens.describe().isAccessible()) {
          drawn.opens = column.opens.name();
          // The row's own Id is in every row already, and a query may not select it twice.
          if (!drawn.opens.equalsIgnoreCase('Id') && !pathByName.containsKey(drawn.opens)) {
            pathByName.put(drawn.opens, column.opens);
          }
        }
      }
      shown.columns.add(drawn);
    }

    inj.IQuery listed = model.query();
    listed.fields().add(new Set<inj.IPath>(pathByName.values()));
    for (inj.ICondition condition : plan.rowConditions) {
      listed.addCondition(condition);
    }
    String term = typed?.trim();
    if (term != null && term.length() >= SHORTEST_SEARCH) {
      Map<SObjectType, List<SObjectField>> targets = likeOnly ? new Map<SObjectType, List<SObjectField>>() : searchTargets();
      if (!targets.isEmpty()) {
        List<inj.ICondition> found = searched(term, targets);
        if (found.isEmpty()) {
          // The search found nothing: there is nothing to list.
          shown.total = 0;
          shown.rows = new List<Map<String, Object>>();
          return shown;
        }
        listed.addCondition(found.size() == 1 ? found[0] : Unify.s.any(found));
      } else {
        inj.IPath target = likeTarget();
        if (target != null) {
          listed.addCondition(Unify.s.lk(target.fieldSequence(), '%' + term + '%'));
        }
      }
    }
    if (sortBy != null) {
      listed.orderings().add(Unify.s.ordering(sortBy, true, true));
    }
    // Id last, so pages do not shuffle records that sort alike.
    listed.orderings().add(Unify.s.ordering('Id', true, false));
    listed.withSharing(true).setLimit(shown.pageSize).setOffset(shown.skip);

    shown.total = listed.count();
    shown.rows = new List<Map<String, Object>>();
    for (SObject record : listed.run()) {
      Map<String, Object> row = new Map<String, Object>{ 'Id' => record.Id };
      for (String name : pathByName.keySet()) {
        row.put(name, pathByName.get(name).getFieldValue(record));
      }
      shown.rows.add(row);
    }
    return shown;
  }

  // What a search looks in: the table's own object, and the object each column's first lookup
  // reaches (Account for Account.Name), by the lookups that reach it. A null field stands for the
  // row's own Id. A lookup to several objects counts for the one lookupTo chose, else it is left out.
  private Map<SObjectType, List<SObjectField>> searchTargets() {
    Map<SObjectType, List<SObjectField>> targets = new Map<SObjectType, List<SObjectField>>();
    if (model.describe().isSearchable()) {
      targets.put(model.token(), new List<SObjectField>{ null });
    }
    for (ReformPlan.Column column : plan.columns) {
      if (column.path == null || !column.problems.isEmpty() || column.path.fieldSequence().size() < 2) {
        continue;
      }
      SObjectField lookup = column.path.fieldSequence()[0];
      DescribeFieldResult described = lookup.getDescribe();
      List<SObjectType> pointsAt = described.getReferenceTo();
      SObjectType reached = pointsAt.size() == 1 ? pointsAt[0] : plan.partFor(lookup)?.lookupTo;
      if (reached == null || !described.isAccessible() || !described.isFilterable()) {
        continue;
      }
      DescribeSObjectResult target = reached.getDescribe();
      if (!target.isSearchable() || !target.isAccessible()) {
        continue;
      }
      if (!targets.containsKey(reached)) {
        targets.put(reached, new List<SObjectField>());
      }
      if (!targets.get(reached).contains(lookup)) {
        targets.get(reached).add(lookup);
      }
    }
    return targets;
  }

  // One search (SOSL) for the term over every target, run as the user, and from what it finds the
  // conditions a row may meet: its own Id found, or a lookup to a record found. Ids only: the
  // table's own query keeps its filters and its order.
  private List<inj.ICondition> searched(String term, Map<SObjectType, List<SObjectField>> targets) {
    List<SObjectType> order = new List<SObjectType>(targets.keySet());
    List<inj.IQuery> queries = new List<inj.IQuery>();
    for (SObjectType each : order) {
      queries.add(Unify.s.model(each).query().withSharing(true));
    }
    inj.ISearchQuery finder = Unify.s.searchQuery(queries);
    finder.setLimit(MOST_SEARCHED);
    List<List<SObject>> found = finder.run(term);
    List<inj.ICondition> matching = new List<inj.ICondition>();
    for (Integer at = 0; at < order.size(); at++) {
      Set<Id> hits = new Set<Id>();
      for (SObject hit : found[at]) {
        hits.add(hit.Id);
      }
      if (hits.isEmpty()) {
        continue;
      }
      for (SObjectField lookup : targets.get(order[at])) {
        matching.add(lookup == null ? Unify.s.condId(hits) : Unify.s.iin(lookup, hits));
      }
    }
    return matching;
  }

  // Where a term is looked for on an object the search does not cover (a junction row): the first
  // text column, which on a junction is usually the linked record's name, else the name field.
  // Null when there is neither, and then the term is ignored.
  private inj.IPath likeTarget() {
    Set<Schema.DisplayType> texts = new Set<Schema.DisplayType>{
      Schema.DisplayType.STRING,
      Schema.DisplayType.EMAIL,
      Schema.DisplayType.PHONE,
      Schema.DisplayType.URL
    };
    for (ReformPlan.Column column : plan.columns) {
      DescribeFieldResult described = column.path?.describe();
      if (described != null && column.problems.isEmpty() && described.isAccessible() && described.isFilterable() && texts.contains(described.getType())) {
        return column.path;
      }
    }
    SObjectField titleField = plan.definition.namingField == null ? model.nameField() : Naming.field(model, plan.definition.namingField);
    return titleField == null || !titleField.getDescribe().isFilterable() ? null : Unify.s.path(titleField);
  }

  // Deleting

  /** Deletes a record of the blueprint's object, if the blueprint and the user's permissions allow. */
  public void remove(Id recordId) {
    if (recordId == null || recordId.getSObjectType() != model.token()) {
      throw new ReformException('That is not a ' + plan.label);
    }
    if (plan.definition.deleteable == false || !model.describe().isDeletable()) {
      throw new ReformException('You cannot delete ' + plan.pluralLabel + ' here');
    }
    if (!access(recordId).HasDeleteAccess) {
      throw new ReformException('You cannot delete this ' + plan.label);
    }
    Unify.s.work().withSharing(true).purge(model.token().newSObject(recordId)).apply();
  }
}
