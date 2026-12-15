/** Stored blueprints (Reform_Blueprint__mdt), with every field a definition is read from. */
global class ReformBlueprintQuery extends inj.BaseQuery {
  global ReformBlueprintQuery() {
    super();
  }

  global override Set<SObjectField> getDefaultFields() {
    return new Set<SObjectField>{
      Reform_Blueprint__mdt.Id,
      Reform_Blueprint__mdt.DeveloperName,
      Reform_Blueprint__mdt.NamespacePrefix,
      Reform_Blueprint__mdt.MasterLabel,
      Reform_Blueprint__mdt.Sobject_Name__c,
      Reform_Blueprint__mdt.Label__c,
      Reform_Blueprint__mdt.Label_Plural__c,
      Reform_Blueprint__mdt.Naming_Field__c,
      Reform_Blueprint__mdt.Icon_Name__c,
      Reform_Blueprint__mdt.Record_Type_Developer_Name__c,
      Reform_Blueprint__mdt.Elements__c,
      Reform_Blueprint__mdt.Columns__c,
      Reform_Blueprint__mdt.Structure__c
    };
  }

  /** Only the blueprints with these names. */
  public ReformBlueprintQuery named(Set<String> apiNames) {
    addCondition(Unify.s.iin(Reform_Blueprint__mdt.DeveloperName, apiNames));
    return this;
  }
}
