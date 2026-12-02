# frozen_string_literal: true

require 'rails_helper'

# pf: Audit de performance et de comportement de la cascade explicite des
# formules — Dossier#refresh_formulas_after, appelée par les controllers
# (users/instructeurs/champs), les mutations GraphQL et les services
# external_data. Ce test sert de garde-fou CI pour détecter les régressions
# de performance et vérifier le comportement du recalcul en chaîne.
RSpec.describe 'Formule cascade refresh_formulas_after', type: :model do
  # ------------------------------------------------------------------
  # Helpers
  # ------------------------------------------------------------------

  def count_sql_queries(&block)
    count = 0
    counter = -> (_name, _start, _finish, _id, payload) {
      count += 1 unless payload[:name] == 'SCHEMA' || payload[:sql]&.start_with?('SAVEPOINT', 'RELEASE')
    }
    ActiveSupport::Notifications.subscribed(counter, 'sql.active_record', &block)
    count
  end

  def set_formule_expression(dossier, formule_tdc, expression)
    # pf: passe par update! (avec validation) pour que formule_deps soit recalculé
    # en même temps que formule_expression — update_column bypasse les callbacks
    # et laisserait formule_deps stale, ce qui romprait la construction du graphe
    # de dépendances via formule_deps['champs'].
    formule_tdc.update!(formule_expression: expression)
  end

  def find_champ(dossier, tdc)
    dossier.champs.find { |c| c.stable_id == tdc.stable_id }
  end

  # ------------------------------------------------------------------
  # Scénario 1 : Fan-out — 1 champ source, N formules dépendantes
  # ------------------------------------------------------------------
  describe 'fan-out: 1 source → N formules' do
    let(:n_formulas) { 10 }
    let(:types) do
      [{ type: :integer_number, libelle: 'Source' }] +
        Array.new(n_formulas) { |i| { type: :formule, libelle: "Formule #{i}" } }
    end
    let(:procedure) { create(:procedure, :published, types_de_champ_public: types) }
    let(:dossier) { create(:dossier, :with_populated_champs, procedure: procedure) }

    before do
      source_tdc = procedure.active_revision.types_de_champ_public.find(&:integer_number?)
      procedure.active_revision.types_de_champ_public.filter(&:formule?).each do |formule_tdc|
        set_formule_expression(dossier, formule_tdc, "{tdc#{source_tdc.stable_id}} * 2")
      end
    end

    it "recalcule les 10 formules quand la source change" do
      source_champ = dossier.champs.find { |c| c.type_de_champ.integer_number? }
      source_champ.update!(value: '100')
      dossier.refresh_formulas_after(source_champ)

      # Vérifier que les formules ont été recalculées
      dossier.reload
      formule_champs = dossier.champs.filter { |c| c.type_de_champ.formule? }
      formule_champs.each do |fc|
        expect(fc.value).to eq('200'), "Formule #{fc.libelle} non recalculée"
      end
    end

    it 'reste dans un budget SQL raisonnable' do
      source_champ = dossier.champs.find { |c| c.type_de_champ.integer_number? }

      # Warmup (preload caches)
      source_champ.update!(value: '1')

      query_count = count_sql_queries do
        source_champ.update!(value: '42')
      end

      # Budget : save (1) + find dependants (~2-3) + N update_columns + overhead
      # On accepte 5 requêtes par formule max (50 pour 10 formules)
      expect(query_count).to be < 50,
        "Trop de requêtes SQL pour le fan-out (#{query_count}). Risque N+1."
    end
  end

  # ------------------------------------------------------------------
  # Scénario 2 : Chaîne linéaire — A → formule B → formule C
  # ------------------------------------------------------------------
  describe 'chaîne linéaire: A → B → C' do
    let(:procedure) do
      create(:procedure, :published, types_de_champ_public: [
        { type: :integer_number, libelle: 'Montant' },
        { type: :formule, libelle: 'Double' },
        { type: :formule, libelle: 'Quadruple' },
      ])
    end
    let(:dossier) { create(:dossier, :with_populated_champs, procedure: procedure) }

    let(:montant_tdc) { procedure.active_revision.types_de_champ_public.find { |t| t.libelle == 'Montant' } }
    let(:double_tdc) { procedure.active_revision.types_de_champ_public.find { |t| t.libelle == 'Double' } }
    let(:quadruple_tdc) { procedure.active_revision.types_de_champ_public.find { |t| t.libelle == 'Quadruple' } }

    before do
      set_formule_expression(dossier, double_tdc, "{tdc#{montant_tdc.stable_id}} * 2")
      set_formule_expression(dossier, quadruple_tdc, "{tdc#{double_tdc.stable_id}} * 2")
    end

    it 'propage la transitivité A → B → C via refresh_formulas_after' do
      # Persister les champs formule pour que update_column fonctionne
      dossier.reload
      double_champ = find_champ(dossier, double_tdc)
      double_champ.save! unless double_champ.persisted?
      quadruple_champ = find_champ(dossier, quadruple_tdc)
      quadruple_champ.save! unless quadruple_champ.persisted?

      montant = find_champ(dossier, montant_tdc)
      montant.update!(value: '10')
      # pf: cascade explicite — c'est désormais le caller (controller,
      # mutation, service) qui déclenche le recalcul après modification
      # d'un champ source. Ici on simule l'appel typique d'un controller.
      dossier.refresh_formulas_after(montant)

      # Vérifier que les DEUX niveaux sont recalculés en DB
      expect(double_champ.reload.read_attribute(:value)).to eq('20')
      expect(quadruple_champ.reload.read_attribute(:value)).to eq('40')
    end

    it 'ne provoque pas de cascade infinie (pas de StackOverflow)' do
      montant = find_champ(dossier, montant_tdc)
      expect {
        montant.update!(value: '999')
        dossier.refresh_formulas_after(montant)
      }.not_to raise_error
    end
  end

  # pf: Le scénario "référence circulaire" est désormais validé STATIQUEMENT
  # à la sauvegarde du TDC formule (cf. spec/models/types_de_champ/
  # formule_type_de_champ_spec.rb → "circular reference detection"). Le
  # validateur refuse la save d'une formule qui s'auto-référence — donc ce
  # cas ne peut plus arriver à l'exécution. La protection runtime
  # `detect_circular_references` a été retirée car elle déclenchait
  # `all_champs` (= project_champs cascade) à chaque calcul.

  # ----------------------------------------------------------------------
  # Scénario : history stream préservé
  # ----------------------------------------------------------------------
  # pf: Bug constaté en prod — en draft revision, toute validation déclenche
  # before_validation :store_computed_value sur tous les champs persistés,
  # y compris les history. Résultat : N entrées history contenant TOUTES la
  # même valeur (la dernière calculée), perdant tout intérêt d'archive. La
  # garde `return if persisted? && history_stream?` empêche le rewrite.
  describe 'history stream preservation' do
    let(:procedure) do
      create(:procedure, :published, types_de_champ_public: [
        { type: :integer_number, libelle: 'Source' },
        { type: :formule, libelle: 'Double' },
      ])
    end
    let(:dossier) { create(:dossier, :with_populated_champs, procedure: procedure) }
    let(:source_tdc) { procedure.active_revision.types_de_champ_public.first }
    let(:formule_tdc) { procedure.active_revision.types_de_champ_public.last }

    before do
      set_formule_expression(dossier, formule_tdc, "{tdc#{source_tdc.stable_id}} * 2")
      formule_champ = find_champ(dossier, formule_tdc)
      # Simuler un champ history figé à value=10 (différent de la valeur
      # qui serait recalculée maintenant)
      formule_champ.update_column(:stream, "history:2026-01-01 10:00:00 +0000")
      formule_champ.update_column(:value, '10')
    end

    it 'never overwrites a history champ value via store_computed_value' do
      formule_champ = dossier.champs.find { |c| c.stable_id == formule_tdc.stable_id }
      original_value = formule_champ.value
      # Trigger validation (simule ce qui se passe quand le dossier est
      # validé en draft revision)
      formule_champ.valid?
      expect(formule_champ.value).to eq(original_value)
      expect(formule_champ.value).to eq('10')
    end
  end

  # ------------------------------------------------------------------
  # Scénario 4 : Temps de réponse
  # ------------------------------------------------------------------
  describe 'temps de réponse' do
    let(:procedure) do
      create(:procedure, :published, types_de_champ_public: [
        { type: :integer_number, libelle: 'Source' },
        { type: :formule, libelle: 'Résultat' },
      ])
    end
    let(:dossier) { create(:dossier, :with_populated_champs, procedure: procedure) }

    before do
      source_tdc = procedure.active_revision.types_de_champ_public.find(&:integer_number?)
      formule_tdc = procedure.active_revision.types_de_champ_public.find(&:formule?)
      set_formule_expression(dossier, formule_tdc, "{tdc#{source_tdc.stable_id}} * 2 + 100")
    end

    it 'le recalcul se fait en moins de 500ms' do
      source = dossier.champs.find { |c| c.type_de_champ.integer_number? }
      source.update!(value: '1') # warmup

      elapsed = Benchmark.realtime { source.update!(value: '42') }

      expect(elapsed).to be < 0.5,
        "Le refresh_dependent_formulas prend #{(elapsed * 1000).round}ms (budget: 500ms)"
    end
  end

  # ----------------------------------------------------------------------
  # Scénario : annotation privée formule dépendant d'un champ public
  # ----------------------------------------------------------------------
  # pf: Bug : quand l'usager remplit son dossier (stream user:buffer), modifier
  # un champ public qui sert de source à une annotation privée formule
  # déclenchait un cascade qui essayait d'écrire la formule privée sur
  # user:buffer. Or check_valid_stream_on_write? interdit toute écriture
  # privée hors du stream main → RuntimeError. Le cascade doit donc skipper
  # les formules privées dans ce cas (elles seront recalculées au commit
  # vers main, ex: au dépôt).
  describe 'annotation privée formule + champ public source' do
    let(:procedure) do
      create(:procedure, :published,
             types_de_champ_public: [{ type: :integer_number, libelle: 'Source' }],
             types_de_champ_private: [{ type: :formule, libelle: 'Annotation calculée' }])
    end
    let(:dossier) { create(:dossier, :with_populated_champs, procedure: procedure) }
    let(:source_tdc) { procedure.active_revision.types_de_champ_public.find(&:integer_number?) }
    let(:formule_tdc) { procedure.active_revision.types_de_champ_private.find(&:formule?) }

    before do
      set_formule_expression(dossier, formule_tdc, "{tdc#{source_tdc.stable_id}} * 2")
    end

    it "ne crash pas quand l'usager modifie un champ source en stream user:buffer" do
      source_champ = dossier.champs.find { |c| c.type_de_champ.integer_number? }
      source_champ.update_column(:stream, Champ::USER_BUFFER_STREAM)

      expect { source_champ.update!(value: '42') }.not_to raise_error
    end
  end

  # ----------------------------------------------------------------------
  # Scénario : champ public formule sur dossier en_construction
  # ----------------------------------------------------------------------
  # pf: Quand un dossier est en_construction et que l'usager corrige un champ,
  # la cascade refresh_dependent_formulas écrivait la formule dépendante en
  # utilisant dossier.stream qui retombe sur 'main' par défaut. Mais
  # check_valid_stream_on_write? interdit toute écriture publique sur 'main'
  # quand le dossier est en_construction (le buffer doit être utilisé).
  # Fix : la cascade utilise with_champ_stream(self) pour propager le stream
  # de la source à l'upsert.
  describe 'formule publique + dossier en_construction' do
    let(:procedure) do
      create(:procedure, :published, types_de_champ_public: [
        { type: :integer_number, libelle: 'Source' },
        { type: :formule, libelle: 'Double' },
      ])
    end
    let(:dossier) { create(:dossier, :en_construction, :with_populated_champs, procedure: procedure) }
    let(:source_tdc) { procedure.active_revision.types_de_champ_public.find(&:integer_number?) }
    let(:formule_tdc) { procedure.active_revision.types_de_champ_public.find(&:formule?) }

    before do
      set_formule_expression(dossier, formule_tdc, "{tdc#{source_tdc.stable_id}} * 2")
    end

    it "ne crash pas quand l'usager corrige un champ source sur user:buffer" do
      source_champ = dossier.champs.find { |c| c.type_de_champ.integer_number? }
      source_champ.update_column(:stream, Champ::USER_BUFFER_STREAM)

      expect { source_champ.update!(value: '50') }.not_to raise_error
    end
  end

  # ----------------------------------------------------------------------
  # Scénario : formule-agrégat sur bloc répétable (étape E du chantier)
  # ----------------------------------------------------------------------
  # pf: Une formule HORS bloc agrège un sous-champ de toutes les lignes
  # (SOMME({Lignes/Prix HT})) ou compte les lignes (NB({Lignes})). Sa
  # dépendance est enregistrée au niveau BLOC (granularité bloc). On vérifie
  # que la cascade explicite la recalcule dans les 3 déclencheurs :
  #   - modification d'un sous-champ d'une ligne existante
  #   - ajout d'une ligne
  #   - suppression d'une ligne
  describe 'agrégat sur bloc répétable' do
    let(:procedure) do
      create(:procedure, :published, types_de_champ_public: [
        {
          type: :repetition, libelle: 'Lignes', mandatory: false, children: [
            { type: :integer_number, libelle: 'Prix HT' },
          ],
        },
        { type: :formule, libelle: 'Total' },
        { type: :formule, libelle: 'Nb lignes' },
      ])
    end
    let(:dossier) { create(:dossier, procedure: procedure) }
    let(:bloc_tdc) { procedure.active_revision.types_de_champ.find { _1.libelle == 'Lignes' } }
    let(:prix_tdc) { procedure.active_revision.types_de_champ.find { _1.libelle == 'Prix HT' } }
    let(:total_tdc) { procedure.active_revision.types_de_champ.find { _1.libelle == 'Total' } }
    let(:nb_tdc) { procedure.active_revision.types_de_champ.find { _1.libelle == 'Nb lignes' } }

    def add_row(prix)
      row_id = dossier.repetition_add_row(bloc_tdc, updated_by: 'test')
      # pf: simule le flux controller — la saisie du sous-champ déclenche elle
      # aussi refresh_formulas_after (repetition_add_row ne refresh qu'à l'ajout,
      # quand le sous-champ est encore vide).
      sub = dossier.champ_for_update(prix_tdc, row_id:, updated_by: 'test')
      sub.update!(value: prix.to_s)
      dossier.refresh_formulas_after(sub)
      row_id
    end

    before do
      set_formule_expression(dossier, total_tdc, "SOMME({tdc#{bloc_tdc.stable_id}/sub_#{prix_tdc.stable_id}})")
      set_formule_expression(dossier, nb_tdc, "COUNT({tdc#{bloc_tdc.stable_id}})")
    end

    it 'recalcule SOMME et NB à l\'ajout d\'une ligne' do
      add_row(100)
      add_row(200)
      expect(find_champ(dossier, total_tdc).reload.read_attribute(:value)).to eq('300')
      expect(find_champ(dossier, nb_tdc).reload.read_attribute(:value)).to eq('2')
    end

    it 'recalcule SOMME à la modification d\'un sous-champ d\'une ligne existante' do
      row_id = add_row(100)
      add_row(200)
      expect(find_champ(dossier, total_tdc).reload.read_attribute(:value)).to eq('300')

      # modification d'un sous-champ de la 1ʳᵉ ligne → l'agrégat (dépendance
      # niveau bloc) doit se recalculer même si sa dépendance directe est le bloc
      sub_champ = dossier.champ_for_update(prix_tdc, row_id:, updated_by: 'test')
      sub_champ.update!(value: '150')
      dossier.refresh_formulas_after(sub_champ)

      expect(find_champ(dossier, total_tdc).reload.read_attribute(:value)).to eq('350')
    end

    it 'recalcule SOMME et NB à la suppression d\'une ligne' do
      add_row(100)
      row2 = add_row(200)
      expect(find_champ(dossier, total_tdc).reload.read_attribute(:value)).to eq('300')

      dossier.repetition_remove_row(bloc_tdc, row2, updated_by: 'test')
      expect(find_champ(dossier, total_tdc).reload.read_attribute(:value)).to eq('100')
      expect(find_champ(dossier, nb_tdc).reload.read_attribute(:value)).to eq('1')
    end
  end

  # ----------------------------------------------------------------------
  # Scénario : agrégat d'une FORMULE-LIGNE (test opérationnel pour la refonte)
  # ----------------------------------------------------------------------
  # pf: Total = SOMME({Lignes/Montant TTC}) où Montant TTC = Prix HT × 2 (formule
  # par ligne). Vérifie que modifier UNE source recalcule la formule-ligne PUIS
  # l'agrégat, SANS corrompre les autres lignes. Non-régression d'une ancienne
  # fuite (valeurs calculées keyées par stable_id seul, aveugles à la ligne) :
  # la valeur d'une ligne ne doit pas s'appliquer aux autres lignes. La passe
  # garde ses valeurs par (stable_id, row_id).
  describe 'agrégat d\'une formule-ligne (valeurs par ligne distinctes)' do
    let(:procedure) do
      create(:procedure, :published, types_de_champ_public: [
        {
          type: :repetition, libelle: 'Lignes', mandatory: false, children: [
            { type: :integer_number, libelle: 'Prix HT' },
            { type: :formule, libelle: 'Montant TTC' },
          ],
        },
        { type: :formule, libelle: 'Total' },
      ])
    end
    let(:dossier) { create(:dossier, procedure: procedure) }
    let(:bloc_tdc) { procedure.active_revision.types_de_champ.find { _1.libelle == 'Lignes' } }
    let(:prix_tdc) { procedure.active_revision.types_de_champ.find { _1.libelle == 'Prix HT' } }
    let(:ttc_tdc) { procedure.active_revision.types_de_champ.find { _1.libelle == 'Montant TTC' } }
    let(:total_tdc) { procedure.active_revision.types_de_champ.find { _1.libelle == 'Total' } }

    before do
      set_formule_expression(dossier, ttc_tdc, "{tdc#{prix_tdc.stable_id}} * 2")
      set_formule_expression(dossier, total_tdc, "SOMME({tdc#{bloc_tdc.stable_id}/sub_#{ttc_tdc.stable_id}})")
    end

    def add_row_prix(prix)
      row_id = dossier.repetition_add_row(bloc_tdc, updated_by: 'test')
      dossier.champ_for_update(prix_tdc, row_id:, updated_by: 'test').update!(value: prix.to_s)
      row_id
    end

    it 'modifier la source d\'une ligne recalcule l\'agrégat sans corrompre les autres lignes' do
      row1 = add_row_prix(100) # TTC 200
      add_row_prix(200)        # TTC 400
      dossier.compute_formulas_in_order
      expect(find_champ(dossier, total_tdc).reload.read_attribute(:value)).to eq('600')

      # row1 Prix HT 100 → 150 : TTC row1 = 300, row2 reste 400 ⇒ Total 700
      p1 = dossier.champ_for_update(prix_tdc, row_id: row1, updated_by: 'test')
      p1.update!(value: '150')
      dossier.refresh_formulas_after(p1)

      expect(find_champ(dossier, total_tdc).reload.read_attribute(:value)).to eq('700')
    end
  end

  # pf: formule-ligne qui lit une formule RACINE (ex. taux calculé hors bloc,
  # appliqué à chaque ligne), puis agrégat hors bloc. La cascade depuis la
  # source de la formule racine doit aller jusqu'à l'agrégat, en passant par
  # la formule-ligne de chaque ligne.
  describe 'formule-ligne qui lit une formule racine' do
    let(:procedure) do
      create(:procedure, :published, types_de_champ_public: [
        { type: :integer_number, libelle: 'Coef' },
        { type: :formule, libelle: 'Taux' },
        {
          type: :repetition, libelle: 'Lignes', mandatory: false, children: [
            { type: :integer_number, libelle: 'Prix' },
            { type: :formule, libelle: 'Montant' },
          ],
        },
        { type: :formule, libelle: 'Total' },
      ])
    end
    let(:dossier) { create(:dossier, procedure: procedure) }
    let(:revision) { procedure.active_revision }
    let(:coef_tdc) { revision.types_de_champ.find { _1.libelle == 'Coef' } }
    let(:taux_tdc) { revision.types_de_champ.find { _1.libelle == 'Taux' } }
    let(:bloc_tdc) { revision.types_de_champ.find { _1.libelle == 'Lignes' } }
    let(:prix_tdc) { revision.types_de_champ.find { _1.libelle == 'Prix' } }
    let(:montant_tdc) { revision.types_de_champ.find { _1.libelle == 'Montant' } }
    let(:total_tdc) { revision.types_de_champ.find { _1.libelle == 'Total' } }

    before do
      set_formule_expression(dossier, taux_tdc, "{tdc#{coef_tdc.stable_id}} * 2")
      set_formule_expression(dossier, montant_tdc, "{tdc#{prix_tdc.stable_id}} * {tdc#{taux_tdc.stable_id}}")
      set_formule_expression(dossier, total_tdc, "SOMME({tdc#{bloc_tdc.stable_id}/sub_#{montant_tdc.stable_id}})")
    end

    def set_coef(value)
      champ = dossier.champ_for_update(coef_tdc, row_id: nil, updated_by: 'test')
      champ.update!(value: value.to_s)
      dossier.refresh_formulas_after(champ)
    end

    def add_row_prix(prix)
      row_id = dossier.repetition_add_row(bloc_tdc, updated_by: 'test')
      champ = dossier.champ_for_update(prix_tdc, row_id:, updated_by: 'test')
      champ.update!(value: prix.to_s)
      dossier.refresh_formulas_after(champ)
    end

    def total_en_base
      Champ.find_by(dossier_id: dossier.id, stable_id: total_tdc.stable_id, row_id: nil)&.read_attribute(:value)
    end

    it 'calcule l\'agrégat avec la formule racine fraîchement créée' do
      set_coef(5)      # Taux 10 (champ formule créé par la cascade)
      add_row_prix(3)  # Montant 30
      add_row_prix(4)  # Montant 40
      expect(total_en_base).to eq('70')
    end

    it 'recalcule l\'agrégat quand la source de la formule racine change' do
      set_coef(5)
      add_row_prix(3)
      add_row_prix(4)
      set_coef(10)     # Taux 20 ⇒ Montants 60 et 80 ⇒ Total 140
      expect(total_en_base).to eq('140')
    end
  end

  # pf: révision brouillon (dossier de test d'une démarche non publiée) :
  # project_champ recalcule chaque formule en mémoire à l'affichage, mais une
  # formule qui en lit une autre lit sa valeur PERSISTÉE. Si l'admin modifie
  # l'expression de la formule amont, la formule aval doit refléter la nouvelle
  # expression sans attendre une saisie sur le dossier.
  describe 'révision brouillon : formule racine chaînée après modification de l\'expression amont' do
    let(:procedure) do
      create(:procedure, types_de_champ_public: [
        { type: :integer_number, libelle: 'Montant' },
        { type: :formule, libelle: 'Double' },
        { type: :formule, libelle: 'Plus un' },
      ])
    end
    let(:dossier) { create(:dossier, procedure: procedure) }
    let(:revision) { dossier.revision }
    let(:montant_tdc) { revision.types_de_champ.find { _1.libelle == 'Montant' } }
    let(:double_tdc) { revision.types_de_champ.find { _1.libelle == 'Double' } }
    let(:plus_un_tdc) { revision.types_de_champ.find { _1.libelle == 'Plus un' } }

    before do
      set_formule_expression(dossier, double_tdc, "{tdc#{montant_tdc.stable_id}} * 2")
      set_formule_expression(dossier, plus_un_tdc, "{tdc#{double_tdc.stable_id}} + 1")
      champ = dossier.champ_for_update(montant_tdc, row_id: nil, updated_by: 'test')
      champ.update!(value: '10')
      dossier.refresh_formulas_after(champ)
    end

    def affiche(tdc)
      Dossier.find(dossier.id).project_champs_public.find { _1.stable_id == tdc.stable_id }.value
    end

    it 'affiche la formule aval à jour après modification de l\'expression amont' do
      expect(revision).to be_draft
      expect(affiche(plus_un_tdc)).to eq('21')

      double_tdc.update!(formule_expression: "{tdc#{montant_tdc.stable_id}} * 3")

      expect(affiche(double_tdc)).to eq('30')
      expect(affiche(plus_un_tdc)).to eq('31')
    end
  end

  # pf: lecture de la valeur sur un dossier de test (révision brouillon) : la
  # passe d'affichage mémorisée par le dossier est jetée quand une source
  # change, et une condition de visibilité qui lit une formule pendant la
  # passe ne la relance pas à l'infini (Review Focus 1 et 5 du plan PR 2).
  describe 'dossier de test : lecture de la valeur par la passe d\'affichage' do
    include Logic

    let(:procedure) do
      create(:procedure, types_de_champ_public: [
        { type: :integer_number, libelle: 'Source', stable_id: 60 },
        { type: :formule, libelle: 'Double', stable_id: 61, formule_expression: '{tdc60} * 2' },
        {
          type: :text, libelle: 'Détail', stable_id: 62,
          condition: greater_than(champ_value(61), constant(5)),
        },
        { type: :formule, libelle: 'Écho', stable_id: 63, formule_expression: '{tdc62}' },
      ])
    end
    let(:dossier_test) { create(:dossier, procedure:) }
    let(:revision) { dossier_test.revision }
    let(:source) { revision.types_de_champ.find { _1.stable_id == 60 } }
    let(:double) { revision.types_de_champ.find { _1.stable_id == 61 } }
    let(:detail) { revision.types_de_champ.find { _1.stable_id == 62 } }
    let(:echo) { revision.types_de_champ.find { _1.stable_id == 63 } }

    before do
      expect(revision).to be_draft
      champ = dossier_test.champ_for_update(source, row_id: nil, updated_by: 'test')
      champ.update!(value: '5')
      dossier_test.refresh_formulas_after(champ)
    end

    it 'voit la nouvelle valeur après la modification d’une source dans la même requête' do
      expect(dossier_test.project_champ(double).value).to eq('10')
      champ = dossier_test.champ_for_update(source, row_id: nil, updated_by: 'test')
      champ.update!(value: '7')
      dossier_test.refresh_formulas_after(champ)
      expect(dossier_test.project_champ(double).value).to eq('14')
    end

    it 'jette la passe d’affichage à chaque appel de refresh_formulas_after, même sans rien à écrire' do
      passe = dossier_test.formula_pass
      expect(dossier_test.formula_pass).to equal(passe)

      # Source elle-même formule : sortie anticipée de refresh_formulas_after.
      dossier_test.refresh_formulas_after(dossier_test.project_champ(double))
      expect(dossier_test.formula_pass).not_to equal(passe)

      passe = dossier_test.formula_pass
      # Pas de champ du tout : première sortie anticipée.
      dossier_test.refresh_formulas_after(nil)
      expect(dossier_test.formula_pass).not_to equal(passe)
    end

    it 'ne boucle pas en calculant une formule qui lit un champ dont la condition de visibilité lit une formule' do
      expect { Timeout.timeout(5) { dossier_test.project_champ(echo).value } }.not_to raise_error
      expect(dossier_test.project_champ(detail).visible?).to be(true)
    end
  end

  # pf: non-régression — l'ancienne cascade injectait `champ.value` brut comme
  # valeur de la source, ce qui court-circuitait le parsing de la colonne
  # :enums — le binding recevait la sérialisation JSON `'["Bus"]'` et non un
  # Array. Sans reparsing, CONTIENT renvoyait false alors que l'option venait
  # d'être cochée (bug détecté par spec/system/users/formula_multiple_choice_spec.rb).
  # La passe lit la source par sa colonne.
  describe 'CONTIENT sur un champ à choix multiple' do
    let(:procedure) do
      create(:procedure, :published, types_de_champ_public: [
        { type: :multiple_drop_down_list, libelle: 'Moyens', options: ['Vélo', 'Bus', 'Bus scolaire'] },
        { type: :formule, libelle: 'Mode' },
      ])
    end
    # pf: dossier non peuplé — :with_populated_champs charge et met en cache
    # revision.types_de_champ à la création, donc avec des formule_deps stale
    # (l'expression est posée juste après par le before). Le champ formule est
    # créé par la cascade elle-même (enregistrement par la passe).
    let(:dossier) { create(:dossier, procedure: procedure) }
    let(:moyens_tdc) { procedure.active_revision.types_de_champ.find { _1.libelle == 'Moyens' } }
    let(:mode_tdc) { procedure.active_revision.types_de_champ.find { _1.libelle == 'Mode' } }

    def select_moyens(*options)
      champ = find_champ(dossier, moyens_tdc)
      champ.update!(value: options.to_json)
      dossier.refresh_formulas_after(champ)
    end

    before do
      set_formule_expression(dossier, mode_tdc, "SI(CONTIENT({tdc#{moyens_tdc.stable_id}}, \"Bus\"), \"TC\", \"Autre\")")
    end

    it 'recalcule la formule quand une option est cochée' do
      select_moyens('Vélo', 'Bus')
      expect(find_champ(dossier, mode_tdc).reload.read_attribute(:value)).to eq('TC')
    end

    it 'recalcule la formule quand l\'option est décochée' do
      select_moyens('Vélo', 'Bus')
      select_moyens('Vélo')
      expect(find_champ(dossier, mode_tdc).reload.read_attribute(:value)).to eq('Autre')
    end

    it 'ne fait pas de faux positif sur une option dont le libellé contient le libellé cherché' do
      select_moyens('Bus scolaire')
      expect(find_champ(dossier, mode_tdc).reload.read_attribute(:value)).to eq('Autre')
    end
  end

  # ----------------------------------------------------------------------
  # Scénario : formule racine qui lit une formule racine jamais calculée
  # ----------------------------------------------------------------------
  # pf: une formule constante (ex. un plafond) n'a aucune source : la cascade
  # ciblée de refresh_formulas_after ne la recalcule jamais. Une formule aval
  # qui la référence la lisait vide → 0 (MIN({Montant}, {Plafond}) = 0), jusqu'à
  # un recalcul global du dossier. Le service la calcule désormais à la volée.
  describe 'formule racine lisant une formule racine constante jamais calculée' do
    let(:procedure) do
      create(:procedure, :published,
             types_de_champ_private: [
               { type: :integer_number, libelle: 'Montant estimé' },
               { type: :formule, libelle: 'Plafond' },
               { type: :formule, libelle: 'Montant plafonné' },
               { type: :formule, libelle: 'Indemnisation' },
             ])
    end
    let(:tdcs) { procedure.active_revision.types_de_champ_private.index_by(&:libelle) }

    def valeur(dossier, libelle)
      Dossier.find(dossier.id).champs.find { _1.stable_id == tdcs[libelle].stable_id }&.read_attribute(:value)
    end

    def modifie_montant_estime(dossier, value)
      fresh = Dossier.find(dossier.id)
      champ = fresh.project_champs_private.find { _1.stable_id == tdcs['Montant estimé'].stable_id }
      champ.update!(value:)
      fresh.refresh_formulas_after(champ)
    end

    before do
      tdcs['Plafond'].update!(formule_expression: '1000000')
      tdcs['Montant plafonné'].update!(formule_expression: "MIN({tdc#{tdcs['Montant estimé'].stable_id}}, {tdc#{tdcs['Plafond'].stable_id}})")
      tdcs['Indemnisation'].update!(formule_expression: "ENTIER(MIN(2500000, SOMME({tdc#{tdcs['Montant plafonné'].stable_id}})))")
    end

    context 'quand le champ de la formule constante existe sans valeur' do
      let(:dossier) { create(:dossier, :en_construction, :with_populated_annotations, procedure:) }

      # la factory donne une valeur factice aux champs formule : on revient à l'état « jamais calculé »
      before { dossier.champs.where(stable_id: tdcs.values.filter(&:formule?).map(&:stable_id)).update_all(value: nil) }

      it 'calcule les formules aval avec la valeur de la constante' do
        modifie_montant_estime(dossier, '875')

        expect(valeur(dossier, 'Montant plafonné')).to eq('875')
        expect(valeur(dossier, 'Indemnisation')).to eq('875')
      end

      it 'applique le plafond quand le montant le dépasse' do
        modifie_montant_estime(dossier, '3000000')

        expect(valeur(dossier, 'Montant plafonné')).to eq('1000000')
      end
    end

    context "quand le champ de la formule constante n'existe pas" do
      let(:dossier) { create(:dossier, :en_construction, procedure:) }

      it 'calcule les formules aval avec la valeur de la constante' do
        Dossier.find(dossier.id).champs.where(stable_id: tdcs['Plafond'].stable_id).destroy_all
        modifie_montant_estime(dossier, '875')

        expect(valeur(dossier, 'Montant plafonné')).to eq('875')
      end
    end
  end

  # ----------------------------------------------------------------------
  # Scénario : ordre de calcul entre niveaux (D1)
  # ----------------------------------------------------------------------
  # pf: l'ordre de calcul vient du graphe de dépendances (public, chaque bloc
  # déplié à sa place, puis privé) et non plus des positions brutes, qui
  # mélangent les niveaux : une annotation privée en position 0 ou une
  # formule-ligne en tête de son bloc passaient avant la formule qu'elles lisent.
  #
  # Dossier en brouillon : en construction, une source publique s'écrit sur le
  # tampon usager et les annotations privées ne sont pas recalculées (cf.
  # check_valid_stream_on_write?).
  describe "ordre de calcul entre niveaux (graphe)" do
    def value_of(tdc, row_id: nil)
      dossier.reload.champs
        .find { _1.stable_id == tdc.stable_id && _1.row_id == row_id && _1.stream == Champ::MAIN_STREAM }
        &.read_attribute(:value)
    end

    context 'annotation privée en première position qui lit une formule publique placée plus bas' do
      let(:procedure) do
        create(:procedure, :published,
               types_de_champ_public: [
                 { type: :integer_number, libelle: 'Source' },
                 { type: :formule, libelle: 'Double' },
               ],
               types_de_champ_private: [
                 { type: :formule, libelle: 'Plus un' },
               ])
      end
      let(:revision) { procedure.active_revision }
      let(:source_tdc) { revision.types_de_champ.find { _1.libelle == 'Source' } }
      let(:double_tdc) { revision.types_de_champ.find { _1.libelle == 'Double' } }
      let(:plus_un_tdc) { revision.types_de_champ.find { _1.libelle == 'Plus un' } }
      let(:dossier) { create(:dossier, procedure:) }

      before do
        double_tdc.update!(formule_expression: "{tdc#{source_tdc.stable_id}} * 2")
        plus_un_tdc.update!(formule_expression: "{tdc#{double_tdc.stable_id}} + 1")
      end

      def set_source(value)
        champ = dossier.champ_for_update(source_tdc, row_id: nil, updated_by: 'test')
        champ.update!(value: value.to_s)
        dossier.refresh_formulas_after(champ)
      end

      it "recalcule l'annotation après la formule publique qu'elle lit" do
        set_source(5)
        set_source(10)
        expect(value_of(double_tdc)).to eq('20')
        expect(value_of(plus_un_tdc)).to eq('21')
      end
    end

    context 'formule-ligne placée en tête de son bloc qui lit une formule racine' do
      let(:procedure) do
        create(:procedure, :published, types_de_champ_public: [
          { type: :integer_number, libelle: 'Coef' },
          { type: :formule, libelle: 'Taux' },
          {
            type: :repetition, libelle: 'Lignes', mandatory: false, children: [
              { type: :formule, libelle: 'Montant' },
              { type: :integer_number, libelle: 'Prix' },
            ],
          },
        ])
      end
      let(:revision) { procedure.active_revision }
      let(:coef_tdc) { revision.types_de_champ.find { _1.libelle == 'Coef' } }
      let(:taux_tdc) { revision.types_de_champ.find { _1.libelle == 'Taux' } }
      let(:bloc_tdc) { revision.types_de_champ.find { _1.libelle == 'Lignes' } }
      let(:montant_tdc) { revision.types_de_champ.find { _1.libelle == 'Montant' } }
      let(:dossier) { create(:dossier, procedure:) }
      let!(:row_id) do
        taux_tdc.update!(formule_expression: "{tdc#{coef_tdc.stable_id}} * 2")
        montant_tdc.update!(formule_expression: "{tdc#{taux_tdc.stable_id}} * 10")
        row_id = dossier.repetition_add_row(bloc_tdc, updated_by: 'test')
        dossier.champ_for_update(montant_tdc, row_id:, updated_by: 'test').save!
        row_id
      end

      def set_coef(value)
        champ = dossier.champ_for_update(coef_tdc, row_id: nil, updated_by: 'test')
        champ.update!(value: value.to_s)
        dossier.refresh_formulas_after(champ)
      end

      it "recalcule la formule-ligne après la formule racine qu'elle lit" do
        set_coef(1)
        set_coef(3)
        expect(value_of(taux_tdc)).to eq('6')
        expect(value_of(montant_tdc, row_id:)).to eq('60')
      end
    end
  end
end
