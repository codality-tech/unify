/**
 * Stored blueprints: the org's Blueprint__mdt records. A blueprint is metadata, so it deploys
 * with the code it describes and nothing runs when it is saved. Its checks run in three places:
 * - problems(), which an org calls from a test of its own, so a blueprint that does not resolve
 *   fails the deployment that brings it (a test in this package does not run in the org's deploys);
 * - ReformScaffold.save, before the builder deploys a structure;
 * - the components, which show a part they cannot draw with the reason.
 *
 * Long text is read with a query: getAll() cuts a long text area off at 255 characters.
 */
global class ReformBlueprints extends inj.BaseDomain {
  // Blueprints a test holds in memory instead of the org's records (a test cannot insert metadata).
  @TestVisible
  private static List<Blueprint__mdt> held;

  global ReformBlueprints() {
    super();
  }

  public ReformBlueprints(List<Blueprint__mdt> records) {
    super(Unify.s.model(Blueprint__mdt.SObjectType), records);
  }

  /**
   * Tests store blueprints by handing them here; from then on the test sees these and none of the
   * org's. Each call adds to what is held.
   */
  @TestVisible
  private static void use(List<Blueprint__mdt> blueprints) {
    held = held ?? new List<Blueprint__mdt>();
    held.addAll(blueprints);
  }

  /**
   * The stored blueprints with these names, keyed by name in lower case. Where an installed package
   * and the org both hold a blueprint by one name, the org's own is the one found.
   */
  public static Map<String, Blueprint__mdt> stored(Set<String> apiNames) {
    Set<String> wanted = new Set<String>();
    for (String name : apiNames) {
      if (String.isNotBlank(name)) {
        wanted.add(name.trim().toLowerCase());
      }
    }
    Map<String, Blueprint__mdt> byName = new Map<String, Blueprint__mdt>();
    if (wanted.isEmpty()) {
      return byName;
    }
    List<Blueprint__mdt> found = held;
    if (found == null) {
      found = (List<Blueprint__mdt>) ((ReformBlueprintQuery) Unify.s.qf().make(Blueprint__mdt.SObjectType)).named(wanted).run();
    }
    for (Blueprint__mdt blueprint : found) {
      String key = blueprint.DeveloperName?.toLowerCase();
      if (!wanted.contains(key)) {
        continue;
      }
      if (!byName.containsKey(key) || String.isBlank(blueprint.NamespacePrefix)) {
        byName.put(key, blueprint);
      }
    }
    return byName;
  }

  /** Every stored blueprint. */
  private static List<Blueprint__mdt> everyStored() {
    if (held != null) {
      return held;
    }
    return (List<Blueprint__mdt>) Unify.s.qf().make(Blueprint__mdt.SObjectType).run();
  }

  /**
   * What is wrong with each stored blueprint, by name; a blueprint with nothing wrong has no entry.
   * An org runs it from a test of its own, so a blueprint that does not resolve fails the deployment:
   *
   *   Assert.areEqual(new Map<String, List<String>>(), unif.ReformBlueprints.problems());
   */
  global static Map<String, List<String>> problems() {
    Map<String, List<String>> found = new Map<String, List<String>>();
    for (Blueprint__mdt blueprint : everyStored()) {
      List<String> wrong = problemsOf(blueprint);
      if (!wrong.isEmpty()) {
        String name = String.isBlank(blueprint.NamespacePrefix) ? blueprint.DeveloperName : blueprint.NamespacePrefix + '__' + blueprint.DeveloperName;
        found.put(name, wrong);
      }
    }
    return found;
  }

  /**
   * What is wrong with a definition as a component sends it (the keys of the stored JSON, with
   * filters and parameters): laid over the stored blueprint it names, as the server lays it, then
   * checked as a stored one is. The reform-blueprints skill checks what a navigator will send with it.
   */
  global static List<String> problemsOf(Map<String, Object> sent) {
    return ReformPlan.compile(ReformDefinition.resolve(sent ?? new Map<String, Object>())).allProblems();
  }

  /** What is wrong with one blueprint: its object, fields, rules, merge fields, columns and structure. */
  public static List<String> problemsOf(Blueprint__mdt blueprint) {
    List<String> found = ReformPlan.compile(ReformDefinition.fromRecord(blueprint)).allProblems();
    found.addAll(structureProblems(blueprint.Structure__c));
    return found;
  }

  //* Structures

  /**
   * What is wrong with a navigator's structure: JSON that does not parse, a value that is not an
   * object, stored blueprints it names that are not there, and its interviews (applications; see
   * ReformApplication). What its edges say about fields is checked where the navigator draws them,
   * each in its own place.
   */
  public static List<String> structureProblems(String written) {
    List<String> found = new List<String>();
    if (String.isBlank(written)) {
      return found;
    }
    Object parsed;
    try {
      parsed = JSON.deserializeUntyped(written);
    } catch (JSONException malformed) {
      found.add('Structure is not valid JSON: ' + malformed.getMessage());
      return found;
    }
    if (!(parsed instanceof Map<String, Object>)) {
      found.add('Structure must be a JSON object: nodes and edges, or a blueprint with related and lookups');
      return found;
    }
    Set<String> named = new Set<String>();
    Map<String, Object> structure = (Map<String, Object>) parsed;
    if (structure.get('nodes') instanceof Map<String, Object>) {
      for (Object node : ((Map<String, Object>) structure.get('nodes')).values()) {
        if (node instanceof Map<String, Object>) {
          namesIn(((Map<String, Object>) node).get('blueprint'), named, 0);
        } else {
          namesIn(node, named, 0);
        }
      }
    } else {
      // The nested form: the structure is the first blueprint, and its relations hold the rest.
      namesIn(structure, named, 0);
    }
    Map<String, Blueprint__mdt> there = named.isEmpty() ? new Map<String, Blueprint__mdt>() : stored(named);
    for (String name : named) {
      if (!there.containsKey(name.toLowerCase())) {
        found.add('Structure names the blueprint ' + name + ', and none is stored by that name');
      }
    }
    // Its interviews compile the blueprints they draw, so they are checked once those are all there.
    if (found.isEmpty()) {
      found.addAll(ReformApplication.problemsIn(structure));
    }
    return found;
  }

  // The stored blueprints a blueprint in a structure names: itself, when it is only a name or a map
  // with a name and no object, and those of its related and lookups, at any depth a person writes.
  private static void namesIn(Object blueprint, Set<String> named, Integer depth) {
    if (blueprint instanceof String) {
      if (String.isNotBlank((String) blueprint)) {
        named.add(((String) blueprint).trim());
      }
      return;
    }
    if (!(blueprint instanceof Map<String, Object>) || depth > 20) {
      return;
    }
    Map<String, Object> keyed = (Map<String, Object>) blueprint;
    // An inline blueprint may carry a name that no stored one has; only a bare reference must exist.
    if (keyed.get('name') instanceof String && keyed.get('sobjectName') == null) {
      namesIn(keyed.get('name'), named, depth + 1);
    }
    for (String side : new List<String>{ 'related', 'lookups' }) {
      if (keyed.get(side) instanceof List<Object>) {
        for (Object relation : (List<Object>) keyed.get(side)) {
          if (relation instanceof Map<String, Object>) {
            namesIn(((Map<String, Object>) relation).get('blueprint'), named, depth + 1);
          }
        }
      }
    }
  }
}
