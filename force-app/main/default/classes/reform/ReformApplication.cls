/**
 * An interview: several records entered on one screen and saved together, all of them or none.
 *
 * It is declared in a navigator's stored structure, under "applications", over the nodes the
 * structure already has: each step names a node, and that node's blueprint draws the step's forms.
 *
 *   "applications": {
 *     "onboard": {
 *       "label": "Onboard a company",
 *       "start": "company",
 *       "steps": [
 *         { "node": "person", "under": "company", "field": "AccountId", "label": "People", "least": 1 },
 *         { "node": "deal", "under": "company", "field": "AccountId", "label": "Deals" },
 *         { "node": "role", "under": "deal", "field": "OpportunityId", "label": "Contact roles",
 *           "choose": { "ContactId": "person" } } ] } }
 *
 * - `start` is the node of the one record the interview begins with. An edge offers the interview
 *   beside its list's New (`"application": "onboard"` on an edge whose child is that node), and the
 *   start record is filed under the place as the list's New files a record. An edge whose rows open
 *   another node can offer one that starts there: `"application": { "name": "onboard", "fill":
 *   { "Territory_Code__c": "Code__c" } }` gives the start's Territory_Code__c the place's Code__c, and the
 *   person needs to be able to make the start record, not the row.
 * - A step's records are drawn `under` the records of an earlier step, or under the record one of
 *   that step's lookups holds ("role.ContactId": the person a contact role names).
 * - `field` is the lookup on the step's records that takes that record's Id. A step with no field
 *   is tied by what it chooses.
 * - `choose` fills a lookup with one of the records entered at an earlier step: that step's own
 *   ("person"), or the ones its lookup holds ("role.ContactId": the people the roles name). A record made
 *   at that lookup goes in as made when the chosen lookup takes its object (a Person Account into a
 *   lookup to Account). A record picked there goes in as picked when the lookup takes it, and
 *   otherwise as the made object's record whose `fill` field holds it (the Person Account whose
 *   PersonContactId is the contact picked).
 * - `least` is how many records a step needs under each record it is under (none when left out).
 * - `name` names a step for the references; it is the node's name when left out.
 * - `label` is the step's heading on the screen; the blueprint's plural label when left out.
 *
 * A step may only be under, or choose from, a step declared before it, so the steps are saved in
 * the order they are written, and a cycle cannot be declared. ReformBlueprints.problems() checks
 * all of this, so an org's guard test catches a mistake before anyone opens the screen.
 *
 * Saving writes each step's records in one insert, and the records their lookups make in one more
 * (read back in one query when the lookup takes a field of them), under one savepoint. A step is
 * written with partial success, so every refused record of it is known; then everything is taken
 * back, and the refusals return keyed by the record, for the screen to show on each form. It is
 * done as the user throughout, with the checks a form's save makes (ReformEngine).
 */
global with sharing class ReformApplication {
  private static final Pattern REFERENCE = Pattern.compile('^([A-Za-z0-9_-]+)(?:\\.([A-Za-z0-9_]+))?$');

  /** What became of an interview: saved, or refused with a message for each record that was. */
  global class Outcome {
    @AuraEnabled
    global Boolean saved = false;
    /** The start record, once saved. */
    @AuraEnabled
    global Id startId;
    /** What was refused, by the key the screen gave the record. Empty when everything was saved. */
    @AuraEnabled
    global Map<String, String> refused = new Map<String, String>();
  }

  /**
   * Saves one interview of a stored structure: the records as the screen sends them, as JSON.
   *
   *   { "parameters": [ { "name": "ParentId", "fixedValue": "001..." } ],
   *     "records": [
   *       { "key": "r1", "step": "company", "values": { "Name": "Analytical Engines" } },
   *       { "key": "r2", "step": "person", "parent": "r1", "values": { "LastName": "Lovelace" } },
   *       { "key": "r3", "step": "deal", "parent": "r1", "values": { "Name": "First engine", ... } },
   *       { "key": "r4", "step": "role", "parent": "r3", "values": { "ContactId": { "chosen": "r2" } } } ] }
   *
   * `parameters` are laid over the start's blueprint (the place a list files its New under). A
   * chosen lookup holds the key of the record chosen. An org's own test calls this to pin what a
   * whole interview costs its triggers.
   */
  global static Outcome save(String structureName, String applicationName, String entered) {
    List<String> problems = new List<String>();
    Object input = String.isBlank(entered) ? null : JSON.deserializeUntyped(entered);
    Map<String, Object> given = ReformDefinition.keyed(input);
    Application declared = read(structureNamed(structureName), applicationName, items(given.get('parameters')), problems);
    if (!problems.isEmpty()) {
      throw new ReformEngine.ReformException('The application ' + applicationName + ' cannot be used: ' + String.join(problems, '; '));
    }
    Entries entries = new Entries(declared, items(given.get('records')));
    Outcome outcome = new Outcome();
    tooFew(declared, entries, outcome.refused);
    if (!outcome.refused.isEmpty()) {
      return outcome;
    }
    Saved saved = new Saved();
    Savepoint before = Database.setSavepoint();
    try {
      for (Step step : declared.steps) {
        write(step, entries.listed(step), saved, outcome.refused);
        if (!outcome.refused.isEmpty()) {
          Database.rollback(before);
          return outcome;
        }
      }
    } catch (Exception failed) {
      Database.rollback(before);
      throw failed;
    }
    outcome.saved = true;
    outcome.startId = saved.records.get(entries.start.key).Id;
    return outcome;
  }

  /**
   * What is wrong with the applications a structure declares, and with the edges that offer them.
   * For ReformBlueprints, which checks a stored structure.
   */
  public static List<String> problemsIn(Map<String, Object> structure) {
    List<String> found = new List<String>();
    if (structure.get('applications') == null) {
      return found;
    }
    if (!(structure.get('applications') instanceof Map<String, Object>)) {
      found.add('applications must be an object, each key an application');
      return found;
    }
    Map<String, Object> applications = (Map<String, Object>) structure.get('applications');
    if (!(structure.get('nodes') instanceof Map<String, Object>)) {
      found.add('applications need a structure written as nodes and edges');
      return found;
    }
    Map<String, Step> startOf = new Map<String, Step>();
    for (String name : applications.keySet()) {
      Application declared = read(structure, name, new List<Object>(), found);
      if (declared != null && !declared.steps.isEmpty()) {
        startOf.put(name, declared.steps[0]);
      }
    }
    Integer at = 0;
    for (Object edge : items(structure.get('edges'))) {
      at++;
      Map<String, Object> keyed = ReformDefinition.keyed(edge);
      Object written = keyed.get('application');
      Map<String, Object> offer = ReformDefinition.keyed(written);
      String offered = text(written instanceof Map<String, Object> ? offer.get('name') : written);
      if (written == null || (offered == null && !(written instanceof Map<String, Object>))) {
        continue;
      }
      String place = 'Edge ' + at + ' offers the application ' + offered;
      if (offered == null || !applications.containsKey(offered)) {
        found.add(place + ', and there is none by that name');
      } else if (startOf.containsKey(offered)) {
        Step start = startOf.get(offered);
        if (offer.get('fill') != null) {
          fillProblems(place, keyed, offer.get('fill'), start, structure, found);
        } else if (start.node != text(keyed.get('child'))) {
          found.add(place + ', which starts at ' + start.node + ', not at the edge\'s child ' + keyed.get('child'));
        }
      }
    }
    return found;
  }

  // An offer with `fill`: the interview starts at the node the edge opens, and each field of the
  // start named takes the value of a field of the place's record.
  private static void fillProblems(String place, Map<String, Object> edge, Object written, Step start, Map<String, Object> structure, List<String> found) {
    Object opens = edge.get('opens') instanceof Map<String, Object> ? ((Map<String, Object>) edge.get('opens')).get('node') : edge.get('opens');
    if (start.node != text(opens)) {
      found.add(place + ' with fill, which starts at ' + start.node + ', not at the node the edge opens');
      return;
    }
    Map<String, Object> fill = ReformDefinition.keyed(written);
    if (fill.isEmpty()) {
      found.add(place + ': fill must be an object, each key a field of ' + start.node + ' and each value a field of ' + edge.get('parent'));
      return;
    }
    String parent = text(edge.get('parent'));
    Step origin = step(place + ', fill', parent, ReformDefinition.keyed(structure.get('nodes')).get(parent), null, found);
    for (String target : fill.keySet()) {
      if (Naming.field(start.plan.model, target) == null) {
        found.add(place + ', fill: ' + start.plan.model.name() + ' has no field ' + target);
      }
      String source = text(fill.get(target));
      if (origin != null && (source == null || Naming.field(origin.plan.model, source) == null)) {
        found.add(place + ', fill: ' + origin.plan.model.name() + ' has no field ' + source);
      }
    }
  }

  //* The declaration

  private class Application {
    String name;
    // The start first, then the steps in the order they are written.
    List<Step> steps = new List<Step>();
    Map<String, Step> byName = new Map<String, Step>();
  }

  private class Step {
    String name;
    String node;
    String label;
    Integer least = 0;
    ReformPlan plan;
    Reference under;
    SObjectField field;
    Map<SObjectField, Reference> chosen = new Map<SObjectField, Reference>();
  }

  // An earlier step's records ("person"), or the records one of its lookups holds ("role.ContactId").
  private class Reference {
    String written;
    Step step;
    SObjectField lookup;

    // The objects a record named here can be of: the step's own, or the lookup's and the object it makes.
    List<SObjectType> objects() {
      if (lookup == null) {
        return new List<SObjectType>{ step.plan.model.token() };
      }
      List<SObjectType> found = new List<SObjectType>(lookup.getDescribe().getReferenceTo());
      ReformPlan made = step.plan.partFor(lookup)?.creates;
      if (made != null && !found.contains(made.model.token())) {
        found.add(made.model.token());
      }
      return found;
    }
  }

  // Reads one application, compiling each step's blueprint. Every mistake becomes a problem that says
  // where it is; null when there is no such application.
  private static Application read(Map<String, Object> structure, String name, List<Object> startParameters, List<String> problems) {
    Map<String, Object> nodes = ReformDefinition.keyed(structure.get('nodes'));
    Map<String, Object> applications = ReformDefinition.keyed(structure.get('applications'));
    if (nodes.isEmpty() && !applications.isEmpty()) {
      problems.add('applications need a structure written as nodes and edges');
      return null;
    }
    if (!(applications.get(name) instanceof Map<String, Object>)) {
      problems.add('There is no application ' + name);
      return null;
    }
    Map<String, Object> written = (Map<String, Object>) applications.get(name);
    String about = 'Application ' + name;
    Application declared = new Application();
    declared.name = name;
    String start = text(written.get('start'));
    if (start == null || !nodes.containsKey(start)) {
      problems.add(about + ': start must name a node' + (start == null ? '' : ', and ' + start + ' is not one'));
      return declared;
    }
    Step opening = step(about + ', start', start, nodes.get(start), startParameters, problems);
    if (opening == null) {
      return declared;
    }
    opening.name = start;
    opening.label = opening.plan.label;
    add(declared, opening);
    if (written.get('steps') != null && !(written.get('steps') instanceof List<Object>)) {
      problems.add(about + ': steps must be a list');
    }
    Integer at = 0;
    for (Object each : items(written.get('steps'))) {
      at++;
      String place = about + ', step ' + at;
      Map<String, Object> raw = each instanceof Map<String, Object> ? (Map<String, Object>) each : null;
      String node = raw == null ? null : text(raw.get('node'));
      if (node == null || !nodes.containsKey(node)) {
        problems.add(place + ': node must name a node' + (node == null ? '' : ', and ' + node + ' is not one'));
        continue;
      }
      Step made = step(place, node, nodes.get(node), null, problems);
      if (made == null) {
        continue;
      }
      made.name = text(raw.get('name')) ?? node;
      made.label = text(raw.get('label')) ?? made.plan.pluralLabel;
      place += ' (' + made.name + ')';
      if (declared.byName.containsKey(made.name)) {
        problems.add(place + ': another step is called ' + made.name + ' already; give this one a name');
        continue;
      }
      made.least = least(raw.get('least'), place, problems);
      if (text(raw.get('under')) == null) {
        problems.add(place + ': under must name an earlier step');
      } else {
        made.under = reference(declared, text(raw.get('under')), place + ', under', problems);
      }
      bindField(made, text(raw.get('field')), place, problems);
      bindChoices(made, declared, raw.get('choose'), place, problems);
      add(declared, made);
    }
    return declared;
  }

  private static void add(Application declared, Step step) {
    declared.steps.add(step);
    declared.byName.put(step.name, step);
  }

  // A step over a node: its blueprint, as a navigator draws the node's form, compiled.
  private static Step step(String place, String node, Object written, List<Object> parameters, List<String> problems) {
    Object blueprint = written instanceof Map<String, Object> ? ((Map<String, Object>) written).get('blueprint') : written;
    Map<String, Object> definition = new Map<String, Object>();
    if (blueprint instanceof String) {
      definition.put('name', blueprint);
    } else if (blueprint instanceof Map<String, Object>) {
      definition = ((Map<String, Object>) blueprint).clone();
    } else {
      problems.add(place + ': node ' + node + ' has no blueprint');
      return null;
    }
    if (parameters != null && !parameters.isEmpty()) {
      List<Object> all = new List<Object>(items(definition.get('parameters')));
      all.addAll(parameters);
      definition.put('parameters', all);
    }
    Step made = new Step();
    made.node = node;
    made.plan = ReformPlan.compile(ReformDefinition.resolve(definition));
    if (!made.plan.isUsable()) {
      problems.add(place + ': the blueprint of ' + node + ' cannot be used: ' + String.join(made.plan.allProblems(), '; '));
      return null;
    }
    return made;
  }

  private static Integer least(Object written, String place, List<String> problems) {
    if (written == null) {
      return 0;
    }
    try {
      Decimal asked = Decimal.valueOf(String.valueOf(written));
      if (asked >= 0 && asked == asked.intValue()) {
        return asked.intValue();
      }
    } catch (TypeException notANumber) {
      // Reported below.
    }
    problems.add(place + ': least must be a whole number, 0 or more');
    return 0;
  }

  // "person" or "role.ContactId", naming a step declared before.
  private static Reference reference(Application declared, String written, String place, List<String> problems) {
    Matcher parts = REFERENCE.matcher(written);
    if (!parts.matches()) {
      problems.add(place + ': ' + written + ' is not a step, or a step and one of its lookups');
      return null;
    }
    Step named = declared.byName.get(parts.group(1));
    if (named == null) {
      problems.add(place + ': ' + parts.group(1) + ' is not a step declared before this one');
      return null;
    }
    Reference found = new Reference();
    found.written = written;
    found.step = named;
    if (parts.group(2) != null) {
      found.lookup = Naming.field(named.plan.model, parts.group(2));
      if (found.lookup == null || found.lookup.getDescribe().getType() != Schema.DisplayType.REFERENCE) {
        problems.add(place + ': ' + named.plan.model.name() + ' has no lookup ' + parts.group(2));
        return null;
      }
    }
    return found;
  }

  // The lookup that takes the record the step is under.
  private static void bindField(Step step, String written, String place, List<String> problems) {
    if (written == null) {
      return;
    }
    SObjectField lookup = lookupOf(step, written, place + ', field', problems);
    if (lookup == null || step.under == null) {
      return;
    }
    if (!takesAny(lookup, step.under.objects())) {
      problems.add(place + ': ' + written + ' does not point at a ' + names(step.under.objects()) + ', which ' + step.under.written + ' holds');
      return;
    }
    step.field = lookup;
  }

  // The lookups filled with a record chosen from an earlier step.
  private static void bindChoices(Step step, Application declared, Object written, String place, List<String> problems) {
    if (written == null) {
      return;
    }
    if (!(written instanceof Map<String, Object>)) {
      problems.add(place + ': choose must be an object: each lookup, and the step it chooses from');
      return;
    }
    Map<String, Object> asked = (Map<String, Object>) written;
    for (String name : asked.keySet()) {
      SObjectField lookup = lookupOf(step, name, place + ', choose', problems);
      String source = text(asked.get(name));
      if (lookup == null) {
        continue;
      }
      if (source == null) {
        problems.add(place + ', choose: ' + name + ' needs the step it chooses from');
        continue;
      }
      if (lookup == step.field) {
        problems.add(place + ', choose: ' + name + ' is the field that ties the step already');
        continue;
      }
      Reference chosenFrom = reference(declared, source, place + ', choose ' + name, problems);
      if (chosenFrom == null) {
        continue;
      }
      if (!takesAny(lookup, chosenFrom.objects())) {
        problems.add(place + ', choose: ' + name + ' does not point at a ' + names(chosenFrom.objects()) + ', which ' + source + ' holds');
        continue;
      }
      step.chosen.put(lookup, chosenFrom);
    }
  }

  private static SObjectField lookupOf(Step step, String written, String place, List<String> problems) {
    SObjectField found = Naming.field(step.plan.model, written);
    if (found == null || found.getDescribe().getType() != Schema.DisplayType.REFERENCE) {
      problems.add(place + ': ' + step.plan.model.name() + ' has no lookup ' + written);
      return null;
    }
    return found;
  }

  private static Boolean takesAny(SObjectField lookup, List<SObjectType> objects) {
    for (SObjectType each : objects) {
      if (lookup.getDescribe().getReferenceTo().contains(each)) {
        return true;
      }
    }
    return false;
  }

  private static String names(List<SObjectType> objects) {
    List<String> written = new List<String>();
    for (SObjectType each : objects) {
      written.add(each.getDescribe().getName());
    }
    return String.join(written, ' or ');
  }

  //* What the screen sends

  private class Entry {
    String key;
    Step step;
    Entry parent;
    Map<String, Object> values = new Map<String, Object>();
    Map<SObjectField, String> chosen = new Map<SObjectField, String>();
  }

  // The records sent, checked against the declaration: each names a step, the record it is under and
  // the records it chooses. A record that does not fit is refused before anything is written.
  private class Entries {
    Entry start;
    Map<String, Entry> byKey = new Map<String, Entry>();
    Map<String, List<Entry>> byStep = new Map<String, List<Entry>>();

    Entries(Application declared, List<Object> sent) {
      for (Step step : declared.steps) {
        byStep.put(step.name, new List<Entry>());
      }
      Map<String, String> parentOf = new Map<String, String>();
      for (Object each : sent) {
        Map<String, Object> raw = ReformDefinition.keyed(each);
        Entry entry = new Entry();
        entry.key = text(raw.get('key'));
        entry.step = declared.byName.get(text(raw.get('step')));
        if (entry.key == null || byKey.containsKey(entry.key)) {
          throw new ReformEngine.ReformException('Each record needs a key of its own');
        }
        if (entry.step == null) {
          throw new ReformEngine.ReformException('The application ' + declared.name + ' has no step ' + raw.get('step'));
        }
        Map<String, Object> values = ReformDefinition.keyed(raw.get('values'));
        for (String name : values.keySet()) {
          Map<String, Object> value = ReformDefinition.keyed(values.get(name));
          if (value.containsKey('chosen')) {
            SObjectField lookup = Naming.field(entry.step.plan.model, name);
            if (lookup == null || !entry.step.chosen.containsKey(lookup)) {
              throw new ReformEngine.ReformException(name + ' is not chosen at ' + entry.step.name);
            }
            entry.chosen.put(lookup, text(value.get('chosen')));
          } else {
            entry.values.put(name, values.get(name));
          }
        }
        parentOf.put(entry.key, text(raw.get('parent')));
        byKey.put(entry.key, entry);
        byStep.get(entry.step.name).add(entry);
      }
      for (Entry entry : byKey.values()) {
        tie(entry, parentOf.get(entry.key), declared);
      }
    }

    private void tie(Entry entry, String parentKey, Application declared) {
      if (entry.step === declared.steps[0]) {
        if (start != null || parentKey != null) {
          throw new ReformEngine.ReformException('An interview has one start record, under nothing');
        }
        start = entry;
      } else {
        entry.parent = parentKey == null ? null : byKey.get(parentKey);
        if (entry.parent == null || entry.parent.step !== entry.step.under.step) {
          throw new ReformEngine.ReformException('A record of ' + entry.step.name + ' must be under a record of ' + entry.step.under.step.name);
        }
      }
      for (SObjectField lookup : entry.chosen.keySet()) {
        Entry chosen = byKey.get(entry.chosen.get(lookup));
        if (chosen == null || chosen.step !== entry.step.chosen.get(lookup).step) {
          throw new ReformEngine.ReformException(lookup.getDescribe().getLabel() + ' at ' + entry.step.name + ' must be a record of ' + entry.step.chosen.get(lookup).step.name);
        }
      }
    }

    List<Entry> listed(Step step) {
      return byStep.get(step.name);
    }
  }

  // Each record that has fewer records under it than a step's least, refused with what is missing.
  private static void tooFew(Application declared, Entries entries, Map<String, String> refused) {
    if (entries.start == null) {
      throw new ReformEngine.ReformException('An interview needs its start record');
    }
    for (Step step : declared.steps) {
      if (step.least == 0 || step.under == null) {
        continue;
      }
      for (Entry parent : entries.listed(step.under.step)) {
        Integer count = 0;
        for (Entry child : entries.listed(step)) {
          count += child.parent === parent ? 1 : 0;
        }
        if (count < step.least) {
          refuse(refused, parent.key, step.label + ': add at least ' + step.least);
        }
      }
    }
  }

  //* Saving

  // What the steps saved so far wrote: each record as inserted, and each record its lookups made.
  private class Saved {
    Map<String, SObject> records = new Map<String, SObject>();
    Map<String, Id> made = new Map<String, Id>();

    Id madeAt(String key, SObjectField lookup) {
      return made.get(key + '.' + lookup.getDescribe().getName());
    }
  }

  // One step's records: the records their lookups make first, one insert per lookup, then theirs in one.
  private static void write(Step step, List<Entry> entries, Saved saved, Map<String, String> refused) {
    if (entries.isEmpty()) {
      return;
    }
    ReformEngine engine = new ReformEngine(step.plan);
    Map<String, Map<SObjectField, Object>> tied = ties(step, entries, saved, refused);
    if (!refused.isEmpty()) {
      return;
    }
    Map<String, ReformEngine.Draft> drafts = new Map<String, ReformEngine.Draft>();
    Set<SObjectField> making = new Set<SObjectField>();
    for (Entry entry : entries) {
      try {
        ReformEngine.Draft drafted = engine.draft(entry.values, tied.get(entry.key));
        drafts.put(entry.key, drafted);
        making.addAll(drafted.toMake.keySet());
      } catch (ReformEngine.ReformException refusal) {
        refuse(refused, entry.key, refusal.getMessage());
      }
    }
    for (SObjectField lookup : making) {
      if (refused.isEmpty()) {
        make(engine, lookup, drafts, saved, refused);
      }
    }
    if (!refused.isEmpty()) {
      return;
    }
    Map<String, SObject> ready = new Map<String, SObject>();
    for (String key : drafts.keySet()) {
      try {
        ready.put(key, engine.prepared(drafts.get(key)));
      } catch (ReformEngine.ReformException refusal) {
        refuse(refused, key, refusal.getMessage());
      }
    }
    if (refused.isEmpty()) {
      insertAll(ready, '', refused);
      saved.records.putAll(ready);
    }
  }

  // The records one lookup makes for the step's drafts, in one insert, and the lookup filled from each.
  private static void make(ReformEngine engine, SObjectField lookup, Map<String, ReformEngine.Draft> drafts, Saved saved, Map<String, String> refused) {
    ReformPlan madePlan = engine.madeBy(lookup);
    ReformEngine maker = new ReformEngine(madePlan);
    Map<String, SObject> madeByKey = new Map<String, SObject>();
    for (String key : drafts.keySet()) {
      Map<String, Object> values = drafts.get(key).toMake.get(lookup);
      if (values == null) {
        continue;
      }
      try {
        madeByKey.put(key, maker.prepared(maker.draft(values, null)));
      } catch (ReformEngine.ReformException refusal) {
        refuse(refused, key, madePlan.label + ': ' + refusal.getMessage());
      }
    }
    if (!refused.isEmpty()) {
      return;
    }
    insertAll(madeByKey, madePlan.label + ': ', refused);
    if (!refused.isEmpty()) {
      return;
    }
    SObjectField fill = engine.fillOf(lookup);
    Map<Id, Object> filled = fill == null ? null : maker.madeValues(new Map<Id, SObject>(madeByKey.values()).keySet(), fill);
    for (String key : madeByKey.keySet()) {
      Id madeId = madeByKey.get(key).Id;
      Object value = fill == null ? madeId : filled.get(madeId);
      saved.made.put(key + '.' + lookup.getDescribe().getName(), madeId);
      try {
        if (value == null) {
          throw new ReformEngine.ReformException('The new ' + madePlan.label + ' has no ' + fill.getDescribe().getLabel());
        }
        engine.fill(drafts.get(key), lookup, value);
      } catch (ReformEngine.ReformException refusal) {
        refuse(refused, key, refusal.getMessage());
      }
    }
  }

  // What the interview fills on each of the step's records: the record it is under, and each record chosen.
  private static Map<String, Map<SObjectField, Object>> ties(Step step, List<Entry> entries, Saved saved, Map<String, String> refused) {
    Map<String, Map<SObjectField, Object>> tied = new Map<String, Map<SObjectField, Object>>();
    for (Entry entry : entries) {
      tied.put(entry.key, new Map<SObjectField, Object>());
    }
    if (step.field != null) {
      Map<String, String> parentKeys = new Map<String, String>();
      for (Entry entry : entries) {
        parentKeys.put(entry.key, entry.parent.key);
      }
      fillFrom(step.field, step.under, parentKeys, saved, tied, refused);
    }
    for (SObjectField lookup : step.chosen.keySet()) {
      Map<String, String> chosenKeys = new Map<String, String>();
      for (Entry entry : entries) {
        if (entry.chosen.get(lookup) != null) {
          chosenKeys.put(entry.key, entry.chosen.get(lookup));
        }
      }
      fillFrom(lookup, step.chosen.get(lookup), chosenKeys, saved, tied, refused);
    }
    return tied;
  }

  // For each record (by key), the value `target` takes from the record it names (by key) through the
  // reference. Records picked at a lookup that makes another object, where only that object fits,
  // are found by the made object's fill field: one query for all of them.
  private static void fillFrom(
    SObjectField target,
    Reference source,
    Map<String, String> namedKeys,
    Saved saved,
    Map<String, Map<SObjectField, Object>> tied,
    Map<String, String> refused
  ) {
    List<SObjectType> takes = target.getDescribe().getReferenceTo();
    Map<String, Id> heldBy = new Map<String, Id>();
    for (String key : namedKeys.keySet()) {
      SObject named = saved.records.get(namedKeys.get(key));
      if (source.lookup == null) {
        tied.get(key).put(target, named.Id);
        continue;
      }
      Id held = (Id) named.get(source.lookup);
      Id made = saved.madeAt(namedKeys.get(key), source.lookup);
      if (held != null && takes.contains(held.getSObjectType())) {
        tied.get(key).put(target, held);
      } else if (made != null && takes.contains(made.getSObjectType())) {
        tied.get(key).put(target, made);
      } else if (held != null) {
        heldBy.put(key, held);
      } else {
        refuse(refused, key, labelOf(target) + ': ' + source.written + ' holds nothing to put here');
      }
    }
    if (heldBy.isEmpty()) {
      return;
    }
    ReformPlan madePlan = source.step.plan.partFor(source.lookup)?.creates;
    SObjectField fill = source.step.plan.partFor(source.lookup)?.fill;
    Map<Id, List<Id>> foundBy = new Map<Id, List<Id>>();
    if (madePlan != null && fill != null && takes.contains(madePlan.model.token())) {
      inj.IQuery finding = madePlan.model.query();
      finding.fields().add(new Set<SObjectField>{ fill });
      finding.addCondition(Unify.s.iin(fill, new Set<Id>(heldBy.values())));
      for (SObject found : finding.withSharing(true).run()) {
        Id holding = (Id) found.get(fill);
        if (!foundBy.containsKey(holding)) {
          foundBy.put(holding, new List<Id>());
        }
        foundBy.get(holding).add(found.Id);
      }
    }
    for (String key : heldBy.keySet()) {
      List<Id> found = foundBy.get(heldBy.get(key));
      if (found == null || found.size() != 1) {
        refuse(refused, key, labelOf(target) + ': the record chosen at ' + source.written + ' is not one ' + names(takes) + ' can hold');
      } else {
        tied.get(key).put(target, found[0]);
      }
    }
  }

  // Inserts the records as the user with partial success, and refuses each record that failed.
  private static void insertAll(Map<String, SObject> byKey, String prefix, Map<String, String> refused) {
    if (byKey.isEmpty()) {
      return;
    }
    inj.IWork work = Unify.s.work().withSharing(true);
    work.options().optAllOrNone = false;
    for (SObject record : byKey.values()) {
      work.track(record);
    }
    work.apply();
    if (work.failures().isEmpty()) {
      return;
    }
    for (String key : byKey.keySet()) {
      inj.IWorkFailure failure = work.failureOf(byKey.get(key));
      if (failure != null) {
        refuse(refused, key, prefix + failure.getMessage());
      }
    }
  }

  private static void refuse(Map<String, String> refused, String key, String message) {
    refused.put(key, refused.containsKey(key) ? refused.get(key) + '; ' + message : message);
  }

  //* Reading

  // The structure stored on the blueprint with this name, as a map.
  private static Map<String, Object> structureNamed(String name) {
    String wanted = name?.trim();
    Blueprint__mdt stored = String.isBlank(wanted) ? null : ReformBlueprints.stored(new Set<String>{ wanted }).get(wanted.toLowerCase());
    if (stored == null || String.isBlank(stored.Structure__c)) {
      throw new ReformEngine.ReformException('There is no stored structure named ' + name);
    }
    Object parsed = JSON.deserializeUntyped(stored.Structure__c);
    if (!(parsed instanceof Map<String, Object>)) {
      throw new ReformEngine.ReformException('The structure ' + name + ' is not a JSON object');
    }
    return (Map<String, Object>) parsed;
  }

  private static String labelOf(SObjectField field) {
    return field.getDescribe().getLabel().removeEndIgnoreCase(' ID');
  }

  private static List<Object> items(Object value) {
    return value instanceof List<Object> ? (List<Object>) value : new List<Object>();
  }

  private static String text(Object value) {
    String written = value == null ? null : String.valueOf(value).trim();
    return String.isBlank(written) ? null : written;
  }
}
