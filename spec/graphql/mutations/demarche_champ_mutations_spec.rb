# frozen_string_literal: true

RSpec.describe 'Mutations MCP construction de champs', type: :graphql do
  let(:admin) { create(:administrateur) }
  let(:procedure) { create(:procedure, administrateurs: [admin], types_de_champ_public: [{ type: :text, libelle: 'Nom' }]) }
  let(:context) { { administrateur_id: admin.id, procedure_ids: admin.procedure_ids, write_access: true } }
  let(:variables) { {} }

  # pf: stub Baserow pour les tests RDP (pas de réseau)
  let(:baserow_fields) { { 1 => { name: 'Nom', type: 'text' } } }
  let(:engine) { class_double(ReferentielDePolynesie::BaserowAPI) }

  before do
    allow(ReferentielDePolynesie::API).to receive(:engine).and_return(engine)
    allow(engine).to receive(:config).and_return({ 'Table' => '24', 'Token' => 't' })
    allow(engine).to receive(:dlnuf_config).and_return(nil) # pf: lot C — catalogue par défaut
    allow(engine).to receive(:fields).and_return(baserow_fields)
  end

  subject { API::V2::Schema.execute(query, variables:, context:) }

  let(:data) { subject['data'].deep_symbolize_keys }

  describe 'demarcheAjouterChamp' do
    let(:query) do
      <<-GRAPHQL
      mutation($input: DemarcheAjouterChampInput!) {
        demarcheAjouterChamp(input: $input) {
          champStableId
          errors { message }
        }
      }
      GRAPHQL
    end
    let(:variables) do
      { input: { demarche: { number: procedure.id }, typeChamp: 'email', libelle: 'Courriel' } }
    end

    it 'ajoute le champ au brouillon' do
      expect(data[:demarcheAjouterChamp][:errors]).to be_nil
      new_tdc = procedure.draft_revision.reload.types_de_champ.find { _1.libelle == 'Courriel' }
      expect(new_tdc).to be_present
      expect(data[:demarcheAjouterChamp][:champStableId]).to eq(new_tdc.stable_id.to_s)
    end

    context 'insertion dans une répétition via parent_stable_id' do
      let(:procedure) do
        create(:procedure, administrateurs: [admin],
          types_de_champ_public: [{ type: :repetition, libelle: 'Lignes', children: [{ type: :text, libelle: 'Existant' }] }])
      end
      let(:repetition_stable_id) { procedure.draft_revision.types_de_champ.find { _1.libelle == 'Lignes' }.stable_id.to_s }
      let(:variables) do
        { input: { demarche: { number: procedure.id }, typeChamp: 'text', libelle: 'Quantité', parentStableId: repetition_stable_id } }
      end

      it 'insère le champ enfant dans la répétition' do
        expect(data[:demarcheAjouterChamp][:errors]).to be_nil
        new_tdc = procedure.draft_revision.reload.types_de_champ.find { _1.libelle == 'Quantité' }
        expect(new_tdc).to be_present
        coordinate = procedure.draft_revision.revision_types_de_champ.find { _1.stable_id == new_tdc.stable_id }
        expect(coordinate.child?).to be(true)
      end
    end

    context 'parent_stable_id inexistant' do
      let(:variables) do
        { input: { demarche: { number: procedure.id }, typeChamp: 'text', libelle: 'X', parentStableId: '999999' } }
      end

      it 'retourne une erreur' do
        expect(data[:demarcheAjouterChamp][:champStableId]).to be_nil
        expect(data[:demarcheAjouterChamp][:errors].first[:message]).to include("n'existe pas")
      end
    end

    context 'apres_stable_id inexistant' do
      let(:variables) do
        { input: { demarche: { number: procedure.id }, typeChamp: 'text', libelle: 'X', apresStableId: '999999' } }
      end

      it 'retourne une erreur' do
        expect(data[:demarcheAjouterChamp][:champStableId]).to be_nil
        expect(data[:demarcheAjouterChamp][:errors].first[:message]).to include("n'existe pas")
      end
    end

    # pf: un type soumis à un flag est refusé tant que le flag n'est pas actif sur la
    # démarche (cas 4054 : formule ajoutée par le MCP sans le flag, convertie ensuite
    # en titre de section à l'ouverture de l'éditeur).
    context 'type soumis à un flag non activé sur la démarche' do
      let(:variables) do
        { input: { demarche: { number: procedure.id }, typeChamp: 'formule', libelle: 'Total' } }
      end

      it "refuse l'ajout en nommant la fonctionnalité à activer" do
        expect(data[:demarcheAjouterChamp][:champStableId]).to be_nil
        expect(data[:demarcheAjouterChamp][:errors].first[:message]).to include('fonctionnalité « formule »')
        expect(procedure.draft_revision.reload.types_de_champ.map(&:libelle)).not_to include('Total')
      end

      context 'puis activé' do
        before { Flipper.enable_actor(:formule, procedure) }

        it "accepte l'ajout" do
          expect(data[:demarcheAjouterChamp][:errors]).to be_nil
          expect(procedure.draft_revision.reload.types_de_champ.find { _1.libelle == 'Total' }).to be_formule
        end
      end
    end

    context 'type inconnu' do
      let(:variables) do
        { input: { demarche: { number: procedure.id }, typeChamp: 'pas_un_type', libelle: 'X' } }
      end

      it 'retourne une erreur' do
        expect(data[:demarcheAjouterChamp][:champStableId]).to be_nil
        expect(data[:demarcheAjouterChamp][:errors].first[:message]).to include('Type de champ inconnu')
      end
    end

    context 'démarche non autorisée pour le token' do
      let(:other_procedure) { create(:procedure) }
      let(:variables) do
        { input: { demarche: { number: other_procedure.id }, typeChamp: 'text', libelle: 'X' } }
      end

      it 'retourne une erreur d autorisation' do
        expect(data[:demarcheAjouterChamp][:errors].first[:message]).to include('accès')
      end
    end

    context 'token en lecture seule' do
      let(:context) { { administrateur_id: admin.id, procedure_ids: admin.procedure_ids, write_access: false } }

      it 'refuse la mutation' do
        expect(data[:demarcheAjouterChamp][:errors].first[:message]).to include('lecture')
      end
    end

    context 'avec options (liste déroulante)' do
      let(:query) do
        <<-GRAPHQL
        mutation($input: DemarcheAjouterChampInput!) {
          demarcheAjouterChamp(input: $input) { champStableId errors { message } }
        }
        GRAPHQL
      end
      let(:variables) do
        {
          input: {
            demarche: { number: procedure.id }, typeChamp: 'drop_down_list', libelle: 'Civilité',
                             options: { drop_down_options: ['M.', 'Mme'], drop_down_other: true },
          },
        }
      end

      it 'crée le champ avec ses options' do
        expect(data[:demarcheAjouterChamp][:errors]).to be_nil
        tdc = procedure.draft_revision.reload.types_de_champ.find { _1.libelle == 'Civilité' }
        expect(tdc.drop_down_options).to include('M.', 'Mme')
        expect(tdc.drop_down_other).to eq('1')
      end
    end

    # pf: options source RDP (table_id/mode/hint) routées vers configurer_source!
    context 'champ referentiel_de_polynesie avec options source' do
      before { Flipper.enable_actor(:referentiel_de_polynesie, procedure) }

      let(:query) do
        <<-GRAPHQL
        mutation($input: DemarcheAjouterChampInput!) {
          demarcheAjouterChamp(input: $input) { champStableId errors { message } }
        }
        GRAPHQL
      end

      context 'table_id + mode + hint' do
        let(:variables) do
          {
            input: {
              demarche: { number: procedure.id }, typeChamp: 'referentiel_de_polynesie',
                                 libelle: 'Commune',
                                 options: { table_id: '24', mode: 'autocomplete', hint: 'Saisissez…' },
            },
          }
        end

        it 'crée le champ et configure la source (autocomplete, hint, table_id)' do
          expect(data[:demarcheAjouterChamp][:errors]).to be_nil
          tdc = procedure.draft_revision.reload.types_de_champ.find { _1.libelle == 'Commune' }
          expect(tdc).to be_present
          expect(tdc.referentiel).to be_a(Referentiels::BaserowReferentiel)
          expect(tdc.referentiel.autocomplete?).to be(true)
          expect(tdc.referentiel.hint).to eq('Saisissez…')
          expect(tdc.referentiel.table_id).to eq('24')
        end
      end

      context 'mode invalide' do
        let(:variables) do
          {
            input: {
              demarche: { number: procedure.id }, typeChamp: 'referentiel_de_polynesie',
                                 libelle: 'Commune',
                                 options: { table_id: '24', mode: 'xxx' },
            },
          }
        end

        it 'retourne une erreur (SourceInvalide)' do
          expect(data[:demarcheAjouterChamp][:champStableId]).to be_nil
          expect(data[:demarcheAjouterChamp][:errors].first[:message]).to include('mode')
        end
      end

      context 'table_id + mode + drop_down_other (split routing)' do
        let(:variables) do
          {
            input: {
              demarche: { number: procedure.id }, typeChamp: 'referentiel_de_polynesie',
                                 libelle: 'Commune',
                                 options: { table_id: '24', mode: 'autocomplete', drop_down_other: true },
            },
          }
        end

        it 'configure la source ET applique drop_down_other comme option normale' do
          expect(data[:demarcheAjouterChamp][:errors]).to be_nil
          tdc = procedure.draft_revision.reload.types_de_champ.find { _1.libelle == 'Commune' }
          expect(tdc.referentiel).to be_a(Referentiels::BaserowReferentiel)
          expect(tdc.referentiel.autocomplete?).to be(true)
          expect(tdc.drop_down_other).to eq('1')
        end
      end
    end
  end

  describe 'demarcheDeplacerChamp' do
    let(:procedure) do
      create(:procedure, administrateurs: [admin], types_de_champ_public: [
        { type: :text, libelle: 'Premier' },
        { type: :text, libelle: 'Second' },
      ])
    end
    let(:premier) { procedure.draft_revision.types_de_champ.first }
    let(:second) { procedure.draft_revision.types_de_champ.second }

    let(:query) do
      <<-GRAPHQL
      mutation($input: DemarcheDeplacerChampInput!) {
        demarcheDeplacerChamp(input: $input) {
          champStableId
          errors { message }
        }
      }
      GRAPHQL
    end
    let(:variables) do
      { input: { demarche: { number: procedure.id }, stableId: premier.stable_id.to_s, apresStableId: second.stable_id.to_s } }
    end

    it 'place le premier champ après le second' do
      expect(data[:demarcheDeplacerChamp][:errors]).to be_nil
      libelles = procedure.draft_revision.reload.types_de_champ.map(&:libelle)
      expect(libelles).to eq(['Second', 'Premier'])
    end

    context 'champ de destination inexistant' do
      let(:variables) do
        { input: { demarche: { number: procedure.id }, stableId: premier.stable_id.to_s, apresStableId: '999999' } }
      end

      it 'retourne une erreur' do
        expect(data[:demarcheDeplacerChamp][:errors].first[:message]).to include('destination')
      end
    end
  end

  describe 'demarcheSupprimerChamp' do
    let(:procedure) { create(:procedure, administrateurs: [admin], types_de_champ_public: [{ type: :text, libelle: 'Nom' }]) }
    let(:stable_id) { procedure.draft_revision.types_de_champ.first.stable_id }
    let(:query) do
      <<-GRAPHQL
      mutation($input: DemarcheSupprimerChampInput!) {
        demarcheSupprimerChamp(input: $input) {
          champStableId
          errors { message }
        }
      }
      GRAPHQL
    end
    let(:variables) do
      { input: { demarche: { number: procedure.id }, stableId: stable_id.to_s } }
    end

    it 'supprime le champ du brouillon' do
      expect(data[:demarcheSupprimerChamp][:errors]).to be_nil
      expect(data[:demarcheSupprimerChamp][:champStableId]).to eq(stable_id.to_s)
      expect(procedure.draft_revision.reload.types_de_champ).to be_empty
    end

    context 'champ inexistant' do
      let(:variables) do
        { input: { demarche: { number: procedure.id }, stableId: '999999' } }
      end

      it 'retourne une erreur' do
        expect(data[:demarcheSupprimerChamp][:errors].first[:message]).to include("n'existe pas")
      end
    end
  end

  describe 'demarcheDefinirCondition' do
    let(:procedure) do
      create(:procedure, administrateurs: [admin], types_de_champ_public: [
        { type: :integer_number, libelle: 'Âge' },
        { type: :text, libelle: 'Détail' },
      ])
    end
    let(:source) { procedure.draft_revision.types_de_champ.first }
    let(:cible)  { procedure.draft_revision.types_de_champ.second }

    let(:query) do
      <<-GRAPHQL
      mutation($input: DemarcheDefinirConditionInput!) {
        demarcheDefinirCondition(input: $input) {
          champStableId
          errors { message }
        }
      }
      GRAPHQL
    end

    def cible_condition
      procedure.draft_revision.reload.types_de_champ.find { _1.stable_id == cible.stable_id }.condition
    end

    context 'condition numérique simple' do
      let(:variables) do
        {
          input: {
            demarche: { number: procedure.id }, stableId: cible.stable_id.to_s,
                             termes: [{ champSourceStableId: source.stable_id.to_s, operateur: 'superieur_ou_egal', valeur: '18' }],
          },
        }
      end

      it 'pose la condition' do
        expect(data[:demarcheDefinirCondition][:errors]).to be_nil
        expect(data[:demarcheDefinirCondition][:champStableId]).to eq(cible.stable_id.to_s)
        condition = cible_condition
        expect(condition).to be_a(Logic::GreaterThanEq)
        expect(condition.left).to be_a(Logic::ChampValue)
        expect(condition.left.stable_id).to eq(source.stable_id)
        expect(condition.right).to be_a(Logic::Constant)
        expect(condition.right.value).to eq(18)
      end
    end

    context 'combinateur OU avec deux termes' do
      let(:variables) do
        {
          input: {
            demarche: { number: procedure.id }, stableId: cible.stable_id.to_s, combinateur: 'OU',
                             termes: [
                               { champSourceStableId: source.stable_id.to_s, operateur: 'superieur', valeur: '18' },
                               { champSourceStableId: source.stable_id.to_s, operateur: 'inferieur', valeur: '5' },
                             ],
          },
        }
      end

      it 'construit un Logic::Or à deux opérandes' do
        expect(data[:demarcheDefinirCondition][:errors]).to be_nil
        condition = cible_condition
        expect(condition).to be_a(Logic::Or)
        expect(condition.operands.size).to eq(2)
      end
    end

    context 'liste de termes vide' do
      before do
        cible.update!(condition: Logic::GreaterThanEq.new(Logic::ChampValue.new(source.stable_id), Logic::Constant.new(1)))
      end
      let(:variables) do
        { input: { demarche: { number: procedure.id }, stableId: cible.stable_id.to_s, termes: [] } }
      end

      it 'retire la condition' do
        expect(data[:demarcheDefinirCondition][:errors]).to be_nil
        expect(cible_condition).to be_nil
      end
    end

    context 'opérateur inconnu' do
      let(:variables) do
        {
          input: {
            demarche: { number: procedure.id }, stableId: cible.stable_id.to_s,
                             termes: [{ champSourceStableId: source.stable_id.to_s, operateur: 'entre', valeur: '18' }],
          },
        }
      end

      it 'retourne une erreur' do
        expect(data[:demarcheDefinirCondition][:champStableId]).to be_nil
        expect(data[:demarcheDefinirCondition][:errors].first[:message]).to include('Opérateur inconnu')
      end
    end

    context 'opérateur incompatible (champ source = la cible texte, non amont)' do
      let(:variables) do
        {
          input: {
            demarche: { number: procedure.id }, stableId: cible.stable_id.to_s,
                             termes: [{ champSourceStableId: cible.stable_id.to_s, operateur: 'superieur', valeur: '3' }],
          },
        }
      end

      it 'retourne une erreur (pas un 500)' do
        expect(data[:demarcheDefinirCondition][:champStableId]).to be_nil
        expect(data[:demarcheDefinirCondition][:errors]).to be_present
      end
    end

    context 'champ source non situé en amont' do
      let(:procedure) do
        create(:procedure, administrateurs: [admin], types_de_champ_public: [
          { type: :text, libelle: 'Cible' },
          { type: :integer_number, libelle: 'AprèsSource' },
        ])
      end
      let(:cible)  { procedure.draft_revision.types_de_champ.first }
      let(:apres)  { procedure.draft_revision.types_de_champ.second }
      let(:variables) do
        {
          input: {
            demarche: { number: procedure.id }, stableId: cible.stable_id.to_s,
                             termes: [{ champSourceStableId: apres.stable_id.to_s, operateur: 'superieur', valeur: '1' }],
          },
        }
      end

      it 'retourne une erreur' do
        expect(data[:demarcheDefinirCondition][:champStableId]).to be_nil
        expect(data[:demarcheDefinirCondition][:errors]).to be_present
      end
    end

    context 'combinateur invalide' do
      let(:variables) do
        {
          input: {
            demarche: { number: procedure.id }, stableId: cible.stable_id.to_s, combinateur: 'XOR',
                             termes: [
                               { champSourceStableId: source.stable_id.to_s, operateur: 'superieur', valeur: '18' },
                               { champSourceStableId: source.stable_id.to_s, operateur: 'inferieur', valeur: '5' },
                             ],
          },
        }
      end

      it 'retourne une erreur' do
        expect(data[:demarcheDefinirCondition][:champStableId]).to be_nil
        expect(data[:demarcheDefinirCondition][:errors].first[:message]).to include('combinateur')
      end
    end
  end

  describe 'demarcheModifierChamp' do
    let(:query) do
      <<-GRAPHQL
      mutation($input: DemarcheModifierChampInput!) {
        demarcheModifierChamp(input: $input) {
          champStableId
          errors { message }
        }
      }
      GRAPHQL
    end
    let(:stable_id) { procedure.draft_revision.types_de_champ.first.stable_id }

    context 'modification du libellé' do
      let(:variables) do
        { input: { demarche: { number: procedure.id }, stableId: stable_id.to_s, libelle: 'Nom complet' } }
      end

      it 'met à jour le libellé' do
        expect(data[:demarcheModifierChamp][:errors]).to be_nil
        expect(procedure.draft_revision.reload.types_de_champ.first.libelle).to eq('Nom complet')
      end
    end

    context 'changement de type INCOMPATIBLE sur un champ déjà publié' do
      # text → date n'est pas dans ACCEPTED_TYPES["text"], donc interdit
      let(:procedure) { create(:procedure, :published, administrateurs: [admin], types_de_champ_public: [{ type: :text, libelle: 'Nom' }]) }
      let(:variables) do
        { input: { demarche: { number: procedure.id }, stableId: stable_id.to_s, typeChamp: 'date' } }
      end

      it 'est refusé' do
        expect(data[:demarcheModifierChamp][:champStableId]).to be_nil
        expect(data[:demarcheModifierChamp][:errors].first[:message]).to include('compatible')
      end
    end

    context 'changement de type COMPATIBLE sur un champ déjà publié' do
      # text → textarea est dans ACCEPTED_TYPES["text"] (dérivé de Columns::ChampColumn::CAST)
      let(:procedure) { create(:procedure, :published, administrateurs: [admin], types_de_champ_public: [{ type: :text, libelle: 'Nom' }]) }
      let(:variables) do
        { input: { demarche: { number: procedure.id }, stableId: stable_id.to_s, typeChamp: 'textarea' } }
      end

      it 'est autorisé (réutilise ACCEPTED_TYPES)' do
        expect(data[:demarcheModifierChamp][:errors]).to be_nil
        expect(procedure.draft_revision.reload.types_de_champ.first.type_champ).to eq('textarea')
      end
    end

    context 'changement de type et options du nouveau type dans le même appel' do
      # pf: les options doivent être contrôlées d'après le NOUVEAU type (cas d'un titre
      # à repasser en formule en lui donnant son expression).
      let(:procedure) do
        create(:procedure, administrateurs: [admin], types_de_champ_public: [
          { type: :integer_number, libelle: 'Source' },
          { type: :header_section, libelle: 'Double' },
        ])
      end
      let(:stable_id) { procedure.draft_revision.types_de_champ.find { _1.libelle == 'Double' }.stable_id }

      before { Flipper.enable_actor(:formule, procedure) }
      let(:variables) do
        {
          input: {
            demarche: { number: procedure.id }, stableId: stable_id.to_s, typeChamp: 'formule',
                             options: { formule_expression: '{Source} * 2' },
          },
        }
      end

      it 'applique le type puis les options' do
        expect(data[:demarcheModifierChamp][:errors]).to be_nil
        tdc = procedure.draft_revision.reload.types_de_champ.find { _1.libelle == 'Double' }
        source = procedure.draft_revision.types_de_champ.find { _1.libelle == 'Source' }
        expect(tdc.type_champ).to eq('formule')
        expect(tdc.formule_expression).to eq("{tdc#{source.stable_id}} * 2")
      end
    end

    context 'changement vers referentiel_de_polynesie avec sa source dans le même appel' do
      before { Flipper.enable_actor(:referentiel_de_polynesie, procedure) }

      let(:champ) { procedure.draft_revision.reload.types_de_champ.first }

      context 'options valides' do
        let(:variables) do
          {
            input: {
              demarche: { number: procedure.id }, stableId: stable_id.to_s, typeChamp: 'referentiel_de_polynesie',
                               options: { table_id: '24', mode: 'autocomplete' },
            },
          }
        end

        it 'change le type et configure la source' do
          expect(data[:demarcheModifierChamp][:errors]).to be_nil
          expect(champ.type_champ).to eq('referentiel_de_polynesie')
          expect(champ.referentiel).to be_a(Referentiels::BaserowReferentiel)
          expect(champ.referentiel.table_id).to eq('24')
        end
      end

      # pf: la source est enregistrée avant le contrôle des options restantes ; une
      # erreur sur celles-ci doit tout annuler, pas laisser le type déjà changé.
      context 'suivie d\'une option refusée' do
        let(:variables) do
          {
            input: {
              demarche: { number: procedure.id }, stableId: stable_id.to_s, typeChamp: 'referentiel_de_polynesie',
                               options: { table_id: '24', cle_inconnue: 1 },
            },
          }
        end

        it 'renvoie l\'erreur sans rien enregistrer' do
          expect { subject }.not_to change(Referentiel, :count)
          expect(data[:demarcheModifierChamp][:errors].first[:message]).to include('cle_inconnue')
          expect(champ.type_champ).to eq('text')
          expect(champ.referentiel_id).to be_nil
          expect(champ.options).not_to have_key('table_id')
        end
      end

      context 'quand l\'enregistrement de la source échoue à la validation' do
        let(:variables) do
          {
            input: {
              demarche: { number: procedure.id }, stableId: stable_id.to_s, typeChamp: 'referentiel_de_polynesie',
                               libelle: 'Commune', options: { table_id: '24' },
            },
          }
        end

        before do
          invalide = TypeDeChamp.new.tap { _1.errors.add(:base, 'Source invalide') }
          allow_any_instance_of(Mcp::ReferentielMappingService)
            .to receive(:configurer_source!).and_raise(ActiveRecord::RecordInvalid.new(invalide))
        end

        it 'renvoie une erreur de validation (pas un 500) sans rien enregistrer' do
          expect(subject['errors']).to be_nil
          expect(data[:demarcheModifierChamp][:errors].first[:message]).to include('Source invalide')
          expect(champ.type_champ).to eq('text')
          expect(champ.libelle).to eq('Nom')
        end
      end
    end

    context 'changement vers un type soumis à un flag non activé' do
      let(:variables) do
        { input: { demarche: { number: procedure.id }, stableId: stable_id.to_s, typeChamp: 'visa' } }
      end

      it 'est refusé en nommant la fonctionnalité à activer' do
        expect(data[:demarcheModifierChamp][:champStableId]).to be_nil
        expect(data[:demarcheModifierChamp][:errors].first[:message]).to include('fonctionnalité « visa »')
        expect(procedure.draft_revision.reload.types_de_champ.first.type_champ).to eq('text')
      end
    end

    context 'changement de type sur un champ seulement en brouillon' do
      # Aucune restriction : le champ n'est pas encore publié, aucun dossier existant à migrer
      let(:variables) do
        { input: { demarche: { number: procedure.id }, stableId: stable_id.to_s, typeChamp: 'date' } }
      end

      it 'est autorisé (aucun dossier à migrer)' do
        expect(data[:demarcheModifierChamp][:errors]).to be_nil
        expect(procedure.draft_revision.reload.types_de_champ.first.type_champ).to eq('date')
      end
    end

    context 'avec options valides (bornes numériques)' do
      let(:procedure) { create(:procedure, administrateurs: [admin], types_de_champ_public: [{ type: :integer_number, libelle: 'Âge' }]) }
      let(:query) do
        <<-GRAPHQL
        mutation($input: DemarcheModifierChampInput!) {
          demarcheModifierChamp(input: $input) { champStableId errors { message } }
        }
        GRAPHQL
      end
      let(:variables) do
        {
          input: {
            demarche: { number: procedure.id }, stableId: stable_id.to_s,
                             options: { positive_number: true, min_number: '0', max_number: '120' },
          },
        }
      end

      it 'applique les options' do
        expect(data[:demarcheModifierChamp][:errors]).to be_nil
        tdc = procedure.draft_revision.reload.types_de_champ.first
        expect(tdc.positive_number?).to eq(true)
        expect(tdc.min_number).to eq('0')
        expect(tdc.max_number).to eq('120')
      end
    end

    context 'avec une option non autorisée pour le type' do
      let(:variables) do
        {
          input: {
            demarche: { number: procedure.id }, stableId: stable_id.to_s,
                             options: { min_number: '0' },
          },
        }
      end

      it 'est refusé avec la liste des options valides' do
        expect(data[:demarcheModifierChamp][:champStableId]).to be_nil
        expect(data[:demarcheModifierChamp][:errors].first[:message]).to include('non autorisées')
      end
    end

    context 'avec des options qui ne sont pas un objet' do
      let(:variables) do
        { input: { demarche: { number: procedure.id }, stableId: stable_id.to_s, options: 'pas_un_objet' } }
      end

      it 'retourne une erreur propre (pas un 500)' do
        expect { subject }.not_to raise_error
        expect(data[:demarcheModifierChamp][:errors].first[:message]).to include('objet')
      end
    end

    # pf: options source RDP (table_id/mode/hint) routées vers configurer_source!
    context 'champ referentiel_de_polynesie — modifier mode via options' do
      let(:rdp_procedure) do
        create(:procedure, administrateurs: [admin],
          types_de_champ_public: [{ type: :referentiel_de_polynesie, libelle: 'Commune', table_id: '24' }])
      end
      let(:rdp_tdc) { rdp_procedure.draft_revision.types_de_champ.find { _1.type_champ == 'referentiel_de_polynesie' } }
      let(:query) do
        <<-GRAPHQL
        mutation($input: DemarcheModifierChampInput!) {
          demarcheModifierChamp(input: $input) { champStableId errors { message } }
        }
        GRAPHQL
      end

      before do
        # Configurer la source initiale avant de modifier
        Mcp::ReferentielMappingService.new(rdp_tdc).configurer_source!(table_id: '24', mode: 'exact_match')
      end

      context 'changement de mode via options' do
        let(:variables) do
          {
            input: {
              demarche: { number: rdp_procedure.id }, stableId: rdp_tdc.stable_id.to_s,
                                 options: { mode: 'autocomplete' },
            },
          }
        end

        it 'met à jour le mode du referentiel' do
          expect(data[:demarcheModifierChamp][:errors]).to be_nil
          expect(rdp_tdc.reload.referentiel.autocomplete?).to be(true)
        end
      end
    end

    context 'expression de formule avec références en libellé' do
      let(:procedure) do
        create(:procedure, administrateurs: [admin], types_de_champ_public: [
          { type: :integer_number, libelle: 'Quantité' },
          { type: :formule, libelle: 'Calcul' },
        ])
      end
      let(:quantite) { procedure.draft_revision.types_de_champ.find { _1.libelle == 'Quantité' } }
      let(:formule)  { procedure.draft_revision.types_de_champ.find(&:formule?) }
      let(:query) do
        <<-GRAPHQL
        mutation($input: DemarcheModifierChampInput!) {
          demarcheModifierChamp(input: $input) { champStableId errors { message } }
        }
        GRAPHQL
      end
      let(:variables) do
        {
          input: {
            demarche: { number: procedure.id }, stableId: formule.stable_id.to_s,
                             options: { formule_expression: '{Quantité} * 2' },
          },
        }
      end

      it 'convertit les libellés en tokens stable_id et peuple les dépendances' do
        expect(data[:demarcheModifierChamp][:errors]).to be_nil
        reloaded = procedure.draft_revision.reload.types_de_champ.find(&:formule?)
        # l'expression stockée utilise le token stable_id, pas le libellé
        expect(reloaded.formule_expression).to eq("{tdc#{quantite.stable_id}} * 2")
        # les dépendances sont peuplées (déclencheur de recalcul) — c'était [] avant le fix
        expect(reloaded.formule_deps['champs']).to include(quantite.stable_id)
      end
    end
  end
end
