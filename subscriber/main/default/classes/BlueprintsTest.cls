/**
 * The guard for this org's Reform blueprints. A blueprint is metadata, so nothing checks it when it
 * is deployed; this test does, in every deployment that runs the org's tests. A blueprint whose
 * object, fields, rules or columns do not resolve, or a structure that names a blueprint that is not
 * there, fails it with the reason. Where Unify is installed it reads unif.ReformBlueprints.problems().
 */
@IsTest
private class BlueprintsTest {
  @IsTest
  static void everyBlueprintResolves() {
    Assert.areEqual(new Map<String, List<String>>(), ReformBlueprints.problems());
  }
}
