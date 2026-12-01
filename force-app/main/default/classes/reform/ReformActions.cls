/**
 * Actions on a record in a navigator: a button that runs an invocable action, an Apex
 * @InvocableMethod or a flow, for the record a person is at. An action is written on a node of a
 * stored structure:
 *
 *   "account": { "blueprint": "accounts", "actions": [
 *     { "label": "Submit", "type": "flow", "name": "Submit_Account", "recordInput": "recordId",
 *       "inputs": { "reason": "From Explore" }, "confirm": "Send this account to the custodian?" },
 *     { "label": "Copy", "type": "apex", "namespace": "unif", "name": "CloneAction",
 *       "inputs": { "plan": "Firm" }, "openOutput": "copyId" } ] }
 *
 * - `type` is apex or flow, `name` the class or flow's API name, and `namespace` its package's as
 *   the org sees it: unif for Unify's own CloneAction, none for the org's own.
 * - Installed, this code runs Unify's own actions and the org's own flows, but not the org's own
 *   Apex: Salesforce does not find that from a package's code, so it is refused, and an org calls
 *   its Apex from a flow and names the flow (README, Actions on a record).
 * - `recordInput` is the input that takes the record's Id (recordId when left out), and `inputs`
 *   are fixed values for the others. The Id goes as text: a flow's text input refuses an Id, and
 *   an Apex Id input takes text.
 * - `openOutput` names an output that holds a record's Id, which the navigator then moves to (the
 *   copy a clone made).
 * - `confirm` is a question the person answers before it runs.
 * - `showWhen` is the navigator's: a filter over the node's records, and the button is drawn only
 *   on a record that meets it. It is not checked here. A flow can be run from other places than
 *   this button, so the action itself refuses a record it should not act on.
 *
 * Only an action written in a stored structure runs: the page names the structure, the node and
 * the action's label, and the rest is read here, so a page cannot ask for anything else. It runs as
 * the person, for a record they can read, with what their own access allows (a flow by its own
 * settings).
 *
 * What an action refuses with is told in its own words: see plain().
 */
public with sharing class ReformActions {
  private static final Set<String> TYPES = new Set<String>{ 'apex', 'flow' };

  // What Salesforce reports when an Apex action throws, run on its own or from a flow: this
  // sentence, the exception's type, then its message (and from a flow, a line break after it).
  private static final Pattern APEX_ERROR = Pattern.compile('(?s)^An Apex error occurred: ((?:\\w+\\.)*\\w*Exception): (.+)$');

  // This code's own namespace: unif in the package, blank where Unify is source.
  @TestVisible
  private static final String OWN_NAMESPACE = ReformActions.class.getName().contains('.') ? ReformActions.class.getName().substringBefore('.') : '';

  /** What became of an action: whether it succeeded, what to tell the person, a record to open. */
  public class Outcome {
    @AuraEnabled
    public Boolean succeeded;
    @AuraEnabled
    public String message;
    @AuraEnabled
    public Id openId;
  }

  /** Runs the action with this label on the node of the stored structure, for one record. */
  public static Outcome run(String structureName, String nodeAlias, String label, Id recordId) {
    if (!ReformLens.readable(recordId)) {
      throw new ReformEngine.ReformException('That record does not exist, or you cannot see it');
    }
    Map<String, Object> action = actionIn(ReformApi.structure(structureName), structureName, nodeAlias, label);
    String type = String.valueOf(action.get('type')).toLowerCase();
    String name = String.valueOf(action.get('name'));
    String namespace = String.isBlank((String) action.get('namespace')) ? '' : (String) action.get('namespace');
    if (type == 'apex' && namespace == '' && OWN_NAMESPACE != '') {
      throw new ReformEngine.ReformException(
        'The action ' + label + ' has no namespace, so it names this org\'s own Apex, which installed Unify cannot run: call it from a flow and name the flow, or for Unify\'s own action add "namespace": "' + OWN_NAMESPACE + '"'
      );
    }
    // Code finds an action of its own namespace by the bare name only (under the namespace it is
    // not found), another package's by its namespace, and the org's own by an empty one.
    Invocable.Action invocable = namespace == OWN_NAMESPACE
      ? Invocable.Action.createCustomAction(type, name)
      : Invocable.Action.createCustomAction(type, namespace, name);
    Map<String, Object> inputs = action.get('inputs') instanceof Map<String, Object> ? (Map<String, Object>) action.get('inputs') : new Map<String, Object>();
    for (String input : inputs.keySet()) {
      invocable.setInvocationParameter(input, inputs.get(input));
    }
    String recordInput = String.isBlank((String) action.get('recordInput')) ? 'recordId' : (String) action.get('recordInput');
    invocable.setInvocationParameter(recordInput, String.valueOf(recordId));

    Invocable.Action.Result result = invocable.invoke()[0];
    Outcome outcome = new Outcome();
    outcome.succeeded = result.isSuccess();
    if (outcome.succeeded) {
      outcome.message = label + ': done';
      outcome.openId = idIn(result.getOutputParameters(), (String) action.get('openOutput'));
    } else {
      List<String> messages = new List<String>();
      for (Invocable.Action.Error error : result.getErrors()) {
        messages.add(plain(error.getMessage()));
      }
      outcome.message = label + ' failed: ' + String.join(messages, '; ');
    }
    return outcome;
  }

  /**
   * An action's error as the person should read it. An Apex action refuses by throwing, and
   * Salesforce reports "An Apex error occurred: Some.RefusedException: the message", from a flow
   * that called the Apex too: the message is what the org wrote for the person, so that is what is
   * kept. A System exception keeps its type, which says more than its message does. Anything in
   * another shape is left as it came, without the space at its ends.
   */
  @TestVisible
  private static String plain(String message) {
    String told = message?.trim();
    Matcher wrapped = told == null ? null : APEX_ERROR.matcher(told);
    if (wrapped == null || !wrapped.matches()) {
      return told;
    }
    return wrapped.group(1).startsWith('System.') ? wrapped.group(1) + ': ' + wrapped.group(2) : wrapped.group(2);
  }

  // The action as the structure writes it, checked enough to run.
  private static Map<String, Object> actionIn(String written, String structureName, String nodeAlias, String label) {
    Object parsed = JSON.deserializeUntyped(written);
    Map<String, Object> nodes = parsed instanceof Map<String, Object> && ((Map<String, Object>) parsed).get('nodes') instanceof Map<String, Object>
      ? (Map<String, Object>) ((Map<String, Object>) parsed).get('nodes')
      : new Map<String, Object>();
    Object node = nodes.get(nodeAlias);
    List<Object> actions = node instanceof Map<String, Object> && ((Map<String, Object>) node).get('actions') instanceof List<Object>
      ? (List<Object>) ((Map<String, Object>) node).get('actions')
      : new List<Object>();
    for (Object entry : actions) {
      if (entry instanceof Map<String, Object> && ((Map<String, Object>) entry).get('label') == label) {
        Map<String, Object> action = (Map<String, Object>) entry;
        if (!TYPES.contains(String.valueOf(action.get('type')).toLowerCase()) || String.isBlank((String) action.get('name'))) {
          throw new ReformEngine.ReformException('The action ' + label + ' needs a type (apex or flow) and a name');
        }
        return action;
      }
    }
    throw new ReformEngine.ReformException('There is no action ' + label + ' on ' + nodeAlias + ' in the structure ' + structureName);
  }

  private static Id idIn(Map<String, Object> outputs, String output) {
    if (String.isBlank(output) || outputs == null || !(outputs.get(output) instanceof Id || outputs.get(output) instanceof String)) {
      return null;
    }
    try {
      return Id.valueOf(String.valueOf(outputs.get(output)));
    } catch (StringException notAnId) {
      return null;
    }
  }
}
