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
      ],
      types_de_champ_private: [
        { type: :formule, libelle: 'Annot' },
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
