/**
 * The entry points Lightning components call. Each takes a blueprint (a map naming a stored
 * blueprint, carrying its own definition, or both) and answers with a ReformView.
 */
public with sharing class ReformApi {
  /** The form for the values the component holds; with save, the record is written first. */
  @AuraEnabled
  public static ReformView.Form form(Map<String, Object> blueprint, Map<String, Object> values, Boolean save) {
    try {
      return engineFor(blueprint).form(values, save);
    } catch (Exception failed) {
      throw surfaced(failed);
    }
  }

  /**
   * The same form with each lookup's record named, for a component that shows a record as plain
   * values before it is edited: there a lookup's Id says nothing. One more query for each object
   * the lookups point at, so only that component asks for it.
   */
  @AuraEnabled
  public static ReformView.Form formWithNames(Map<String, Object> blueprint, Map<String, Object> values, Boolean save) {
    try {
      return engineFor(blueprint).form(values, save, true);
    } catch (Exception failed) {
      throw surfaced(failed);
    }
  }

  /** A page of the records the blueprint lists, narrowed by a search term when one is given. */
  @AuraEnabled
  public static ReformView.Table table(Map<String, Object> blueprint, Integer pageSize, Integer skip, String search) {
    try {
      return engineFor(blueprint).table(pageSize, skip, search);
    } catch (Exception failed) {
      throw surfaced(failed);
    }
  }

  /** The same page, cacheable, for a component that wires it. */
  @AuraEnabled(cacheable=true)
  public static ReformView.Table tableWired(Map<String, Object> blueprint, Integer pageSize, Integer skip, String search) {
    return table(blueprint, pageSize, skip, search);
  }

  /**
   * The structure a navigator walks: the JSON stored on the blueprint with this API name. A
   * navigator can also be given its structure whole, and then never asks for one.
   */
  @AuraEnabled(cacheable=true)
  public static String structure(String name) {
    try {
      String wanted = name?.trim();
      Blueprint__mdt stored = String.isBlank(wanted) ? null : ReformBlueprints.stored(new Set<String>{ wanted }).get(wanted.toLowerCase());
      if (stored == null) {
        throw new ReformEngine.ReformException('There is no stored blueprint named ' + name);
      }
      if (String.isBlank(stored.Structure__c)) {
        throw new ReformEngine.ReformException('The blueprint ' + stored.DeveloperName + ' has no structure');
      }
      return stored.Structure__c;
    } catch (Exception failed) {
      throw surfaced(failed);
    }
  }

  /** Whether the person may see other users' access (the navigator's lens; see ReformLens). */
  @AuraEnabled(cacheable=true)
  public static Boolean lensAllowed() {
    return ReformLens.allowed();
  }

  /**
   * What a user can do with each record: None, Read, Edit, Delete, Transfer or All. A record that
   * is not in the answer is not known (see ReformLens).
   */
  @AuraEnabled
  public static Map<Id, String> recordAccess(Id userId, List<Id> recordIds) {
    try {
      return ReformLens.access(userId, recordIds);
    } catch (Exception failed) {
      throw surfaced(failed);
    }
  }

  /**
   * Runs an action a stored structure writes on a node, for the record a navigator is at (see
   * ReformActions). Only actions in a stored structure run.
   */
  @AuraEnabled
  public static ReformActions.Outcome runAction(String structureName, String node, String label, Id recordId) {
    try {
      return ReformActions.run(structureName, node, label, recordId);
    } catch (Exception failed) {
      throw surfaced(failed);
    }
  }

  /**
   * A structure worked out from the schema around one object, `steps` out (see ReformScaffold).
   * Not cached, so drawing again shows the schema as it is now.
   */
  @AuraEnabled
  public static String scaffold(String objectName, Integer steps) {
    try {
      return ReformScaffold.structureFor(objectName, steps);
    } catch (Exception failed) {
      throw surfaced(failed);
    }
  }

  /**
   * Stores a structure under a new name, for a navigator to use and a person to edit: sends it to be
   * deployed as a Blueprint__mdt record (see ReformScaffold.save).
   */
  @AuraEnabled
  public static ReformScaffold.Saved saveStructure(String apiName, String objectName, String structure) {
    try {
      return ReformScaffold.save(apiName, objectName, structure);
    } catch (Exception failed) {
      throw surfaced(failed);
    }
  }

  /** Whether a blueprint by this name is stored yet; not cached, as a builder asks until it is. */
  @AuraEnabled
  public static Boolean isStored(String apiName) {
    try {
      return ReformScaffold.isStored(apiName);
    } catch (Exception failed) {
      throw surfaced(failed);
    }
  }

  /**
   * Saves an interview a stored structure declares (see ReformApplication): the records the screen
   * holds, as JSON. What is refused comes back by record, for the screen to show on each form.
   */
  @AuraEnabled
  public static ReformApplication.Outcome saveApplication(String structureName, String application, String entered) {
    try {
      return ReformApplication.save(structureName, application, entered);
    } catch (Exception failed) {
      throw surfaced(failed);
    }
  }

  @AuraEnabled
  public static void remove(Map<String, Object> blueprint, Id recordId) {
    try {
      engineFor(blueprint).remove(recordId);
    } catch (Exception failed) {
      throw surfaced(failed);
    }
  }

  private static ReformEngine engineFor(Map<String, Object> blueprint) {
    return new ReformEngine(ReformPlan.compile(ReformDefinition.resolve(blueprint)));
  }

  // The message a component should show. A DML failure reads better as its first row's message.
  private static AuraHandledException surfaced(Exception failed) {
    String message = failed.getMessage();
    if (failed instanceof DmlException && ((DmlException) failed).getNumDml() > 0) {
      message = ((DmlException) failed).getDmlMessage(0);
    }
    AuraHandledException shown = new AuraHandledException(message);
    shown.setMessage(message);
    return shown;
  }
}
