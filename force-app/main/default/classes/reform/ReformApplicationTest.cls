/**
 * An interview declared in a stored structure (ReformApplication): several records entered on one
 * screen and saved together. These tests use Account, Contact and Case, as ReformCreateTest does: a
 * company, its people and its tickets.
 */
@IsTest
private class ReformApplicationTest {
  private static final String STRUCTURE = 'app_structure';

  private static void store(String apiName, String objectName, List<Object> elements) {
    ReformBlueprints.use(
      new List<Blueprint__mdt>{
        new Blueprint__mdt(MasterLabel = apiName, DeveloperName = apiName, Sobject_Name__c = objectName, Elements__c = JSON.serialize(elements))
      }
    );
  }

  private static Map<String, Object> field(String name, Map<String, Object> more) {
    Map<String, Object> spec = new Map<String, Object>{ 'name' => name };
    spec.putAll(more ?? new Map<String, Object>());
    return new Map<String, Object>{ 'field' => spec };
  }

  private static Map<String, Object> field(String name) {
    return field(name, null);
  }

  private static final Map<String, Object> REQUIRED = new Map<String, Object>{ 'required' => true };

  // A company, its people and its tickets; and a ticket whose company is made as a contact of an
  // account that already exists ("fill"), so a later step can choose that contact through it.
  private static void storeBlueprints(Id usualAccountId) {
    store('app_company', 'Account', new List<Object>{ field('Name', REQUIRED), field('ParentId') });
    store('app_person', 'Contact', new List<Object>{ field('LastName', REQUIRED), field('Email') });
    store(
      'app_ticket',
      'Case',
      new List<Object>{
        field('Subject', REQUIRED),
        field('ContactId', new Map<String, Object>{ 'required' => true, 'create' => new Map<String, Object>{ 'blueprint' => 'app_person' } })
      }
    );
    store('app_followup', 'Case', new List<Object>{ field('Subject', REQUIRED), field('ContactId') });
    store(
      'app_contact_at',
      'Contact',
      new List<Object>{ field('LastName', REQUIRED), field('AccountId', new Map<String, Object>{ 'fixedValue' => usualAccountId }) }
    );
    store(
      'app_ticket_making',
      'Case',
      new List<Object>{
        field('Subject', REQUIRED),
        field('AccountId', new Map<String, Object>{ 'create' => new Map<String, Object>{ 'blueprint' => 'app_contact_at', 'fill' => 'AccountId' } })
      }
    );
  }

  private static Map<String, Object> structure() {
    return new Map<String, Object>{
      'start' => 'company',
      'nodes' => new Map<String, Object>{
        'company' => new Map<String, Object>{ 'blueprint' => 'app_company' },
        'person' => new Map<String, Object>{ 'blueprint' => 'app_person' },
        'ticket' => new Map<String, Object>{ 'blueprint' => 'app_ticket' },
        'making' => new Map<String, Object>{ 'blueprint' => 'app_ticket_making' },
        'followup' => new Map<String, Object>{ 'blueprint' => 'app_followup' }
      },
      'edges' => new List<Object>{
        new Map<String, Object>{ 'parent' => 'company', 'child' => 'company', 'field' => 'ParentId', 'application' => 'onboard' },
        new Map<String, Object>{ 'parent' => 'company', 'child' => 'person', 'field' => 'AccountId' }
      },
      'applications' => new Map<String, Object>{
        'onboard' => new Map<String, Object>{
          'label' => 'Onboard a company',
          'start' => 'company',
          'steps' => new List<Object>{
            new Map<String, Object>{ 'node' => 'person', 'under' => 'company', 'field' => 'AccountId', 'label' => 'People', 'least' => 1 },
            new Map<String, Object>{ 'node' => 'ticket', 'under' => 'company', 'field' => 'AccountId', 'choose' => new Map<String, Object>{ 'ContactId' => 'person' } }
          }
        },
        'escalate' => new Map<String, Object>{
          'start' => 'making',
          'steps' => new List<Object>{
            new Map<String, Object>{
              'node' => 'followup',
              'under' => 'making',
              'field' => 'ParentId',
              'choose' => new Map<String, Object>{ 'ContactId' => 'making.AccountId' }
            }
          }
        }
      }
    };
  }

  private static void storeStructure(Map<String, Object> written) {
    ReformBlueprints.use(
      new List<Blueprint__mdt>{
        new Blueprint__mdt(MasterLabel = STRUCTURE, DeveloperName = STRUCTURE, Sobject_Name__c = 'Account', Structure__c = JSON.serialize(written))
      }
    );
  }

  private static void storeAll() {
    Account usual = new Account(Name = 'Usual Suspects');
    insert usual;
    storeBlueprints(usual.Id);
    storeStructure(structure());
  }

  private static Map<String, Object> record(String key, String step, String parent, Map<String, Object> values) {
    return new Map<String, Object>{ 'key' => key, 'step' => step, 'parent' => parent, 'values' => values };
  }

  private static Map<String, Object> chosen(String key) {
    return new Map<String, Object>{ 'chosen' => key };
  }

  private static String entered(List<Object> records) {
    return JSON.serialize(new Map<String, Object>{ 'records' => records });
  }

  // A company with people, and a ticket for each person.
  private static List<Object> company(Integer people) {
    List<Object> records = new List<Object>{ record('c', 'company', null, new Map<String, Object>{ 'Name' => 'Analytical Engines' }) };
    for (Integer at = 1; at <= people; at++) {
      records.add(record('p' + at, 'person', 'c', new Map<String, Object>{ 'LastName' => 'Person ' + at }));
      records.add(record('t' + at, 'ticket', 'c', new Map<String, Object>{ 'Subject' => 'Ticket ' + at, 'ContactId' => chosen('p' + at) }));
    }
    return records;
  }

  @IsTest
  static void theStartAndItsStepsAreSavedTogether() {
    storeAll();

    ReformApplication.Outcome outcome = ReformApplication.save(STRUCTURE, 'onboard', entered(company(2)));

    Assert.isTrue(outcome.saved, JSON.serialize(outcome.refused));
    Assert.isTrue(outcome.refused.isEmpty());
    Account made = [SELECT Name, (SELECT LastName FROM Contacts ORDER BY LastName), (SELECT Subject, ContactId, Contact.LastName FROM Cases ORDER BY Subject) FROM Account WHERE Id = :outcome.startId];
    Assert.areEqual('Analytical Engines', made.Name);
    Assert.areEqual(2, made.Contacts.size(), 'each person is filed under the company');
    Assert.areEqual(2, made.Cases.size(), 'each ticket is filed under the company');
    Assert.areEqual('Person 1', made.Cases[0].Contact.LastName, 'a ticket holds the person chosen for it');
    Assert.areEqual('Person 2', made.Cases[1].Contact.LastName);
  }

  @IsTest
  static void theStartIsFiledUnderThePlace() {
    storeAll();
    Account parent = new Account(Name = 'Holding');
    insert parent;
    Map<String, Object> sent = new Map<String, Object>{
      'parameters' => new List<Object>{ new Map<String, Object>{ 'name' => 'ParentId', 'fixedValue' => parent.Id } },
      'records' => company(1)
    };

    ReformApplication.Outcome outcome = ReformApplication.save(STRUCTURE, 'onboard', JSON.serialize(sent));

    Assert.isTrue(outcome.saved, JSON.serialize(outcome.refused));
    Assert.areEqual(parent.Id, [SELECT ParentId FROM Account WHERE Id = :outcome.startId].ParentId, 'the start is under the record the list is at');
  }

  @IsTest
  static void aRecordMadeAtALookupIsChosenAsMadeWhenItsObjectFits() {
    storeAll();
    List<Object> records = new List<Object>{
      record(
        'm',
        'making',
        null,
        new Map<String, Object>{
          'Subject' => 'Broken',
          'AccountId' => new Map<String, Object>{ 'create' => new Map<String, Object>{ 'LastName' => 'Babbage' } }
        }
      ),
      record('f', 'followup', 'm', new Map<String, Object>{ 'Subject' => 'Still broken', 'ContactId' => chosen('m') })
    };

    ReformApplication.Outcome outcome = ReformApplication.save(STRUCTURE, 'escalate', entered(records));

    Assert.isTrue(outcome.saved, JSON.serialize(outcome.refused));
    Case first = [SELECT AccountId, Account.Name FROM Case WHERE Id = :outcome.startId];
    Assert.areEqual('Usual Suspects', first.Account.Name, 'the lookup took the made contact\'s account (fill)');
    Case followup = [SELECT ParentId, Contact.LastName FROM Case WHERE ParentId = :outcome.startId];
    Assert.areEqual('Babbage', followup.Contact.LastName, 'a contact lookup chose the contact made, since the account it holds does not fit');
  }

  @IsTest
  static void aRecordPickedAtALookupIsFoundByTheMadeObjectsFill() {
    storeAll();
    Account picked = new Account(Name = 'Difference Engines');
    insert picked;
    Contact only = new Contact(LastName = 'Lovelace', AccountId = picked.Id);
    insert only;
    List<Object> records = new List<Object>{
      record('m', 'making', null, new Map<String, Object>{ 'Subject' => 'Broken', 'AccountId' => picked.Id }),
      record('f', 'followup', 'm', new Map<String, Object>{ 'Subject' => 'Still broken', 'ContactId' => chosen('m') })
    };

    ReformApplication.Outcome outcome = ReformApplication.save(STRUCTURE, 'escalate', entered(records));

    Assert.isTrue(outcome.saved, JSON.serialize(outcome.refused));
    Case followup = [SELECT ContactId FROM Case WHERE ParentId = :outcome.startId];
    Assert.areEqual(only.Id, followup.ContactId, 'the contact whose account was picked, found by the made object\'s fill');
  }

  @IsTest
  static void aPickedRecordWithNoSingleMatchIsRefused() {
    storeAll();
    Account picked = new Account(Name = 'Difference Engines');
    insert picked;
    insert new List<Contact>{ new Contact(LastName = 'Lovelace', AccountId = picked.Id), new Contact(LastName = 'Byron', AccountId = picked.Id) };
    List<Object> records = new List<Object>{
      record('m', 'making', null, new Map<String, Object>{ 'Subject' => 'Broken', 'AccountId' => picked.Id }),
      record('f', 'followup', 'm', new Map<String, Object>{ 'Subject' => 'Still broken', 'ContactId' => chosen('m') })
    };

    ReformApplication.Outcome outcome = ReformApplication.save(STRUCTURE, 'escalate', entered(records));

    Assert.isFalse(outcome.saved);
    Assert.isTrue(outcome.refused.get('f').contains('is not one Contact can hold'), outcome.refused.get('f'));
    Assert.areEqual(0, [SELECT COUNT() FROM Case], 'the start was taken back with the refused step');
  }

  @IsTest
  static void aChosenLookupAlsoTakesARecordMadeOrPickedThere() {
    storeAll();
    Contact elsewhere = new Contact(LastName = 'Somerville');
    insert elsewhere;
    List<Object> records = company(1);
    records.add(
      record('t2', 'ticket', 'c', new Map<String, Object>{
        'Subject' => 'For someone new',
        'ContactId' => new Map<String, Object>{ 'create' => new Map<String, Object>{ 'LastName' => 'Byron' } }
      })
    );
    records.add(record('t3', 'ticket', 'c', new Map<String, Object>{ 'Subject' => 'For someone known', 'ContactId' => elsewhere.Id }));

    ReformApplication.Outcome outcome = ReformApplication.save(STRUCTURE, 'onboard', entered(records));

    Assert.isTrue(outcome.saved, JSON.serialize(outcome.refused));
    Map<String, String> contactOf = new Map<String, String>();
    for (Case ticket : [SELECT Subject, Contact.LastName FROM Case WHERE AccountId = :outcome.startId]) {
      contactOf.put(ticket.Subject, ticket.Contact.LastName);
    }
    Assert.areEqual('Person 1', contactOf.get('Ticket 1'), 'chosen among the people entered');
    Assert.areEqual('Byron', contactOf.get('For someone new'), 'made at the lookup, as a form makes it');
    Assert.areEqual('Somerville', contactOf.get('For someone known'), 'picked at the lookup');
  }

  @IsTest
  static void aRequiredChoiceLeftEmptyIsRefusedOnItsRecord() {
    storeAll();
    List<Object> records = company(1);
    records.add(record('t2', 'ticket', 'c', new Map<String, Object>{ 'Subject' => 'For nobody' }));

    ReformApplication.Outcome outcome = ReformApplication.save(STRUCTURE, 'onboard', entered(records));

    Assert.isFalse(outcome.saved);
    Assert.areEqual(new Set<String>{ 't2' }, outcome.refused.keySet(), JSON.serialize(outcome.refused));
    Assert.isTrue(outcome.refused.get('t2').startsWith('Required'), outcome.refused.get('t2'));
    Assert.areEqual(0, [SELECT COUNT() FROM Account WHERE Name = 'Analytical Engines']);
  }

  @IsTest
  static void aRefusedRecordIsToldAndNothingIsKept() {
    storeAll();
    List<Object> records = company(2);
    // The second person has no last name: refused by the form's check, before anything of that step is written.
    ((Map<String, Object>) ((Map<String, Object>) records[3]).get('values')).remove('LastName');

    ReformApplication.Outcome outcome = ReformApplication.save(STRUCTURE, 'onboard', entered(records));

    Assert.isFalse(outcome.saved);
    Assert.areEqual(new Set<String>{ 'p2' }, outcome.refused.keySet(), 'only the record at fault is refused');
    Assert.isTrue(outcome.refused.get('p2').contains('Last Name'), outcome.refused.get('p2'));
    Assert.isNull(outcome.startId);
    Assert.areEqual(0, [SELECT COUNT() FROM Account WHERE Name = 'Analytical Engines'], 'the company saved before the refusal is taken back');
  }

  @IsTest
  static void whatThePlatformRefusesIsToldForEachRecord() {
    storeAll();
    List<Object> records = company(3);
    ((Map<String, Object>) ((Map<String, Object>) records[1]).get('values')).put('Email', 'not an address');
    ((Map<String, Object>) ((Map<String, Object>) records[5]).get('values')).put('Email', 'nor this');

    ReformApplication.Outcome outcome = ReformApplication.save(STRUCTURE, 'onboard', entered(records));

    Assert.isFalse(outcome.saved);
    Assert.areEqual(new Set<String>{ 'p1', 'p3' }, outcome.refused.keySet(), 'every refused record of the step is told, not only the first');
    Assert.areEqual(0, [SELECT COUNT() FROM Contact], 'the person the platform took is taken back too');
    Assert.areEqual(0, [SELECT COUNT() FROM Account WHERE Name = 'Analytical Engines']);
  }

  @IsTest
  static void tooFewRecordsUnderARecordAreRefusedBeforeAnythingIsWritten() {
    storeAll();

    ReformApplication.Outcome outcome = ReformApplication.save(STRUCTURE, 'onboard', entered(company(0)));

    Assert.isFalse(outcome.saved);
    Assert.areEqual('People: add at least 1', outcome.refused.get('c'), 'told on the record the people are under');
    Assert.areEqual(0, [SELECT COUNT() FROM Account WHERE Name = 'Analytical Engines']);
  }

  @IsTest
  static void aStepCostsTheSameForOneRecordAsForSeveral() {
    storeAll();
    // Once first, so what is read once a transaction is not counted against the first measure.
    ReformApplication.save(STRUCTURE, 'onboard', entered(company(1)));

    Integer queries = Limits.getQueries();
    Integer saves = Limits.getDmlStatements();
    ReformApplication.save(STRUCTURE, 'onboard', entered(company(1)));
    Integer queriesForOne = Limits.getQueries() - queries;
    Integer savesForOne = Limits.getDmlStatements() - saves;

    queries = Limits.getQueries();
    saves = Limits.getDmlStatements();
    ReformApplication.Outcome three = ReformApplication.save(STRUCTURE, 'onboard', entered(company(3)));
    Integer queriesForThree = Limits.getQueries() - queries;
    Integer savesForThree = Limits.getDmlStatements() - saves;

    Assert.isTrue(three.saved, JSON.serialize(three.refused));
    Assert.areEqual(queriesForOne, queriesForThree, 'queries grow with the steps, not with the records');
    Assert.areEqual(savesForOne, savesForThree, 'one insert a step, however many records it holds');
    // A savepoint counts as a statement.
    Assert.areEqual(4, savesForThree, 'the savepoint, then the company, its people and its tickets');
  }

  @IsTest
  static void recordsThatDoNotFitTheDeclarationAreRefusedWhole() {
    storeAll();
    List<String> told = new List<String>();
    List<List<Object>> sent = new List<List<Object>>{
      // A ticket under a person, where tickets are under the company.
      new List<Object>{
        record('c', 'company', null, new Map<String, Object>{ 'Name' => 'A' }),
        record('p', 'person', 'c', new Map<String, Object>{ 'LastName' => 'B' }),
        record('t', 'ticket', 'p', new Map<String, Object>{ 'Subject' => 'C' })
      },
      // A step the application does not have.
      new List<Object>{ record('c', 'company', null, new Map<String, Object>{ 'Name' => 'A' }), record('x', 'followup', 'c', new Map<String, Object>()) },
      // A ticket that chooses the company as its person.
      new List<Object>{
        record('c', 'company', null, new Map<String, Object>{ 'Name' => 'A' }),
        record('t', 'ticket', 'c', new Map<String, Object>{ 'Subject' => 'C', 'ContactId' => chosen('c') })
      },
      // Two starts.
      new List<Object>{ record('c', 'company', null, new Map<String, Object>{ 'Name' => 'A' }), record('d', 'company', null, new Map<String, Object>{ 'Name' => 'B' }) }
    };
    for (List<Object> records : sent) {
      try {
        ReformApplication.save(STRUCTURE, 'onboard', entered(records));
        Assert.fail('Saved what does not fit: ' + JSON.serialize(records));
      } catch (ReformEngine.ReformException refused) {
        told.add(refused.getMessage());
      }
    }

    Assert.areEqual('A record of ticket must be under a record of company', told[0]);
    Assert.areEqual('The application onboard has no step followup', told[1]);
    Assert.areEqual('Contact ID at ticket must be a record of person', told[2]);
    Assert.areEqual('An interview has one start record, under nothing', told[3]);
    Assert.areEqual(0, [SELECT COUNT() FROM Account WHERE Name = 'A']);
  }

  @IsTest
  static void theScreenIsToldInPlainWords() {
    storeAll();

    ReformApplication.Outcome outcome = ReformApi.saveApplication(STRUCTURE, 'onboard', entered(company(1)));
    Assert.isTrue(outcome.saved, JSON.serialize(outcome.refused));
    try {
      ReformApi.saveApplication(STRUCTURE, 'nothing', entered(company(1)));
      Assert.fail('Saved an application that is not declared');
    } catch (AuraHandledException refused) {
      Assert.areEqual('The application nothing cannot be used: There is no application nothing', refused.getMessage());
    }
    try {
      ReformApi.saveApplication('no_structure', 'onboard', entered(company(1)));
      Assert.fail('Saved from a structure that is not stored');
    } catch (AuraHandledException refused) {
      Assert.areEqual('There is no stored structure named no_structure', refused.getMessage());
    }
  }

  @IsTest
  static void aGoodDeclarationHasNoProblems() {
    storeAll();

    Assert.areEqual(new List<String>(), ReformApplication.problemsIn(structure()));
    Assert.areEqual(new Map<String, List<String>>(), ReformBlueprints.problems(), 'the guard an org runs finds nothing');
  }

  @IsTest
  static void mistakesInADeclarationAreEachToldWhereTheyAre() {
    storeBlueprints(null);
    Map<String, Object> written = structure();
    Map<String, Object> applications = (Map<String, Object>) written.get('applications');
    applications.put(
      'wrong',
      new Map<String, Object>{
        'start' => 'company',
        'steps' => new List<Object>{
          // under a step declared after it
          new Map<String, Object>{ 'node' => 'ticket', 'under' => 'person', 'field' => 'AccountId' },
          new Map<String, Object>{ 'node' => 'person', 'under' => 'company', 'field' => 'AccountId', 'least' => -1 },
          // the field points at an Account, and it is under a person (a Contact)
          new Map<String, Object>{ 'node' => 'followup', 'under' => 'person', 'field' => 'AccountId' },
          // a second step of the same node, with no name of its own
          new Map<String, Object>{ 'node' => 'person', 'under' => 'company' },
          // chooses from a lookup that is not there, and a lookup that takes no person
          new Map<String, Object>{
            'node' => 'making',
            'name' => 'other',
            'under' => 'company',
            'choose' => new Map<String, Object>{ 'ContactId' => 'person.Nothing', 'AccountId' => 'person' }
          },
          new Map<String, Object>{ 'node' => 'nowhere', 'under' => 'company' }
        }
      }
    );
    applications.put('lost', new Map<String, Object>{ 'start' => 'nowhere' });
    ((List<Object>) written.get('edges')).add(new Map<String, Object>{ 'parent' => 'company', 'child' => 'person', 'field' => 'AccountId', 'application' => 'onboard' });
    ((List<Object>) written.get('edges')).add(new Map<String, Object>{ 'parent' => 'company', 'child' => 'person', 'field' => 'AccountId', 'application' => 'missing' });

    String told = String.join(ReformApplication.problemsIn(written), '\n');

    for (
      String expected : new List<String>{
        'Application wrong, step 1 (ticket), under: person is not a step declared before this one',
        'Application wrong, step 2 (person): least must be a whole number, 0 or more',
        'Application wrong, step 3 (followup): AccountId does not point at a Contact, which person holds',
        'Application wrong, step 4 (person): another step is called person already; give this one a name',
        'Application wrong, step 5 (other), choose ContactId: Contact has no lookup Nothing',
        'Application wrong, step 5 (other), choose: AccountId does not point at a Contact, which person holds',
        'Application wrong, step 6: node must name a node, and nowhere is not one',
        'Application lost: start must name a node, and nowhere is not one',
        'Edge 3 offers the application onboard, which starts at company, not at the edge\'s child person',
        'Edge 4 offers the application missing, and there is none by that name'
      }
    ) {
      Assert.isTrue(told.contains(expected), 'Missing: ' + expected + '\nTold:\n' + told);
    }
  }

  // The structure with one more edge: a company's tickets, whose rows open the ticket's person, offering this.
  private static List<String> toldOf(Object opens, Object application) {
    Map<String, Object> written = structure();
    ((Map<String, Object>) written.get('applications')).put('meet', new Map<String, Object>{ 'start' => 'person' });
    ((List<Object>) written.get('edges'))
      .add(new Map<String, Object>{ 'parent' => 'company', 'child' => 'ticket', 'field' => 'AccountId', 'opens' => opens, 'application' => application });
    return ReformApplication.problemsIn(written);
  }

  private static Map<String, Object> meeting(Object fill) {
    return new Map<String, Object>{ 'name' => 'meet', 'fill' => fill };
  }

  @IsTest
  static void anEdgeCanOfferAnInterviewThatStartsAtWhatItsRowsOpen() {
    storeBlueprints(null);
    Map<String, Object> fill = new Map<String, Object>{ 'Department' => 'Name' };

    Assert.areEqual(new List<String>(), toldOf('person', meeting(fill)));
    Assert.areEqual(new List<String>(), toldOf(new Map<String, Object>{ 'node' => 'person', 'path' => 'ContactId' }, meeting(fill)));
  }

  @IsTest
  static void mistakesInWhatAnOfferFillsAreTold() {
    storeBlueprints(null);
    Map<String, Object> fill = new Map<String, Object>{ 'Department' => 'Name' };
    String about = 'Edge 3 offers the application meet';

    Assert.areEqual(new List<String>{ about + ' with fill, which starts at person, not at the node the edge opens' }, toldOf('company', meeting(fill)));
    Assert.areEqual(
      new List<String>{ about + ': fill must be an object, each key a field of person and each value a field of company' },
      toldOf('person', meeting('Name'))
    );
    Assert.areEqual(
      new List<String>{ about + ', fill: Contact has no field Nothing', about + ', fill: Account has no field Nowhere' },
      toldOf('person', meeting(new Map<String, Object>{ 'Nothing' => 'Nowhere' }))
    );
    Assert.areEqual(new List<String>{ about + ', which starts at person, not at the edge\'s child ticket' }, toldOf('person', meeting(null)));
    Assert.areEqual(1, toldOf('person', new Map<String, Object>{ 'fill' => fill }).size(), 'an offer that names no interview');
  }

  @IsTest
  static void theStructuresCheckTellsTheInterviewsMistakes() {
    storeBlueprints(null);
    Map<String, Object> written = structure();
    ((Map<String, Object>) ((Map<String, Object>) written.get('applications')).get('onboard')).put('start', 'nowhere');
    storeStructure(written);

    List<String> told = ReformBlueprints.problems().get(STRUCTURE);

    Assert.areEqual(new List<String>{ 'Application onboard: start must name a node, and nowhere is not one' }, told);
  }
}
