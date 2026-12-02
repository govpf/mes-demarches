# frozen_string_literal: true

describe Champs::FormuleChamp do
  let(:type_de_champ) { build(:type_de_champ_formule, formule_expression: expression) }
  let(:champ) { Champs::FormuleChamp.new(dossier: build(:dossier)) }

  before do
    allow(champ).to receive(:type_de_champ).and_return(type_de_champ)
  end

  # pf: la valeur non figée d'une formule est lue dans la passe du dossier
  # (Dossier#formula_pass) ; la validation ne calcule rien.
  describe '#value (calcul par la passe)' do
    context 'with simple expression' do
      let(:expression) { '1 + 1' }

      it 'returns the computed value' do
        expect(champ.value).to eq('2')
      end
    end

    context 'with unsupported function' do
      let(:expression) { 'CONCAT({Prénom}, " ", {Nom})' }

      it 'returns error message for unsupported functions' do
        expect(champ.value).to include('Erreur')
      end
    end

    context 'with blank expression' do
      let(:expression) { '' }

      it 'returns empty string (no computation)' do
        expect(champ.value).to eq('')
      end
    end

    context 'with nil expression' do
      let(:expression) { nil }

      it 'returns empty string (no computation)' do
        expect(champ.value).to eq('')
      end
    end
  end

  describe '#value_computed?' do
    let(:expression) { '1 + 1' }

    it 'est faux par défaut et vrai après mark_value_as_computed!' do
      expect(champ.value_computed?).to be(false)
      expect(champ.mark_value_as_computed!).to be(champ)
      expect(champ.value_computed?).to be(true)
    end
  end

  describe '#blank?' do
    context 'with computed value' do
      let(:expression) { '1 + 1' }

      it 'is not blank' do
        expect(champ).not_to be_blank
      end
    end

    context 'with no expression' do
      let(:expression) { '' }

      it 'is blank' do
        expect(champ).to be_blank
      end
    end
  end

  describe '#search_terms' do
    let(:expression) { '1 + 1' }

    it 'returns an array with the stored value' do
      champ.value = '2'
      expect(champ.search_terms).to eq(['2'])
    end
  end

  describe '#to_s' do
    let(:expression) { '1 + 1' }

    it 'returns the computed value as string' do
      expect(champ.to_s).to eq(champ.value.to_s)
    end
  end

  describe 'validation' do
    let(:test_champ) { Champs::FormuleChamp.new(dossier: build(:dossier)) }

    before do
      allow(test_champ).to receive(:type_de_champ).and_return(type_de_champ)
    end

    context 'with expression and computed value' do
      let(:expression) { '1 + 1' }

      it 'is valid' do
        expect(test_champ).to be_valid
      end
    end

    context 'with no expression' do
      let(:expression) { '' }

      it 'is valid' do
        expect(test_champ).to be_valid
      end
    end
  end

  # pf: depuis la phase 4 (option 3), il n'y a plus de before_validation
  # :store_computed_value. La validation ne déclenche plus aucun calcul.
  # Les anciens tests sur la garde anti-orphelin (TDC supprimé) et sur le
  # comportement validate des champs non persistés ne sont plus pertinents :
  # validate ne fait rien sur le value. Voir #value pour la lecture.

  describe '#value (dossier construit en mémoire)' do
    let(:dossier) { build(:dossier) }
    let(:formule_champ) { Champs::FormuleChamp.new(dossier: dossier) }

    before do
      allow(formule_champ).to receive(:type_de_champ).and_return(build(:type_de_champ_formule, formule_expression: expression))
    end

    context 'with simple arithmetic' do
      let(:expression) { '2 + 2' }

      it 'computes the result' do
        expect(formule_champ.value).to eq('4')
      end
    end

    context 'when expression is blank' do
      let(:expression) { '' }

      it 'returns empty string' do
        expect(formule_champ.value).to eq('')
      end
    end

    context 'with invalid reference' do
      let(:expression) { '{Inexistant}' }

      before do
        allow(dossier).to receive(:champs).and_return([formule_champ])
      end

      it 'returns error message' do
        expect(formule_champ.value).to include('Erreur')
      end
    end
  end

  # pf: règle de lecture (§ 6.3 et 6.4 du design doc
  # 2026-11-27-formule-refonte-graphe-et-passe-design.md) : valeur en base
  # quand elle est figée, sinon valeur de la passe du dossier.
  describe '#value (valeur figée ou calculée)' do
    # Stub du before racine (champ isolé) : sans objet ici.
    let(:expression) { '' }
    let(:procedure) do
      create(:procedure, :published, types_de_champ_public: [
        { type: :integer_number, libelle: 'Source', stable_id: 50 },
        { type: :formule, libelle: 'Double', stable_id: 51, formule_expression: '{tdc50} * 2' },
      ])
    end
    let(:dossier) { create(:dossier, procedure:) }
    let(:dossier_test) { create(:dossier, procedure:, revision: procedure.draft_revision) }
    let(:dossier_termine) { create(:dossier, :accepte, procedure:).tap { sans_formule_enregistree(_1) } }
    let(:double) { dossier.revision.types_de_champ.find { _1.stable_id == 51 } }
    let(:double_brouillon) { dossier_test.revision.types_de_champ.find { _1.stable_id == 51 } }

    # La factory enregistre un champ par type de champ, formule comprise.
    def sans_formule_enregistree(d)
      Champ.where(dossier: d, stable_id: 51).delete_all
      d.reload
    end

    def saisir_source(d, value)
      source = d.revision.types_de_champ.find { _1.stable_id == 50 }
      d.champ_for_update(source, row_id: nil, updated_by: 'test').update!(value:)
    end

    # Champ formule enregistré avec une valeur donnée, sans recalcul.
    def enregistrer(d, tdc, value)
      d.champ_for_update(tdc, row_id: nil, updated_by: 'test').update_columns(value:)
    end

    def projete(tdc) = Dossier.find(dossier.id).project_champ(tdc)
    def projete_test(tdc) = Dossier.find(dossier_test.id).project_champ(tdc)
    def projete_termine(tdc) = Dossier.find(dossier_termine.id).project_champ(tdc)

    before do
      expect(procedure.draft_revision).to be_draft
      [dossier, dossier_test].each do |d|
        sans_formule_enregistree(d)
        saisir_source(d, '5')
      end
    end

    it 'renvoie la valeur en base pour un champ enregistré sur une révision publiée' do
      enregistrer(dossier, double, '999')
      expect(projete(double).value).to eq('999')
    end

    it 'calcule un champ non enregistré' do
      expect(projete(double).value).to eq('10')
    end

    it 'calcule un champ non enregistré lu hors de project_champ' do
      champ = double.build_champ(dossier: Dossier.find(dossier.id), row_id: nil)
      expect(champ.value).to eq('10')
    end

    it 'calcule toujours sur une révision brouillon' do
      enregistrer(dossier_test, double_brouillon, '999')
      expect(projete_test(double_brouillon).value).to eq('10')
    end

    it 'ne calcule pas sur un dossier terminé, même de test' do
      enregistrer(dossier_test, double_brouillon, '999')
      dossier_test.update_columns(state: 'accepte', processed_at: Time.zone.now)
      expect(projete_test(double_brouillon).value).to eq('999')
    end

    # pf: sur un dossier terminé, seul un champ ENREGISTRÉ est figé ; un champ
    # non enregistré est calculé par la passe d'affichage (sans écriture).
    it 'calcule un champ non enregistré sur un dossier terminé' do
      saisir_source(dossier_termine, '5')
      champ = projete_termine(double)
      expect(champ).to be_new_record
      expect(champ.value).to eq('10')
      expect(champ.type_de_champ.champ_value(champ)).to eq('10')
      expect(champ.type_de_champ.champ_value_for_export(champ)).to eq('10')
      expect(Champ.where(dossier: dossier_termine, stable_id: 51)).to be_empty
    end

    it 'rend telle quelle une valeur posée par la passe' do
      porteur = double.build_champ(dossier:, row_id: nil, stream: dossier.stream).tap { _1.value = '123' }.mark_value_as_computed!
      expect(dossier).not_to receive(:formula_pass)
      expect(porteur.value).to eq('123')
    end

    it 'ne calcule pas dans la vue « version d’origine »' do
      dossier.with_user_history_stream { expect(dossier.project_champ(double).value).to be_nil }
    end

    it 'renvoie la valeur en base pour un champ enregistré dont la formule a été retirée de la révision' do
      enregistrer(dossier_test, double_brouillon, '999')
      procedure.draft_revision.remove_type_de_champ(51)
      orphelin = Dossier.find(dossier_test.id).champs.find { _1.stable_id == 51 }
      expect(orphelin.value).to eq('999')
    end

    it 'ne calcule pas un champ formule sans dossier (pas de valeur en base : vide)' do
      expect(Champs::FormuleChamp.new(value: '3').value).to be_nil
    end

    # Ce que construit project_champ quand le champ enregistré est d'un autre
    # type : un champ formule non enregistré portant l'ancienne valeur.
    it 'calcule, sans rendre la valeur de l’ancien type, un champ dont le type est devenu formule (dossier terminé)' do
      saisir_source(dossier_termine, '5')
      projete = double.build_champ(dossier: Dossier.find(dossier_termine.id), row_id: nil, value: 'ancien texte')
      expect(projete.read_attribute(:value)).to eq('ancien texte')
      expect(projete.value).to eq('10')
    end

    it 'ne rend pas la valeur de l’ancien type d’un champ dont le type est devenu formule (vue « version d’origine »)' do
      d = Dossier.find(dossier_termine.id)
      d.with_user_history_stream do
        projete = double.build_champ(dossier: d, row_id: nil, value: 'ancien texte', stream: d.stream)
        expect(projete.value).to be_nil
      end
    end

    it 'rend vide, pas la valeur posée à la construction, pour un champ non enregistré quand la passe échoue' do
      allow_any_instance_of(FormulaPass).to receive(:compute_all).and_raise(KeyError, 'bloc introuvable')
      allow(Rails.logger).to receive(:error)

      champ = double_brouillon.build_champ(dossier: Dossier.find(dossier_test.id), row_id: nil, value: 'posée')
      expect(champ.value).to be_nil
    end

    it 'ne relance pas un calcul d’ensemble qui a échoué et ne journalise qu’une fois' do
      enregistrer(dossier_test, double_brouillon, '999')
      appels = 0
      allow_any_instance_of(FormulaPass).to receive(:evaluate_at) do
        appels += 1
        raise KeyError, 'bloc introuvable'
      end
      allow(Rails.logger).to receive(:error)

      d = Dossier.find(dossier_test.id)
      expect(d.project_champ(double_brouillon).value).to eq('999')
      expect(d.project_champ(double_brouillon).value).to eq('999')
      expect(appels).to eq(1)
      expect(Rails.logger).to have_received(:error).with(/\[FormulaPass\]/).once
    end

    it 'journalise et envoie à Sentry une erreur hors évaluation, et rend la valeur en base' do
      enregistrer(dossier_test, double_brouillon, '999')
      allow_any_instance_of(FormulaPass).to receive(:compute_all).and_raise(KeyError, 'bloc introuvable')
      allow(Rails.logger).to receive(:error)
      expect(Sentry).to receive(:capture_exception).with(an_instance_of(KeyError), extra: { dossier_id: dossier_test.id, champ: '51' })

      expect(projete_test(double_brouillon).value).to eq('999')
      expect(Rails.logger).to have_received(:error).with(/\[FormulaPass\] dossier=#{dossier_test.id} champ=51 error=KeyError: bloc introuvable/)
    end

    it 'ne modifie ni l’attribut ni son suivi de modification à la lecture' do
      enregistrer(dossier_test, double_brouillon, '999')
      champ = projete_test(double_brouillon)

      expect(champ.value).to eq('10')
      expect(champ.read_attribute(:value)).to eq('999')
      expect(champ.value_changed?).to be(false)
      expect(champ.changed?).to be(false)

      champ.value = '42'
      expect(champ.read_attribute(:value)).to eq('42')
      expect(champ.value_changed?).to be(true)
    end

    it 'un champ figé relu puis sauvegardé ne déclenche aucune écriture' do
      enregistrer(dossier, double, '999')
      champ = projete(double)
      expect(champ.value).to eq('999')

      writes = []
      callback = -> (*, payload) { writes << payload[:sql] if payload[:sql].match?(/\A\s*(UPDATE|INSERT)/i) }
      ActiveSupport::Notifications.subscribed(callback, 'sql.active_record') { champ.save! }

      expect(writes).to be_empty
      expect(champ.reload.read_attribute(:value)).to eq('999')
    end
  end

  # pf: un champ formule projeté est rattaché à l'instance du dossier qui le
  # projette (DossierFormulaRefreshConcern#project_champ) : sans cela, un
  # dossier chargé par Dossier.find rend des champs dont l'association
  # dossier n'est pas renseignée (belongs_to inverse_of: false) — requêtes
  # à chaque lecture, une passe par champ, flux toujours « main ».
  describe '#value sur un dossier chargé par Dossier.find' do
    let(:expression) { '' }
    let(:types_de_champ_public) do
      [
        { type: :integer_number, libelle: 'Source', stable_id: 70 },
        { type: :formule, libelle: 'Double', stable_id: 71, formule_expression: '{tdc70} * 2' },
        { type: :formule, libelle: 'Double plus un', stable_id: 72, formule_expression: '{tdc71} + 1' },
        { type: :formule, libelle: 'Plus cent', stable_id: 73, formule_expression: '{tdc70} + 100' },
      ]
    end

    def tdc(d, stable_id) = d.revision.types_de_champ.find { _1.stable_id == stable_id }

    def saisir_source(d, value)
      champ = d.champ_for_update(tdc(d, 70), row_id: nil, updated_by: 'test')
      champ.update!(value:)
      champ
    end

    def formules(d) = d.project_champs_public.filter { _1.type_de_champ.formule? }

    context 'sur une révision publiée, champs formule enregistrés' do
      let(:procedure) { create(:procedure, :published, types_de_champ_public:) }
      let(:dossier) { create(:dossier, procedure:) }

      it 'ne fait aucune requête SQL à la lecture des valeurs' do
        dossier.refresh_formulas_after(saisir_source(dossier, '5'))
        champs = formules(Dossier.find(dossier.id))
        expect(champs.size).to eq(3)
        expect(champs).to all(be_persisted)

        requetes = []
        compteur = -> (*, payload) { requetes << payload[:sql] unless payload[:name] == 'SCHEMA' }
        valeurs = ActiveSupport::Notifications.subscribed(compteur, 'sql.active_record') { champs.map(&:value) }

        expect(valeurs).to eq(['10', '11', '105'])
        # Une seule requête pour tout le dossier, pas une par lecture : la
        # procédure de la révision, chargée par ProcedureRevision#draft?
        # (project_champs_public ne la charge pas).
        expect(requetes.size).to eq(1)
        expect(requetes.first).to match(/FROM "procedures"/)

        requetes.clear
        ActiveSupport::Notifications.subscribed(compteur, 'sql.active_record') { champs.map(&:value) }
        expect(requetes).to be_empty
      end
    end

    context 'sur une révision brouillon' do
      let(:procedure) { create(:procedure, types_de_champ_public:) }
      let(:dossier) { create(:dossier, procedure:) }

      it 'construit une seule passe pour toutes les formules' do
        saisir_source(dossier, '5')
        champs = formules(Dossier.find(dossier.id))
        expect(champs.size).to eq(3)

        expect(FormulaPass).to receive(:new).once.and_call_original
        expect(champs.map(&:value)).to eq(['10', '11', '105'])
      end
    end

    context 'dossier de test en construction, source modifiée sur le tampon usager' do
      let(:procedure) { create(:procedure, types_de_champ_public:) }
      let(:dossier) { create(:dossier, procedure:) }

      before do
        # Source et formules écrites sur main avant le dépôt.
        dossier.refresh_formulas_after(saisir_source(dossier, '5'))
        dossier.update_columns(state: 'en_construction', en_construction_at: 1.minute.from_now, depose_at: 1.minute.from_now)
        # Valeur en base distincte de tout calcul, pour la vue « version d'origine ».
        Champ.where(dossier:, stable_id: 71, stream: Champ::MAIN_STREAM).update_all(value: '999')
        dossier.reload.with_update_stream(dossier.user) { saisir_source(dossier, '9') }
      end

      it 'lit la source du tampon' do
        d = Dossier.find(dossier.id)
        valeur = d.with_update_stream(d.user) { d.project_champ(tdc(d, 71)).value }
        expect(valeur).to eq('18')
      end

      it 'rend la valeur en base dans la vue « version d’origine »' do
        d = Dossier.find(dossier.id)
        valeur = d.with_user_history_stream { d.project_champ(tdc(d, 71)).value }
        expect(valeur).to eq('999')
      end
    end

    context 'condition de visibilité lisant une formule, dossier de test sur le tampon usager' do
      include Logic

      let(:procedure) do
        create(:procedure, types_de_champ_public: [
          { type: :integer_number, libelle: 'Source', stable_id: 70 },
          { type: :formule, libelle: 'Double', stable_id: 71, formule_expression: '{tdc70} * 2' },
          { type: :text, libelle: 'Détail', stable_id: 74, condition: greater_than(champ_value(71), constant(15)) },
        ])
      end
      let(:dossier) { create(:dossier, procedure:) }

      before do
        dossier.refresh_formulas_after(saisir_source(dossier, '5'))
        dossier.update_columns(state: 'en_construction', en_construction_at: 1.minute.from_now, depose_at: 1.minute.from_now)
        dossier.reload.with_update_stream(dossier.user) { saisir_source(dossier, '10') }
      end

      def detail_visible(d) = d.with_update_stream(d.user) { d.project_champ(tdc(d, 74)).visible? }

      # Détail non enregistré : project_champ le construit sur l'instance du
      # dossier, et sa condition lit Double dans champs_by_public_id_for_conditions.
      it 'évalue la condition avec la formule calculée sur les sources du tampon' do
        expect(Champ.find_by(dossier:, stable_id: 71, stream: Champ::MAIN_STREAM).read_attribute(:value)).to eq('10')
        Champ.where(dossier:, stable_id: 74).delete_all

        # Double n'est pas projeté avant : la condition lit le champ enregistré.
        expect(detail_visible(Dossier.find(dossier.id))).to be(true)
      end

      # Limite : Détail enregistré et chargé par Dossier.find (sans
      # DossierPreloader) a pour dossier une autre instance, sur le flux main ;
      # sa condition est évaluée sur cette instance. Les contrôleurs passent par
      # DossierPreloader, qui rattache tous les champs au dossier.
      it 'caractérisation : évalue la condition sur le tampon quand le dossier est préchargé (DossierPreloader)' do
        d = DossierPreloader.load_one(Dossier.find(dossier.id))
        expect(detail_visible(d)).to be(true)
      end
    end
  end
end
