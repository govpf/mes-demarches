# frozen_string_literal: true

describe FormulaPass do
  let(:procedure) do
    create(:procedure, :published,
      types_de_champ_public: [
        { type: :integer_number, libelle: 'Coef' },
        { type: :formule, libelle: 'Taux' },
        {
          type: :repetition, libelle: 'Lignes', mandatory: false, children: [
            { type: :integer_number, libelle: 'Prix' },
            { type: :formule, libelle: 'Montant' },
            { type: :formule, libelle: 'Net' },
          ],
        },
        { type: :formule, libelle: 'Total' },
        { type: :formule, libelle: 'Constante' },
        { type: :formule, libelle: 'Nb' },
      ],
      types_de_champ_private: [
        { type: :formule, libelle: 'Annot' },
        { type: :formule, libelle: 'Agrégat privé' },
      ])
  end
  let(:revision) { procedure.active_revision }

  def tdc(libelle) = revision.types_de_champ.find { _1.libelle == libelle }
  def ref(libelle) = "{tdc#{tdc(libelle).stable_id}}"

  let(:coef) { tdc('Coef') }
  let(:taux) { tdc('Taux') }
  let(:bloc) { tdc('Lignes') }
  let(:prix) { tdc('Prix') }
  let(:montant) { tdc('Montant') }
  let(:net) { tdc('Net') }
  let(:total) { tdc('Total') }
  let(:constante) { tdc('Constante') }
  let(:annot) { tdc('Annot') }
  let(:nb) { tdc('Nb') }
  let(:agregat_prive) { tdc('Agrégat privé') }

  let(:row_ids) { [] }
  let(:row_1) { row_ids.first }
  let(:row_2) { row_ids.second }

  # pf: expressions posées avant la création du dossier (la factory partage
  # l'instance de la révision active).
  let(:dossier) do
    set_expression(taux, "#{ref('Coef')} * 2")
    set_expression(montant, "#{ref('Prix')} * #{ref('Taux')}")
    set_expression(net, "#{ref('Montant')} + 1")
    set_expression(total, "SOMME({tdc#{bloc.stable_id}/sub_#{net.stable_id}})")
    set_expression(constante, '100')
    set_expression(annot, "#{ref('Total')} + #{ref('Constante')}")
    set_expression(nb, "NB(#{ref('Lignes')})")
    set_expression(agregat_prive, "SOMME({tdc#{bloc.stable_id}/sub_#{net.stable_id}})")

    created = create(:dossier, procedure:)
    created.repetition_row_ids(bloc).each { created.repetition_remove_row(bloc, _1, updated_by: 'test') }
    remplir(created, coef, nil, '3')
    [10, 20].each do |valeur|
      row_id = created.repetition_add_row(bloc, updated_by: 'test')
      remplir(created, prix, row_id, valeur.to_s)
      row_ids << row_id
    end
    Champ.where(dossier_id: created.id, type: 'Champs::FormuleChamp').delete_all
    Dossier.find(created.id)
  end

  def set_expression(type_de_champ, expression)
    type_de_champ.update!(formule_expression: expression)
  end

  def remplir(target, type_de_champ, row_id, value)
    target.champ_for_update(type_de_champ, row_id:, updated_by: 'test').update!(value:)
  end

  def enregistrer(type_de_champ, row_id, value)
    dossier.champ_for_update(type_de_champ, row_id:, updated_by: 'test').update_columns(value:)
  end

  def recharger = Dossier.find(dossier.id)

  def formule(type_de_champ, row_id = nil, on: dossier)
    type_de_champ.build_champ(dossier: on, row_id:, stream: on.stream)
  end

  it 'part d’un dossier sans aucun champ formule enregistré' do
    expect(dossier.champs.filter { _1.type_de_champ.formule? }).to be_empty
    expect(dossier.repetition_row_ids(bloc)).to eq(row_ids.sort)
  end

  it 'calcule toute la chaîne sans aucun champ formule enregistré' do
    pass = described_class.new(dossier)
    expect(pass.value_for(formule(taux))).to eq('6')
    expect(pass.value_for(formule(net, row_1))).to eq('61')
    expect(pass.value_for(formule(net, row_2))).to eq('121')
    expect(pass.value_for(formule(total))).to eq('182')
    expect(pass.value_for(formule(annot))).to eq('282')
  end

  it "n'enregistre rien" do
    dossier
    expect { described_class.new(dossier).value_for(formule(total)) }.not_to change(Champ, :count)
  end

  it 'ne construit le graphe et le résolveur qu’une fois' do
    dossier
    expect(FormulaColumnResolver).to receive(:new).once.and_call_original
    pass = described_class.new(dossier)
    expect(dossier.revision).to receive(:formula_graph).never
    pass.value_for(formule(total))
    pass.value_for(formule(annot))
  end

  it 'ne recalcule pas une formule déjà dans l’accumulateur' do
    pass = described_class.new(dossier)
    pass.value_for(formule(total))
    expect_any_instance_of(FormulaCalculationService).not_to receive(:evaluate)
    pass.value_for(formule(annot))
  end

  it 'lit la valeur en base d’une formule hors accumulateur quand elle existe' do
    enregistrer(taux, nil, '999')
    expect(described_class.new(dossier).compute(formule(montant, row_1))).to eq('9990')
  end

  it 'calcule à la demande une formule amont hors accumulateur et sans valeur en base' do
    pass = described_class.new(dossier)
    expect(pass.compute(formule(net, row_2))).to eq('121')
  end

  # pf: une division par zéro rend nil (Dentaku échoue en silence, affiché
  # « — ») ; une référence introuvable rend « Erreur : … ». Dans les deux cas
  # l'aval est calculé avec cette valeur et la passe continue.
  context 'quand une formule de la chaîne est en erreur' do
    def passe_avec_taux(expression)
      dossier
      # pf: sans validation, pour poser une référence introuvable
      taux.formule_expression = expression
      taux.save!(validate: false)
      rechargé = recharger
      [described_class.new(rechargé), rechargé]
    end

    it 'continue après une division par zéro' do
      pass, rechargé = passe_avec_taux("#{ref('Coef')} / 0")
      expect(pass.value_for(formule(taux, on: rechargé))).to be_nil
      expect(pass.value_for(formule(net, row_1, on: rechargé))).to eq('1')
      expect(pass.value_for(formule(constante, on: rechargé))).to eq('100')
    end

    it 'continue après une référence introuvable' do
      pass, rechargé = passe_avec_taux('{tdc999999} * 2')
      expect(pass.value_for(formule(taux, on: rechargé))).to start_with('Erreur')
      # Taux en erreur se type à 0 : Montant = 0, Net = 1 par ligne, Total = 2.
      expect(pass.value_for(formule(total, on: rechargé))).to eq('2')
      expect(pass.value_for(formule(constante, on: rechargé))).to eq('100')
    end
  end

  describe FormulaPass::Scope do
    it 'refuse written_at hors du rattrapage' do
      expect { FormulaPass::Scope.new(reason: :all, written_at: Time.zone.now) }.to raise_error(ArgumentError)
      expect { FormulaPass::Scope.new(reason: :backfill, written_at: Time.zone.now) }.not_to raise_error
    end
  end

  describe '#stale?' do
    it 'est fausse tant que le dossier ne change pas' do
      expect(described_class.new(dossier).stale?).to be(false)
    end

    it 'devient vraie quand le dossier vide son cache de champs' do
      pass = described_class.new(dossier)
      dossier.send(:reset_champs_cache)
      expect(pass.stale?).to be(true)
    end

    it 'devient vraie quand le dossier change de flux, cache de champs intact' do
      pass = described_class.new(dossier)
      allow(dossier).to receive(:stream).and_return(Champ::USER_BUFFER_STREAM)
      expect(pass.stale?).to be(true)
    end
  end

  # pf: points d'entrée du dossier (DossierFormulaRefreshConcern) : chaque
  # recalcul passe par FormulaPass#run, qui enregistre les formules du
  # périmètre, formules-ligne comprises.
  describe 'enregistrement par les points d’entrée du dossier' do
    # pf: dossier créé d'abord (ses lignes alimentent row_1 / row_2).
    before { dossier }

    def en_base_champ(type_de_champ, row_id = nil, stream: Champ::MAIN_STREAM)
      Champ.find_by(dossier_id: dossier.id, stable_id: type_de_champ.stable_id, row_id:, stream:)
    end

    def en_base(type_de_champ, row_id = nil) = en_base_champ(type_de_champ, row_id)&.read_attribute(:value)

    def valeur(type_de_champ, row_id = nil, stream:)
      en_base_champ(type_de_champ, row_id, stream:)&.read_attribute(:value)
    end

    def set_value(type_de_champ, row_id, value) = remplir(dossier, type_de_champ, row_id, value.to_s)

    def champ(type_de_champ, row_id = nil) = dossier.champ_for_update(type_de_champ, row_id:, updated_by: 'test')

    it 'enregistre les formules-ligne après la saisie d’un sous-champ' do
      set_value(prix, row_1, 50)
      dossier.refresh_formulas_after(champ(prix, row_1))
      expect(en_base(montant, row_1)).to eq('300')
      expect(en_base(net, row_1)).to eq('301')
      expect(en_base(total)).to eq('422') # 301 + 121
      expect(en_base(annot)).to eq('522')
    end

    it 'crée les formules de la nouvelle ligne à l’ajout' do
      row_3 = dossier.repetition_add_row(bloc, updated_by: 'test')
      expect(en_base(montant, row_3)).to eq('0')
      expect(en_base(net, row_3)).to eq('1')
      expect(en_base(total)).to eq('183')
    end

    it 'recalcule l’agrégat à la suppression d’une ligne sans créer de champ pour elle' do # focus 3
      dossier.compute_formulas_in_order
      expect { dossier.repetition_remove_row(bloc, row_2, updated_by: 'test') }
        .not_to change { Champ.where(row_id: row_2).count }
      expect(en_base(total)).to eq('61')
    end

    it 'compte zéro ligne sur un bloc vidé' do # focus 3
      [row_1, row_2].each { dossier.repetition_remove_row(bloc, _1, updated_by: 'test') }
      expect(en_base(nb)).to eq('0')
    end

    it 'crée toutes les formules, formules-ligne comprises, au calcul initial' do
      dossier.compute_initial_formulas
      expect(Champ.where(dossier:, stable_id: [montant, net].map(&:stable_id)).count).to eq(4)
    end

    it 'annotation privée qui agrège un bloc public' do
      dossier.compute_formulas_in_order
      expect(en_base(agregat_prive)).to eq('182') # 61 + 121
      set_value(prix, row_1, 50)
      dossier.refresh_formulas_after(champ(prix, row_1))
      expect(en_base(agregat_prive)).to eq('422') # 301 + 121
    end

    it 'ne réécrit pas une valeur inchangée' do
      dossier.compute_formulas_in_order
      expect { dossier.compute_formulas_in_order }.not_to change { Champ.where(dossier:).maximum(:updated_at) }
    end

    it 'ne modifie pas updated_at pour un recalcul d’horloge' do
      set_expression(annot, 'ANNEE(AUJOURDHUI())')
      travel_to(Time.zone.local(2026, 6, 15)) { recharger.compute_formulas_in_order }
      avant = en_base_champ(annot).updated_at
      travel_to(Time.zone.local(2027, 1, 2)) { recharger.refresh_clock_dependent_formulas(scope: :all) }
      expect(en_base(annot)).to eq('2027')
      expect(en_base_champ(annot).updated_at).to eq(avant)
    end

    # pf: les annotations privées ne s'écrivent que sur le flux principal.
    context 'dossier en construction, source sur le tampon usager' do # focus 4
      let(:dossier) do
        brouillon = super()
        brouillon.update_columns(state: 'en_construction', depose_at: Time.zone.now, en_construction_at: Time.zone.now)
        Dossier.find(brouillon.id).tap(&:compute_formulas_in_order)
      end

      let(:coef_sur_tampon) do
        dossier.with_update_stream(dossier.user) { champ(coef) }.tap { _1.update!(value: '4') }
      end

      it 'écrit les formules publiques sur le tampon, aucune annotation, puis recalcule les annotations à la fusion' do
        expect(en_base(annot)).to eq('282')
        dossier.refresh_formulas_after(coef_sur_tampon) # Coef : 3 → 4
        expect(coef_sur_tampon.stream).to eq(Champ::USER_BUFFER_STREAM)
        expect(valeur(taux, stream: Champ::USER_BUFFER_STREAM)).to eq('8')
        expect(Champ.where(dossier:, stable_id: annot.stable_id, stream: Champ::USER_BUFFER_STREAM)).to be_empty
        dossier.merge_user_buffer_stream!
        expect(en_base(annot)).to eq('342') # Total = (10 × 8 + 1) + (20 × 8 + 1) = 242 ; Annot = 242 + 100
      end
    end
  end

  it 'marque le champ porteur d’une formule amont lu par column.value' do
    porteurs = []
    allow_any_instance_of(Columns::ChampColumn).to receive(:value).and_wrap_original do |original, champ|
      porteurs << champ if champ.is_a?(Champs::FormuleChamp)
      original.call(champ)
    end

    expect(described_class.new(dossier).value_for(formule(annot))).to eq('282')
    expect(porteurs).not_to be_empty
    expect(porteurs).to all(satisfy(&:value_computed?))
  end
end

# pf: écriture sur un dossier terminé : ses formules enregistrées sont figées
# (§ 6.4 du design doc de la refonte des formules), règle FormulaPass.frozen?.
describe FormulaPass, 'sur un dossier terminé' do
  let(:procedure) do
    create(:procedure, :published,
      types_de_champ_public: [
        { type: :integer_number, libelle: 'Source' },
        { type: :formule, libelle: 'Double' },
      ],
      types_de_champ_private: [
        { type: :integer_number, libelle: 'Note' },
        { type: :formule, libelle: 'Bonus' },
        { type: :formule, libelle: 'Délai' },
        { type: :formule, libelle: 'Année' },
        { type: :formule, libelle: 'Identité' },
      ])
  end
  let(:revision) { procedure.active_revision }

  def tdc(libelle) = revision.types_de_champ.find { _1.libelle == libelle }

  let(:source) { tdc('Source') }
  let(:note) { tdc('Note') }
  let(:double) { tdc('Double') }
  let(:bonus) { tdc('Bonus') }
  let(:delai) { tdc('Délai') }
  let(:annee) { tdc('Année') }
  let(:identite) { tdc('Identité') }

  def set_expression(type_de_champ, expression)
    expr, _ = FormulaExpressionService.convert_to_stable_ids(expression, revision)
    type_de_champ.update!(formule_expression: expr)
  end

  def remplir(target, type_de_champ, value)
    target.champ_for_update(type_de_champ, row_id: nil, updated_by: 'test').update!(value: value.to_s)
  end

  # pf: expressions posées avant la création du dossier ; formules enregistrées
  # par un rebase (la passe :all ignore un dossier terminé).
  let(:dossier) do
    set_expression(double, '{Source} * 2')
    set_expression(bonus, '{Note} + {Double}')
    set_expression(delai, 'ANNEE({dossier_processed_at})')
    set_expression(annee, 'ANNEE(AUJOURDHUI())')
    set_expression(identite, 'CONCATENER("Bonjour ", {entreprise_raison_sociale})')
    created = create(:dossier, :accepte, :with_entreprise, procedure:)
    remplir(created, source, 5)
    remplir(created, note, 1)
    created.compute_formulas_in_order(system_write: true)
    Dossier.find(created.id)
  end

  def recharger = Dossier.find(dossier.id)

  def en_base(type_de_champ, de: dossier)
    Champ.find_by(dossier_id: de.id, stable_id: type_de_champ.stable_id, row_id: nil, stream: Champ::MAIN_STREAM)&.read_attribute(:value)
  end

  def en_base_source(type_de_champ, value)
    Champ.where(dossier_id: dossier.id, stable_id: type_de_champ.stable_id).update_all(value: value.to_s)
  end

  before { dossier }

  it 'part de formules enregistrées' do
    expect(en_base(double)).to eq('10')
    expect(en_base(bonus)).to eq('11')
  end

  it 'recalcule les formules qui dépendent d’une annotation privée modifiée' do
    en_base_source(note, 10)
    recharger.then { _1.refresh_formulas_after(_1.champ_for_update(note, row_id: nil, updated_by: 'test')) }
    expect(en_base(bonus)).to eq('20')
  end

  it 'ignore la modification d’un champ public' do
    en_base_source(source, 50)
    recharger.then { _1.refresh_formulas_after(_1.champ_for_update(source, row_id: nil, updated_by: 'test')) }
    expect(en_base(double)).to eq('10')
  end

  it 'ignore un recalcul global (retour API Entreprise)' do
    en_base_source(source, 50)
    recharger.compute_formulas_in_order
    expect(en_base(double)).to eq('10')
  end

  it 'ignore l’horloge' do
    expect(en_base(annee)).to eq(Time.zone.today.year.to_s)
    travel_to(Time.zone.local(2031, 1, 2)) { recharger.refresh_clock_dependent_formulas(scope: :all) }
    expect(en_base(annee)).to eq(Time.zone.today.year.to_s)
  end

  it 'ignore l’identité' do
    Champ.where(dossier_id: dossier.id, stable_id: identite.stable_id).update_all(value: 'Bonjour ANCIEN')
    recharger.refresh_formulas_with_identite_dependents
    expect(en_base(identite)).to eq('Bonjour ANCIEN')
  end

  it 'calcule encore à la transition d’état' do
    autre = create(:dossier, :with_entreprise, :en_instruction, procedure:)
    autre.compute_formulas_in_order
    travel_to(Time.zone.local(2030, 3, 1)) do
      autre.accepter!(instructeur: create(:instructeur), motivation: 'ok')
    end
    expect(en_base(delai, de: autre)).to eq('2030')
  end

  it 'ne construit pas de passe pour une source publique modifiée' do
    en_base_source(source, 50)
    rechargé = recharger
    champ = rechargé.champ_for_update(source, row_id: nil, updated_by: 'test')
    expect(FormulaPass).not_to receive(:new)
    rechargé.refresh_formulas_after(champ)
  end

  it 'calcule lors d’un rebase forcé' do
    en_base_source(source, 50)
    recharger.compute_formulas_in_order(system_write: true)
    expect(en_base(double)).to eq('100')
  end
end
