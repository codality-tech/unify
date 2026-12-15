/** Stored blueprints (Blueprint__mdt), with every field a definition is read from. */
global class ReformBlueprintQuery extends inj.BaseQuery {
  global ReformBlueprintQuery() {
    super();
  }

  global override Set<SObjectField> getDefaultFields() {
    return new Set<SObjectField>{
      Blueprint__mdt.Id,
      Blueprint__mdt.DeveloperName,
      Blueprint__mdt.NamespacePrefix,
      Blueprint__mdt.MasterLabel,
      Blueprint__mdt.Sobject_Name__c,
      Blueprint__mdt.Label__c,
      Blueprint__mdt.Label_Plural__c,
      Blueprint__mdt.Naming_Field__c,
      Blueprint__mdt.Icon_Name__c,
      Blueprint__mdt.Record_Type_Developer_Name__c,
      Blueprint__mdt.Elements__c,
      Blueprint__mdt.Columns__c,
      Blueprint__mdt.Structure__c
    };
  }

  /** Only the blueprints with these names. */
  public ReformBlueprintQuery named(Set<String> apiNames) {
    addCondition(Unify.s.iin(Blueprint__mdt.DeveloperName, apiNames));
    return this;
  }
}
