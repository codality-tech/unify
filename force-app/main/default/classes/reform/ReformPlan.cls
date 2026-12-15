/**
 * A blueprint definition checked against the schema and made ready to use.
 *
 * Compiling resolves the object, every field, every visibility rule, every {!merge.field} and every
 * column through the framework: rules become conditions (the same condition filters a table in SOQL
 * and shows or hides an element in memory), and merge fields and columns become paths, which can
 * cross lookups.
 *
 * A lookup may name a stored blueprint of a record to make instead of picking one ("create"). That
 * blueprint is compiled here too, as a plan of its own, and is told it is one: a record made from a
 * lookup cannot make another, so a blueprint that names itself does not compile forever.
 *
 * A lookup may also name a stored blueprint whose table the user can choose its record from
 * ("pick"). Only that blueprint's object is checked here: it must be one the lookup takes.
 *
 * Nothing here throws for a mistake in a blueprint. A part or column that cannot be resolved keeps
 * its problems and is left out of the work, so the rest of the form or table still renders.
 */
public with sharing class ReformPlan {
  public enum Kind {
    FIELD,
    HEADING,
    RICH_TEXT,
    SPACER,
    INVALID
  }

  private static final Integer FULL_WIDTH = 12;
  private static final Pattern MERGE_FIELD = Pattern.compile('\\{!\\s*([A-Za-z0-9_.]+)\\s*\\}');

  /** One slot of a form, resolved. */
  public class Part {
    public Kind kind;
    public Integer width = FULL_WIDTH;
    public inj.ICondition showWhen;
    public List<String> problems = new List<String>();

    // Field parts
    public SObjectField field;
    public DescribeFieldResult describe;
    public String label;
    public Boolean required = false;
    public Boolean hidden = false;
    public Boolean onCreate = true;
    public Boolean onUpdate = true;
    public Boolean isFixed = false;
    public Object fixedValue;
    public Boolean hasDefault = false;
    public Object defaultValue;
    /** True when a rule or merge field reads this field, so a form should recompute when it changes. */
    public Boolean reactive = false;
    /** For a lookup that can make its record: the plan of the record made, and the field of it the lookup takes (null: its Id). */
    public ReformPlan creates;
    public SObjectField fill;
    /** For a lookup that can point at more than one object: the one the blueprint chose (lookupTo). */
    public SObjectType lookupTo;
    /** For a lookup with a table to choose from: the stored blueprint that lists the records, and their object. */
    public String pickBlueprint;
    public SObjectType picks;

    // Heading and rich text parts
    public String content;
    /** The merge fields in the content: the text between {! and }, and the path it names. */
    public Map<String, inj.IPath> mergePaths = new Map<String, inj.IPath>();

    public Boolean usable() {
      return problems.isEmpty() && kind != ReformPlan.Kind.INVALID;
    }
  }

  public class Column {
    public String name;
    public String label;
    public inj.IPath path;
    /** For a column marked open: the path to the Id of the record it opens (AccountId for Account.Name). */
    public inj.IPath opens;
    public List<String> problems = new List<String>();
  }

  public ReformDefinition definition;
  public inj.IModel model;
  public String label;
  public String pluralLabel;
  public Id recordTypeId;
  public List<Part> parts = new List<Part>();
  public List<Column> columns = new List<Column>();
  /** Which rows a table lists: the filters, the fixed field values and the record type. */
  public List<inj.ICondition> rowConditions = new List<inj.ICondition>();
  /**
   * For every lookup on the object that a rule or merge field reads through: the paths to read,
   * as seen from the parent. Account.Owner.Name on an opportunity is Owner.Name under AccountId.
   */
  public Map<SObjectField, Set<inj.IPath>> parentPaths = new Map<SObjectField, Set<inj.IPath>>();
  /** The object's own fields that a rule or merge field reads, lookups walked through included. */
  public Set<SObjectField> fieldsRead = new Set<SObjectField>();
  /** Every path a rule or merge field reads, as seen from the object: Parent.Subject. */
  public Set<inj.IPath> pathsRead = new Set<inj.IPath>();
  public List<String> problems = new List<String>();
  /** True for the plan of a record made from another form's lookup. */
  public Boolean madeFromLookup = false;

  private Map<SObjectField, Part> partByField = new Map<SObjectField, Part>();

  public static ReformPlan compile(ReformDefinition definition) {
    return compile(definition, false);
  }

  private static ReformPlan compile(ReformDefinition definition, Boolean madeFromLookup) {
    ReformPlan plan = new ReformPlan();
    plan.madeFromLookup = madeFromLookup;
    plan.definition = definition;
    plan.problems.addAll(definition.problems);
    plan.bindObject();
    if (plan.model != null) {
      plan.bindRecordType();
      for (ReformDefinition.Element element : definition.elements) {
        plan.add(plan.partFor(element));
      }
      plan.applyParameters();
      plan.bindColumns();
      plan.bindRowConditions();
      plan.traceWhatIsRead();
    }
    return plan;
  }

  public Boolean isUsable() {
    return model != null;
  }

  /** The field part for a field, or null when the blueprint has none. */
  public Part partFor(SObjectField field) {
    return partByField.get(field);
  }

  /** Every problem in the blueprint, each saying where it is. */
  public List<String> allProblems() {
    List<String> found = new List<String>(problems);
    for (Integer at = 0; at < parts.size(); at++) {
      for (String problem : parts[at].problems) {
        found.add('Element ' + (at + 1) + ': ' + problem);
      }
    }
    for (Integer at = 0; at < columns.size(); at++) {
      for (String problem : columns[at].problems) {
        found.add('Column ' + (at + 1) + ': ' + problem);
      }
    }
    return found;
  }

  // Object and record type

  private void bindObject() {
    if (definition.objectName == null) {
      problems.add('A blueprint needs an object (sobjectName)');
      return;
    }
    model = Naming.model(Unify.s, definition.objectName);
    if (model == null) {
      problems.add('There is no object named ' + definition.objectName);
      return;
    }
    DescribeSObjectResult described = model.describe();
    label = definition.label ?? described.getLabel();
    pluralLabel = definition.pluralLabel ?? described.getLabelPlural();
  }

  private void bindRecordType() {
    if (definition.recordType == null) {
      return;
    }
    try {
      recordTypeId = model.recordTypeId(definition.recordType);
    } catch (Exception unknown) {
      problems.add(model.name() + ' has no record type ' + definition.recordType);
    }
  }

  // Parts

  private Part partFor(ReformDefinition.Element element) {
    Part part = new Part();
    Integer asked = element.width;
    part.width = asked != null && asked >= 1 && asked <= FULL_WIDTH ? asked : FULL_WIDTH;
    if (element.conflicting) {
      part.kind = Kind.INVALID;
      part.problems.add('An element holds one of field, heading or richtext, not several');
    } else if (element.field != null) {
      part.kind = Kind.FIELD;
      bindField(part, element.field);
    } else if (element.heading != null) {
      part.kind = Kind.HEADING;
      bindContent(part, element.heading);
    } else if (element.richText != null) {
      part.kind = Kind.RICH_TEXT;
      bindContent(part, element.richText);
    } else {
      part.kind = Kind.SPACER;
    }
    if (element.showWhen != null) {
      part.showWhen = rule(element.showWhen, part.problems, 'visible');
    }
    return part;
  }

  private void add(Part part) {
    if (part.kind == Kind.FIELD && part.field != null) {
      if (partByField.containsKey(part.field)) {
        part.problems.add(part.describe.getName() + ' already has an element');
      } else {
        partByField.put(part.field, part);
      }
    }
    parts.add(part);
  }

  private void bindField(Part part, ReformDefinition.FieldSpec spec) {
    part.field = Naming.field(model, spec.name);
    if (part.field == null) {
      part.problems.add(model.name() + ' has no field named ' + spec.name);
      return;
    }
    part.describe = part.field.getDescribe();
    part.label = part.describe.getLabel();
    // A lookup is labelled for its Id ("Account ID"), but a form shows the record: "Account".
    if (part.describe.getType() == Schema.DisplayType.REFERENCE) {
      part.label = part.label.removeEndIgnoreCase(' ID');
    }
    // Required by the schema unless the blueprint says otherwise: must be given on create.
    part.required = part.describe.isCreateable() && !part.describe.isNillable() && !part.describe.isDefaultedOnCreate();
    // Before the overlay: a lookup's value may name its record, looked for in the object lookupTo chose.
    if (spec.lookupTo != null) {
      bindLookupTo(part, spec.lookupTo);
    }
    overlay(part, spec);
    if (spec.createBlueprint != null) {
      bindCreate(part, spec);
    }
    if (spec.pickBlueprint != null) {
      bindPick(part, spec.pickBlueprint);
    }
  }

  // The table a lookup's record can be chosen from: a stored blueprint whose object the lookup takes
  // (the one lookupTo chose, when it named one). Only the object is looked up, not the blueprint
  // compiled: it is checked on its own (ReformBlueprints.problems), and a blueprint may pick from itself (a manager).
  private void bindPick(Part part, String written) {
    String lookup = part.describe.getName();
    List<SObjectType> pointsAt = part.describe.getReferenceTo();
    if (part.describe.getType() != Schema.DisplayType.REFERENCE || pointsAt.isEmpty()) {
      part.problems.add(lookup + ' is not a lookup, so it has no records to pick from (pick)');
      return;
    }
    if (String.isBlank(written)) {
      part.problems.add('pick on ' + lookup + ' needs the name of a stored blueprint');
      return;
    }
    ReformDefinition target = ReformDefinition.resolve(new Map<String, Object>{ 'name' => written });
    if (target.objectName == null) {
      part.problems.add('There is no stored blueprint named ' + written + ' (pick on ' + lookup + ')');
      return;
    }
    inj.IModel listed = Naming.model(Unify.s, target.objectName);
    List<SObjectType> takes = part.lookupTo == null ? pointsAt : new List<SObjectType>{ part.lookupTo };
    if (listed == null || !takes.contains(listed.token())) {
      List<String> names = new List<String>();
      for (SObjectType each : takes) {
        names.add(each.getDescribe().getName());
      }
      part.problems.add(
        'The blueprint ' + written + ' lists ' + target.objectName + ' records, and ' + lookup + ' takes ' + String.join(names, ', ') + ' (pick)'
      );
      return;
    }
    part.pickBlueprint = written;
    part.picks = listed.token();
  }

  // Which of a lookup's objects its picker searches, for a lookup that can point at more than one.
  private void bindLookupTo(Part part, String written) {
    String lookup = part.describe.getName();
    List<SObjectType> pointsAt = part.describe.getReferenceTo();
    if (part.describe.getType() != Schema.DisplayType.REFERENCE || pointsAt.isEmpty()) {
      part.problems.add(lookup + ' is not a lookup, so lookupTo has nothing to choose');
      return;
    }
    List<String> names = new List<String>();
    for (SObjectType each : pointsAt) {
      DescribeSObjectResult described = each.getDescribe();
      if (described.getName().equalsIgnoreCase(written) || described.getLocalName().equalsIgnoreCase(written)) {
        part.lookupTo = each;
        return;
      }
      names.add(described.getName());
    }
    part.problems.add(lookup + ' points at ' + String.join(names, ', ') + ', not at ' + written + ' (lookupTo)');
  }

  // The record a lookup can make, and which of its fields fills the lookup. The record is the
  // lookup's object, filled with its Id, or another object with a field that points at the lookup's.
  private void bindCreate(Part part, ReformDefinition.FieldSpec spec) {
    String lookup = part.describe.getName();
    if (part.describe.getType() != Schema.DisplayType.REFERENCE) {
      part.problems.add(lookup + ' is not a lookup, so it cannot make a record (create)');
      return;
    }
    if (madeFromLookup) {
      part.problems.add('A record made from a lookup cannot make another (create on ' + lookup + ')');
      return;
    }
    if (String.isBlank(spec.createBlueprint)) {
      part.problems.add('create on ' + lookup + ' needs the name of a stored blueprint');
      return;
    }
    ReformDefinition target = ReformDefinition.resolve(new Map<String, Object>{ 'name' => spec.createBlueprint });
    if (target.objectName == null) {
      part.problems.add('There is no stored blueprint named ' + spec.createBlueprint + ' (create on ' + lookup + ')');
      return;
    }
    ReformPlan made = compile(target, true);
    if (!made.isUsable() || !made.allProblems().isEmpty()) {
      part.problems.add('The blueprint ' + spec.createBlueprint + ' cannot make a record for ' + lookup + ': ' + String.join(made.allProblems(), '; '));
      return;
    }
    List<SObjectType> pointsAt = part.describe.getReferenceTo();
    SObjectType madeType = made.model.token();
    if (spec.createFill == null) {
      if (!pointsAt.contains(madeType)) {
        part.problems.add(
          'A ' + madeType + ' is not a ' + pointsAt[0] + ': name the field of the new ' + madeType + ' that fills ' + lookup + ' (fill)'
        );
        return;
      }
    } else {
      part.fill = Naming.field(made.model, spec.createFill);
      List<SObjectType> fillPointsAt = part.fill?.getDescribe().getReferenceTo() ?? new List<SObjectType>();
      Boolean fits = false;
      for (SObjectType each : fillPointsAt) {
        fits = fits || pointsAt.contains(each);
      }
      if (!fits) {
        part.problems.add(made.model.name() + '.' + spec.createFill + ' is not a field that points at a ' + pointsAt[0] + ', so it cannot fill ' + lookup);
        part.fill = null;
        return;
      }
    }
    part.creates = made;
  }

  // What a blueprint may say about a field, over what the schema says.
  private void overlay(Part part, ReformDefinition.FieldSpec spec) {
    part.label = spec.label ?? part.label;
    part.required = spec.required ?? part.required;
    part.hidden = spec.hidden ?? part.hidden;
    part.onCreate = spec.createable ?? part.onCreate;
    part.onUpdate = spec.updateable ?? part.onUpdate;
    if (spec.fixedValue != null) {
      part.isFixed = true;
      part.fixedValue = typed(spec.fixedValue, part, 'fixedValue');
    }
    if (spec.defaultValue != null) {
      part.hasDefault = true;
      part.defaultValue = typed(spec.defaultValue, part, 'defaultValue');
    }
  }

  // Parameters adjust the element of a field that has one, and otherwise add the field.
  private void applyParameters() {
    for (ReformDefinition.FieldSpec spec : definition.parameters) {
      SObjectField field = Naming.field(model, spec.name);
      Part existing = field == null ? null : partByField.get(field);
      if (existing != null) {
        overlay(existing, spec);
      } else {
        Part added = new Part();
        added.kind = Kind.FIELD;
        bindField(added, spec);
        add(added);
      }
    }
  }

  private void bindContent(Part part, String content) {
    part.content = content;
    if (String.isBlank(content)) {
      part.problems.add('Content must not be blank');
      return;
    }
    Matcher found = MERGE_FIELD.matcher(content);
    while (found.find()) {
      String named = found.group(1);
      inj.IPath path = model.path(Naming.inText(model, named));
      if (path == null) {
        part.problems.add('{!' + named + '} is not a field path on ' + model.name());
      } else {
        part.mergePaths.put(found.group(0), path);
      }
    }
  }

  // Columns

  private void bindColumns() {
    List<ReformDefinition.ColumnSpec> asked = definition.columns;
    if (asked.isEmpty()) {
      asked = defaultColumns();
    }
    for (ReformDefinition.ColumnSpec spec : asked) {
      Column column = new Column();
      column.name = spec.name;
      column.path = spec.name == null ? null : model.path(Naming.inText(model, spec.name));
      if (column.path == null) {
        column.problems.add(spec.name + ' is not a field path on ' + model.name());
      } else {
        column.name = column.path.name();
        column.label = spec.label ?? column.path.label();
        if (spec.open == true) {
          column.opens = opened(column.path);
        }
      }
      columns.add(column);
    }
  }

  // The Id of the record a column opens: its path without the field at the end, so Account.Name
  // opens AccountId and Contact.Account.Name opens Contact.AccountId. A path with no lookup opens
  // the row itself.
  private inj.IPath opened(inj.IPath path) {
    List<SObjectField> steps = new List<SObjectField>(path.fieldSequence());
    steps.remove(steps.size() - 1);
    return steps.isEmpty() ? model.path('Id') : Unify.s.path(steps);
  }

  // With no columns asked for: the record's name and when it was made and last changed.
  private List<ReformDefinition.ColumnSpec> defaultColumns() {
    List<String> names = new List<String>{ 'CreatedDate', 'LastModifiedDate' };
    SObjectField titleField = definition.namingField == null ? model.nameField() : Naming.field(model, definition.namingField);
    if (titleField != null) {
      names.add(0, titleField.getDescribe().getName());
    }
    List<ReformDefinition.ColumnSpec> made = new List<ReformDefinition.ColumnSpec>();
    for (String name : names) {
      if (model.fieldMap().containsKey(name)) {
        ReformDefinition.ColumnSpec spec = new ReformDefinition.ColumnSpec();
        spec.name = name;
        made.add(spec);
      }
    }
    return made;
  }

  // Rows

  private void bindRowConditions() {
    for (String filter : definition.filters) {
      inj.ICondition parsed = rule(filter, problems, 'filter');
      if (parsed != null) {
        rowConditions.add(parsed);
      }
    }
    for (Part part : parts) {
      if (part.usable() && part.isFixed) {
        rowConditions.add(Unify.s.eq(part.field, part.fixedValue));
      }
    }
    if (recordTypeId != null) {
      rowConditions.add(Unify.s.eq('RecordTypeId', recordTypeId));
    }
  }

  // A rule written as a condition, e.g. StageName != 'Closed Won' AND Amount > 1000.
  private inj.ICondition rule(String written, List<String> report, String what) {
    try {
      return model.parseCondition(Naming.inText(model, written));
    } catch (Exception unreadable) {
      report.add('Cannot read the ' + what + ' rule "' + written + '": ' + unreadable.getMessage());
      return null;
    }
  }

  // What the form reads

  // Finds every path a rule or merge field reads. Fields of the object itself make their parts
  // reactive; paths through a lookup are remembered under that lookup, as seen from the parent.
  private void traceWhatIsRead() {
    Set<inj.IPath> read = new Set<inj.IPath>();
    for (Part part : parts) {
      if (!part.usable()) {
        continue;
      }
      read.addAll(part.mergePaths.values());
      if (part.showWhen != null) {
        read.addAll(model.compileCondition(part.showWhen).getPaths());
      }
    }
    pathsRead.addAll(read);
    for (inj.IPath path : read) {
      List<SObjectField> steps = path.fieldSequence();
      fieldsRead.add(steps[0]);
      Part first = partByField.get(steps[0]);
      if (first != null) {
        first.reactive = true;
      }
      if (steps.size() > 1) {
        SObjectField lookup = steps.remove(0);
        if (!parentPaths.containsKey(lookup)) {
          parentPaths.put(lookup, new Set<inj.IPath>());
        }
        parentPaths.get(lookup).add(Unify.s.path(steps));
      }
    }
  }

  // Values

  // A fixed or default value, written as text, as the field's own type. Blank text means null. A
  // lookup's value may be its record's name rather than its Id (see named).
  private Object typed(String written, Part part, String what) {
    if (String.isBlank(written)) {
      return null;
    }
    Object value = written;
    Schema.SoapType wanted = part.describe.getSoapType();
    try {
      if (wanted == Schema.SoapType.BOOLEAN) {
        value = Boolean.valueOf(written);
      } else if (wanted == Schema.SoapType.INTEGER) {
        value = Integer.valueOf(written);
      } else if (wanted == Schema.SoapType.DOUBLE) {
        value = Decimal.valueOf(written);
      } else if (wanted == Schema.SoapType.DATE) {
        value = Date.valueOf(written);
      } else if (wanted == Schema.SoapType.DATETIME) {
        value = Datetime.valueOfGmt(written.replace('T', ' ').removeEnd('Z'));
      } else if (wanted == Schema.SoapType.ID) {
        value = Pattern.matches('[a-zA-Z0-9]{15}([a-zA-Z0-9]{3})?', written) ? Id.valueOf(written) : named(written, part, what);
      }
    } catch (Exception wrongType) {
      value = null;
      part.problems.add(what + ' "' + written + '" is not a valid ' + part.describe.getType() + ' for ' + part.describe.getName());
    }
    return value;
  }

  // A stored blueprint is metadata, which cannot hold an org's Ids, so a lookup's value may name the
  // record instead ("Standard User" for ProfileId): the one record of the lookup's object (the one
  // lookupTo chose, or the first it points at) with that name. One query for each value written so,
  // read as the user, as the engine reads a lookup's name: a record they may not see is not found.
  // An org's own test sees no data, so only a setup record's name (a profile, a user, a queue, a
  // record type) passes the guard test that calls ReformBlueprints.problems().
  private Object named(String written, Part part, String what) {
    List<SObjectType> pointsAt = part.describe.getReferenceTo();
    SObjectType target = part.lookupTo ?? (pointsAt.isEmpty() ? null : pointsAt[0]);
    inj.IModel targetModel = target == null ? null : Unify.s.model(target);
    SObjectField nameField = targetModel?.nameField();
    if (nameField == null) {
      part.problems.add(what + ' "' + written + '" is not an Id, and ' + part.describe.getName() + ' points at nothing with a name to find it by');
      return null;
    }
    List<SObject> found = new List<SObject>();
    if (target.getDescribe().isAccessible() && nameField.getDescribe().isAccessible()) {
      inj.IQuery finding = targetModel.query();
      finding.addCondition(Unify.s.eq(nameField, written));
      finding.setLimit(2);
      found = finding.withSharing(true).run();
    }
    if (found.size() != 1) {
      part.problems.add(what + ' "' + written + '" names ' + (found.isEmpty() ? 'no ' : 'more than one ') + targetModel.name());
      return null;
    }
    return found[0].Id;
  }
}
