/**
 * An invocable action that always refuses, in words of its own: what an org's action does for a
 * record that is not in a state to act on. The flow Refusing_Action calls it, as an org's flow calls
 * the org's Apex for a button in a navigator, and RefusingActionTest holds what the person is then
 * told.
 */
public with sharing class RefusingAction {
  public static final String MESSAGE = 'This record is not ready for that.';

  public class RefusedException extends Exception {
  }

  public class Request {
    @InvocableVariable(label='Record Id' required=true)
    public Id recordId;
  }

  @InvocableMethod(label='Refuse' description='Always refuses, with a message of its own.')
  public static void refuse(List<Request> requests) {
    throw new RefusedException(MESSAGE);
  }
}
