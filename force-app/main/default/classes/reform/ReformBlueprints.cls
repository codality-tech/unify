/**
 * Stored blueprints. A blueprint is checked when it is saved: its object, fields, rules, merge
 * fields and columns must all resolve, so a mistake is caught by the admin who made it and not by
 * the user who opens the form.
 */
global class ReformBlueprints extends inj.BaseDomain {
  global ReformBlueprints() {
    super();
  }

  public ReformBlueprints(List<Reform_Blueprint__c> records) {
    super(Unify.s.model(Reform_Blueprint__c.SObjectType), records);
  }

  /** The stored blueprints with these API names, keyed by API name in lower case. */
  public static Map<String, Reform_Blueprint__c> stored(Set<String> apiNames) {
    ReformBlueprintQuery wanted = ((ReformBlueprintQuery) Unify.s.qf().make(Reform_Blueprint__c.SObjectType)).named(apiNames);
    Map<String, Reform_Blueprint__c> byName = new Map<String, Reform_Blueprint__c>();
    for (SObject row : wanted.run()) {
      Reform_Blueprint__c blueprint = (Reform_Blueprint__c) row;
      byName.put(blueprint.Api_Name__c.toLowerCase(), blueprint);
    }
    return byName;
  }

  /** What is wrong with each blueprint, by position; a blueprint with nothing wrong has no entry. */
  public Map<Integer, List<String>> problems() {
    Map<Integer, List<String>> found = new Map<Integer, List<String>>();
    List<SObject> rows = records();
    for (Integer at = 0; at < rows.size(); at++) {
      List<String> wrong = problemsOf((Reform_Blueprint__c) rows[at]);
      if (!wrong.isEmpty()) {
        found.put(at, wrong);
      }
    }
    return found;
  }

  // Only blueprints whose definition changed are checked again; on insert that is all of them.
  public override void onBeforeUpsert(Map<Id, SObject> oldMap) {
    Set<SObjectField> defining = new Set<SObjectField>{
      Reform_Blueprint__c.Sobject_Name__c,
      Reform_Blueprint__c.Record_Type_Developer_Name__c,
      Reform_Blueprint__c.Naming_Field__c,
      Reform_Blueprint__c.Elements__c,
      Reform_Blueprint__c.Columns__c,
      Reform_Blueprint__c.Structure__c
    };
    for (SObject changed : getChangedRecords(oldMap, defining)) {
      List<String> wrong = problemsOf((Reform_Blueprint__c) changed);
      if (!wrong.isEmpty()) {
        changed.addError(String.join(wrong, '; '));
      }
    }
  }

  private static List<String> problemsOf(Reform_Blueprint__c blueprint) {
    List<String> found = ReformPlan.compile(ReformDefinition.fromRecord(blueprint)).allProblems();
    found.addAll(structureProblems(blueprint.Structure__c));
    return found;
  }

  //* Structures

  /**
   * What is wrong with a navigator's structure: JSON that does not parse, a value that is not an
   * object, and stored blueprints it names that are not there. What its edges say about fields is
   * checked where the navigator draws them, each in its own place.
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
    if (named.isEmpty()) {
      return found;
    }
    Map<String, Reform_Blueprint__c> there = stored(named);
    for (String name : named) {
      if (!there.containsKey(name.toLowerCase())) {
        found.add('Structure names the blueprint ' + name + ', and none is stored by that name');
      }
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
