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
      Reform_Blueprint__c stored = String.isBlank(wanted) ? null : ReformBlueprints.stored(new Set<String>{ wanted }).get(wanted.toLowerCase());
      if (stored == null) {
        throw new ReformEngine.ReformException('There is no stored blueprint named ' + name);
      }
      if (String.isBlank(stored.Structure__c)) {
        throw new ReformEngine.ReformException('The blueprint ' + stored.Api_Name__c + ' has no structure');
      }
      return stored.Structure__c;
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
