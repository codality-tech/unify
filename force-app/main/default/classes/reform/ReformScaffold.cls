/**
 * A navigator's structure worked out from the schema: name an object and it draws that object, the
 * records it looks up to and the records that look up to it, a step or two out, each with a
 * blueprint made from its own fields. It is a starting point: save it as a stored structure (save,
 * which deploys a Reform_Blueprint__mdt record), then edit it, add filters and actions, or lay stored
 * blueprints over its nodes.
 *
 * What it takes, to keep the picture small and useful:
 * - objects the person can see and query, at most MOST_NODES of them;
 * - a lookup that points at one kind of record, leaving out the audit and system ones (created by,
 *   owner, record type and the like), and at most MOST_EACH_WAY lookups and as many children a node;
 * - no history, share, feed or change-event objects.
 * Each node's columns are its name and its required fields, then others, at most four; its form has
 * the fields a person can create, at most twelve.
 */
public with sharing class ReformScaffold {
  private static final Integer MOST_NODES = 12;
  private static final Integer MOST_EACH_WAY = 6;
  private static final Integer MOST_COLUMNS = 4;
  private static final Integer MOST_ELEMENTS = 12;
  private static final Integer DEEPEST = 2;
  private static final Set<String> SYSTEM_LOOKUPS = new Set<String>{ 'createdbyid', 'lastmodifiedbyid', 'ownerid', 'recordtypeid', 'masterrecordid' };
  private static final List<String> SYSTEM_SUFFIXES = new List<String>{ 'History', 'Share', 'Feed', 'ChangeEvent', '__Tag' };

  /** The structure, as JSON, for the object named, `steps` out (one or two). */
  public static String structureFor(String objectName, Integer steps) {
    inj.IModel root = Naming.model(Unify.s, objectName);
    if (root == null || !usable(root.token())) {
      throw new ReformEngine.ReformException('There is no object named ' + objectName + ' that you can see');
    }
    Integer depth = Math.max(1, Math.min(DEEPEST, steps == null ? 1 : steps));

    Map<String, Object> nodes = new Map<String, Object>();
    List<Object> edges = new List<Object>();
    Set<String> edgeKeys = new Set<String>();
    Map<String, Integer> levelOf = new Map<String, Integer>();
    List<SObjectType> waiting = new List<SObjectType>{ root.token() };
    levelOf.put(aliasOf(root.token()), 0);
    nodes.put(aliasOf(root.token()), node(root.token()));

    while (!waiting.isEmpty()) {
      SObjectType here = waiting.remove(0);
      String alias = aliasOf(here);
      if (levelOf.get(alias) >= depth) {
        continue;
      }
      DescribeSObjectResult described = here.getDescribe();
      // Up: what the object's records look up to, the likeliest first, at most MOST_EACH_WAY objects.
      Set<String> taken = new Set<String>();
      for (DescribeFieldResult lookup : rankedLookups(described)) {
        SObjectType parent = lookup.getReferenceTo()[0];
        if (roomFor(taken, aliasOf(parent)) && reach(parent, alias, nodes, levelOf, waiting)) {
          taken.add(aliasOf(parent));
          addEdge(edges, edgeKeys, aliasOf(parent), alias, lookup.getName(), null);
        }
      }
      // Down: the records that look up to it, the same way.
      taken = new Set<String>();
      List<ChildRelationship> children = rankedChildren(described);
      Map<String, Integer> waysIn = new Map<String, Integer>();
      for (ChildRelationship child : children) {
        String kindName = aliasOf(child.getChildSObject());
        waysIn.put(kindName, (waysIn.containsKey(kindName) ? waysIn.get(kindName) : 0) + 1);
      }
      for (ChildRelationship child : children) {
        SObjectType kind = child.getChildSObject();
        if (roomFor(taken, aliasOf(kind)) && reach(kind, alias, nodes, levelOf, waiting)) {
          taken.add(aliasOf(kind));
          DescribeFieldResult lookup = child.getField().getDescribe();
          // An object that looks up here more than one way gets a list for each, named by its lookup.
          String label = kind.getDescribe().getLabelPlural();
          if (waysIn.get(aliasOf(kind)) > 1) {
            label += ' (' + lookup.getLabel().removeEndIgnoreCase(' ID') + ')';
          }
          addEdge(edges, edgeKeys, alias, aliasOf(kind), lookup.getName(), label);
        }
      }
    }
    return JSON.serialize(new Map<String, Object>{ 'start' => aliasOf(root.token()), 'nodes' => nodes, 'edges' => edges });
  }

  /**
   * Saves a structure as a stored blueprint, so a navigator can name it and actions can be added to
   * it. A blueprint is metadata, so saving it is a deployment: the record is checked here, as a
   * deployment from a file is checked by the org's test (ReformBlueprints.problems), and then sent
   * to be deployed, which finishes a few seconds later. A name already taken is refused rather than
   * overwritten, and only a person who may customize the application may save, as in Setup.
   *
   * An org that does not let Unify deploy metadata from Apex refuses the deployment; the answer then
   * carries the reason and the record as a file, to deploy with the org's other metadata.
   */
  public static Saved save(String apiName, String objectName, String structure) {
    String wanted = apiName?.trim();
    if (String.isBlank(wanted)) {
      throw new ReformEngine.ReformException('Give the structure an API name');
    }
    if (!Pattern.matches('[A-Za-z][A-Za-z0-9_]{0,39}', wanted) || wanted.contains('__') || wanted.endsWith('_')) {
      throw new ReformEngine.ReformException(
        'An API name starts with a letter and has at most 40 letters, digits and underscores, with no two underscores together and none at the end: ' +
        wanted
      );
    }
    if (!mayCustomize()) {
      throw new ReformEngine.ReformException('Saving a structure needs the permission to customize the application, as editing it in Setup does');
    }
    if (!ReformBlueprints.stored(new Set<String>{ wanted }).isEmpty()) {
      throw new ReformEngine.ReformException('A blueprint named ' + wanted + ' is already stored');
    }
    Reform_Blueprint__mdt record = new Reform_Blueprint__mdt(DeveloperName = wanted, MasterLabel = wanted, Sobject_Name__c = objectName, Structure__c = structure);
    List<String> wrong = ReformBlueprints.problemsOf(record);
    if (!wrong.isEmpty()) {
      throw new ReformEngine.ReformException('The structure was not saved: ' + String.join(wrong, '; '));
    }

    Map<SObjectField, String> values = new Map<SObjectField, String>{
      Reform_Blueprint__mdt.Sobject_Name__c => objectName,
      Reform_Blueprint__mdt.Structure__c => structure
    };
    Saved saved = new Saved();
    saved.name = wanted;
    saved.fileName = 'customMetadata/' + TYPE_NAME + '.' + wanted + '.md-meta.xml';
    saved.file = recordFile(wanted, values);
    try {
      saved.jobId = deployer.deploy(container(wanted, values));
    } catch (Exception refused) {
      saved.refusal = refused.getMessage();
    }
    return saved;
  }

  /** What a save did: sent the record to be deployed (jobId), or not, and why (refusal). */
  public class Saved {
    @AuraEnabled
    public String name;
    /** The deployment, as Setup's Deployment Status shows it; empty when the org refused it. */
    @AuraEnabled
    public Id jobId;
    /** Why the org would not deploy it from Apex; empty when it was sent. */
    @AuraEnabled
    public String refusal;
    /** Where the record goes in a project's source, and what it holds. */
    @AuraEnabled
    public String fileName;
    @AuraEnabled
    public String file;
  }

  /** Whether the stored blueprint is there yet: a builder waits on this after a save. */
  public static Boolean isStored(String apiName) {
    return String.isNotBlank(apiName) && !ReformBlueprints.stored(new Set<String>{ apiName }).isEmpty();
  }

  // The type as metadata names it: with the package's namespace where it has one.
  private static final String TYPE_NAME = String.valueOf(Reform_Blueprint__mdt.SObjectType).removeEnd('__mdt');

  /** Sends metadata to be deployed; a test puts its own in, as a test cannot deploy. */
  public interface Deployer {
    Id deploy(Metadata.DeployContainer container);
  }

  private class PlatformDeployer implements Deployer {
    public Id deploy(Metadata.DeployContainer container) {
      return Metadata.Operations.enqueueDeployment(container, null);
    }
  }

  @TestVisible
  private static Deployer deployer = new PlatformDeployer();

  private static Metadata.DeployContainer container(String name, Map<SObjectField, String> values) {
    Metadata.CustomMetadata record = new Metadata.CustomMetadata();
    record.fullName = TYPE_NAME + '.' + name;
    record.label = name;
    record.protected_x = false;
    for (SObjectField field : values.keySet()) {
      if (values.get(field) != null) {
        Metadata.CustomMetadataValue value = new Metadata.CustomMetadataValue();
        value.field = field.getDescribe().getName();
        value.value = values.get(field);
        record.values.add(value);
      }
    }
    Metadata.DeployContainer container = new Metadata.DeployContainer();
    container.addMetadata(record);
    return container;
  }

  // The record as a source file, as sf project retrieve writes one.
  @TestVisible
  private static String recordFile(String name, Map<SObjectField, String> values) {
    List<String> lines = new List<String>{
      '<?xml version="1.0" encoding="UTF-8"?>',
      '<CustomMetadata xmlns="http://soap.sforce.com/2006/04/metadata" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema">',
      '    <label>' + name.escapeXml() + '</label>',
      '    <protected>false</protected>'
    };
    for (SObjectField field : values.keySet()) {
      if (values.get(field) != null) {
        lines.add('    <values>');
        lines.add('        <field>' + field.getDescribe().getName() + '</field>');
        lines.add('        <value xsi:type="xsd:string">' + values.get(field).escapeXml() + '</value>');
        lines.add('    </values>');
      }
    }
    lines.add('</CustomMetadata>');
    return String.join(lines, '\n') + '\n';
  }

  // Customize Application, from a profile or a permission set: what editing the record in Setup needs.
  private static Boolean mayCustomize() {
    inj.IQuery granted = Unify.s.model(PermissionSetAssignment.SObjectType).query();
    granted.addCondition(Unify.s.eq(PermissionSetAssignment.AssigneeId, UserInfo.getUserId()));
    granted.addCondition(Unify.s.eq(new List<SObjectField>{ PermissionSetAssignment.PermissionSetId, PermissionSet.PermissionsCustomizeApplication }, true));
    return granted.count() > 0;
  }

  //* Nodes

  private static String aliasOf(SObjectType kind) {
    return kind.getDescribe().getName();
  }

  // Adds the object as a node one step further out, unless it is there already or there is no room.
  private static Boolean reach(SObjectType kind, String reachedFrom, Map<String, Object> nodes, Map<String, Integer> levelOf, List<SObjectType> waiting) {
    String alias = aliasOf(kind);
    if (nodes.containsKey(alias)) {
      return true;
    }
    if (nodes.size() >= MOST_NODES || !usable(kind)) {
      return false;
    }
    nodes.put(alias, node(kind));
    levelOf.put(alias, levelOf.get(reachedFrom) + 1);
    waiting.add(kind);
    return true;
  }

  private static Map<String, Object> node(SObjectType kind) {
    DescribeSObjectResult described = kind.getDescribe();
    List<Object> columns = new List<Object>();
    List<Object> elements = new List<Object>();
    String nameField;
    List<DescribeFieldResult> required = new List<DescribeFieldResult>();
    List<DescribeFieldResult> others = new List<DescribeFieldResult>();
    for (SObjectField field : sortedFields(described)) {
      DescribeFieldResult about = field.getDescribe();
      if (!about.isAccessible()) {
        continue;
      }
      if (about.isNameField()) {
        nameField = about.getName();
      } else if (about.isCreateable() && !about.isNillable() && !about.isDefaultedOnCreate() && about.getType() != DisplayType.BOOLEAN) {
        required.add(about);
      } else if (about.isCreateable() && shown(about)) {
        others.add(about);
      }
    }
    if (nameField != null) {
      columns.add(new Map<String, Object>{ 'name' => nameField });
      if (described.fields.getMap().get(nameField).getDescribe().isCreateable()) {
        elements.add(element(nameField));
      }
    }
    for (List<DescribeFieldResult> kindOf : new List<List<DescribeFieldResult>>{ required, others }) {
      for (DescribeFieldResult about : kindOf) {
        if (columns.size() < MOST_COLUMNS && about.getType() != DisplayType.TEXTAREA) {
          columns.add(columnFor(about));
        }
        if (elements.size() < MOST_ELEMENTS) {
          elements.add(element(about.getName()));
        }
      }
    }
    return new Map<String, Object>{
      'label' => described.getLabel(),
      'blueprint' => new Map<String, Object>{ 'sobjectName' => described.getName(), 'columns' => columns, 'elements' => elements }
    };
  }

  // A lookup is shown by the name of the record it points at (Account.Name), under the lookup's own
  // label (Account), not by its Id.
  private static Map<String, Object> columnFor(DescribeFieldResult about) {
    String nameField = about.getType() == DisplayType.REFERENCE && about.getReferenceTo().size() == 1 && about.getRelationshipName() != null
      ? nameFieldOf(about.getReferenceTo()[0])
      : null;
    if (nameField == null) {
      return new Map<String, Object>{ 'name' => about.getName() };
    }
    return new Map<String, Object>{ 'name' => about.getRelationshipName() + '.' + nameField, 'label' => about.getLabel().removeEndIgnoreCase(' ID') };
  }

  private static String nameFieldOf(SObjectType kind) {
    for (SObjectField field : kind.getDescribe().fields.getMap().values()) {
      DescribeFieldResult about = field.getDescribe();
      if (about.isNameField() && about.isAccessible()) {
        return about.getName();
      }
    }
    return null;
  }

  private static Map<String, Object> element(String fieldName) {
    return new Map<String, Object>{ 'field' => new Map<String, Object>{ 'name' => fieldName } };
  }

  // A field worth a column or a place on the form: not a long text, not one the platform keeps.
  private static Boolean shown(DescribeFieldResult about) {
    return about.getType() != DisplayType.BASE64 && about.getType() != DisplayType.ENCRYPTEDSTRING && !about.isCalculated() && !about.isAutoNumber();
  }

  private static Boolean usable(SObjectType kind) {
    DescribeSObjectResult described = kind.getDescribe();
    if (!described.isAccessible() || !described.isQueryable() || described.isDeprecatedAndHidden()) {
      return false;
    }
    for (String suffix : SYSTEM_SUFFIXES) {
      if (described.getName().endsWith(suffix)) {
        return false;
      }
    }
    return true;
  }

  //* Edges

  private static Boolean upward(DescribeFieldResult lookup) {
    return lookup.getType() == DisplayType.REFERENCE &&
      lookup.isAccessible() &&
      lookup.isFilterable() &&
      lookup.getReferenceTo().size() == 1 &&
      !SYSTEM_LOOKUPS.contains(lookup.getName().toLowerCase());
  }

  private static Boolean downward(ChildRelationship child) {
    DescribeFieldResult lookup = child.getField().getDescribe();
    return child.getRelationshipName() != null && !child.isDeprecatedAndHidden() && lookup.isFilterable() && !SYSTEM_LOOKUPS.contains(lookup.getName().toLowerCase());
  }

  // An object already taken this way has room for another of its lookups.
  private static Boolean roomFor(Set<String> taken, String alias) {
    return taken.contains(alias) || taken.size() < MOST_EACH_WAY;
  }

  // One edge per lookup, whichever end found it first.
  private static Integer addEdge(List<Object> edges, Set<String> keys, String parent, String child, String field, String label) {
    String key = parent + '|' + child + '|' + field;
    if (keys.contains(key)) {
      return 0;
    }
    keys.add(key);
    Map<String, Object> edge = new Map<String, Object>{ 'parent' => parent, 'child' => child, 'field' => field };
    if (label != null) {
      edge.put('label', label);
    }
    edges.add(edge);
    return 1;
  }

  //* Order, so the same schema draws the same structure

  private static List<SObjectField> sortedFields(DescribeSObjectResult described) {
    Map<String, SObjectField> byName = described.fields.getMap();
    List<String> names = new List<String>(byName.keySet());
    names.sort();
    List<SObjectField> sorted = new List<SObjectField>();
    for (String name : names) {
      sorted.add(byName.get(name));
    }
    return sorted;
  }

  // The likeliest first: an org's own objects, then those with a tab in an app the person can use
  // (how the platform itself offers its business objects, not its plumbing), then by name.
  private static String rank(SObjectType kind) {
    DescribeSObjectResult described = kind.getDescribe();
    return (described.isCustom() ? '0' : '1') + (tabbed.contains(described.getName()) ? '0' : '1') + described.getName();
  }

  // The objects with a tab in the apps the person can use, read once a transaction.
  private static Set<String> tabbed {
    get {
      if (tabbed == null) {
        tabbed = new Set<String>();
        for (DescribeTabSetResult app : Schema.describeTabs()) {
          for (DescribeTabResult tab : app.getTabs()) {
            if (String.isNotBlank(tab.getSobjectName())) {
              tabbed.add(tab.getSobjectName());
            }
          }
        }
      }
      return tabbed;
    }
    set;
  }

  private static List<DescribeFieldResult> rankedLookups(DescribeSObjectResult described) {
    Map<String, DescribeFieldResult> byKey = new Map<String, DescribeFieldResult>();
    for (SObjectField field : sortedFields(described)) {
      DescribeFieldResult lookup = field.getDescribe();
      if (upward(lookup)) {
        byKey.put(rank(lookup.getReferenceTo()[0]) + '.' + lookup.getName(), lookup);
      }
    }
    List<String> keys = new List<String>(byKey.keySet());
    keys.sort();
    List<DescribeFieldResult> ranked = new List<DescribeFieldResult>();
    for (String key : keys) {
      ranked.add(byKey.get(key));
    }
    return ranked;
  }

  private static List<ChildRelationship> rankedChildren(DescribeSObjectResult described) {
    Map<String, ChildRelationship> byKey = new Map<String, ChildRelationship>();
    for (ChildRelationship child : described.getChildRelationships()) {
      if (downward(child) && usable(child.getChildSObject())) {
        byKey.put(rank(child.getChildSObject()) + '.' + child.getField().getDescribe().getName(), child);
      }
    }
    List<String> keys = new List<String>(byKey.keySet());
    keys.sort();
    List<ChildRelationship> ranked = new List<ChildRelationship>();
    for (String key : keys) {
      ranked.add(byKey.get(key));
    }
    return ranked;
  }
}
