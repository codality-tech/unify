/**
 * The access lens: what another user can do with the records a person is looking at. A navigator
 * shows it beside each row once someone chooses a user to see the page as, which is how a sharing
 * design is checked on real records: does the advisor of one firm see this household, can the
 * trust team edit it, can anyone see it who should not.
 *
 * Only a holder of the custom permission Reform_Access_Lens may ask (the Reform_Access_Lens
 * permission set grants it), and only about records they can read themselves, so the lens never
 * tells anyone more than they could see. The platform answers for active users only: for an
 * inactive one, and for a record it will not answer about (a share row, say), nothing comes back,
 * and the record is left out rather than reported as unseen.
 */
public with sharing class ReformLens {
  public class LensException extends Exception {
  }

  public static final String PERMISSION = 'Reform_Access_Lens';
  // The platform answers for at most this many records a query.
  private static final Integer MOST_A_QUERY = 200;

  /** Whether the running user holds the lens permission. */
  public static Boolean allowed() {
    if (FeatureManagement.checkPermission(PERMISSION)) {
      return true;
    }
    // Inside a namespace the permission may only be found by its full name.
    String prefix = ReformLens.class.getName().substringBefore('.');
    return prefix != ReformLens.class.getName() && FeatureManagement.checkPermission(prefix + '__' + PERMISSION);
  }

  /**
   * What the user can do with each record: None, Read, Edit, Delete, Transfer or All. A record the
   * running user cannot read, or that the platform gives no answer for, is not in the map.
   */
  public static Map<Id, String> access(Id userId, List<Id> recordIds) {
    if (!allowed()) {
      throw new LensException('Seeing another user\'s access needs the Reform Access Lens permission');
    }
    Map<Id, String> levels = new Map<Id, String>();
    if (userId == null || recordIds == null || recordIds.isEmpty()) {
      return levels;
    }
    for (List<Id> portion : portionsByType(recordIds)) {
      Map<Id, String> mine = levelsOf(UserInfo.getUserId(), portion);
      List<Id> readable = new List<Id>();
      for (Id recordId : portion) {
        String level = mine.get(recordId);
        if (level != null && level != 'None') {
          readable.add(recordId);
        }
      }
      levels.putAll(levelsOf(userId, readable));
    }
    return levels;
  }

  /** Whether the running user can read the record, as the platform answers it. */
  public static Boolean readable(Id recordId) {
    if (recordId == null) {
      return false;
    }
    String level = levelsOf(UserInfo.getUserId(), new List<Id>{ recordId }).get(recordId);
    return level != null && level != 'None';
  }

  // The platform's answer for one user, or nothing for records of a kind it will not answer about.
  private static Map<Id, String> levelsOf(Id userId, List<Id> recordIds) {
    Map<Id, String> levels = new Map<Id, String>();
    if (recordIds.isEmpty()) {
      return levels;
    }
    try {
      // Inline: the framework always selects Id (Injectify 0.4.0), and UserRecordAccess takes only
      // RecordId, MaxAccessLevel and its Has*Access fields.
      // code-analyzer-suppress(pmd:InjectifyInlineQuery)
      for (UserRecordAccess answer : [
        SELECT RecordId, HasReadAccess, HasEditAccess, HasDeleteAccess, HasTransferAccess, HasAllAccess
        FROM UserRecordAccess
        WHERE UserId = :userId AND RecordId IN :recordIds
      ]) {
        levels.put(answer.RecordId, levelOf(answer));
      }
      // code-analyzer-unsuppress(pmd:InjectifyInlineQuery)
    } catch (QueryException unanswerable) {
      // A kind of record the platform does not answer for: left out, not reported as unseen.
      return new Map<Id, String>();
    }
    return levels;
  }

  /**
   * The highest level the platform's answers reach without a gap: Read, then Edit, Delete, Transfer
   * and All, each only on top of the one before. Not MaxAccessLevel, and not HasAllAccess by itself:
   * for a branch unit (Financial Services Cloud, seen at API 68) the platform answers All to both for
   * a record the user cannot read, while HasReadAccess and HasEditAccess are right.
   */
  @TestVisible
  private static String levelOf(UserRecordAccess answer) {
    if (answer.HasReadAccess != true) {
      return 'None';
    }
    if (answer.HasEditAccess != true) {
      return 'Read';
    }
    if (answer.HasDeleteAccess != true) {
      return 'Edit';
    }
    if (answer.HasTransferAccess != true) {
      return 'Delete';
    }
    return answer.HasAllAccess == true ? 'All' : 'Transfer';
  }

  // Records of one kind together, at most MOST_A_QUERY at a time, so one kind the platform will not
  // answer about does not take the others with it.
  private static List<List<Id>> portionsByType(List<Id> recordIds) {
    Map<SObjectType, List<Id>> byType = new Map<SObjectType, List<Id>>();
    for (Id recordId : new Set<Id>(recordIds)) {
      if (recordId == null) {
        continue;
      }
      SObjectType kind = recordId.getSObjectType();
      if (!byType.containsKey(kind)) {
        byType.put(kind, new List<Id>());
      }
      byType.get(kind).add(recordId);
    }
    List<List<Id>> portions = new List<List<Id>>();
    for (List<Id> ofKind : byType.values()) {
      List<Id> portion = new List<Id>();
      for (Id recordId : ofKind) {
        portion.add(recordId);
        if (portion.size() == MOST_A_QUERY) {
          portions.add(portion);
          portion = new List<Id>();
        }
      }
      if (!portion.isEmpty()) {
        portions.add(portion);
      }
    }
    return portions;
  }
}
