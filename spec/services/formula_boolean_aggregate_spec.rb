# frozen_string_literal: true

# pf: agrégats de bloc sur des valeurs booléennes (oui/non, case à cocher,
# formule-ligne à sortie booléenne). Deux défauts corrigés :
#   - une case à cocher était comparée à 'on' alors qu'elle stocke 'true'/'false' ;
#   - les valeurs `false` étaient retirées de la liste avec les valeurs vides.
RSpec.describe 'Formule : agrégat de valeurs booléennes dans un bloc', type: :model do
  let(:procedure) do
    create(:procedure, :published, types_de_champ_public: [
      {
        type: :repetition, libelle: 'Lignes', mandatory: false, children: [
          { type: :integer_number, libelle: 'Prix' },
          { type: :yes_no, libelle: 'OuiNon' },
          { type: :checkbox, libelle: 'Case' },
          { type: :formule, libelle: 'Positif' },
        ],
      },
      { type: :formule, libelle: 'ListeOuiNon' },
      { type: :formule, libelle: 'ListeCases' },
      { type: :formule, libelle: 'ListePositifs' },
      { type: :formule, libelle: 'NbOuiNon' },
    ])
  end
  let(:revision) { procedure.active_revision }
  let(:bloc) { tdc('Lignes') }

  def tdc(libelle) = revision.types_de_champ.find { _1.libelle == libelle }
  def sub(libelle) = "{tdc#{bloc.stable_id}/sub_#{tdc(libelle).stable_id}}"

  # trois lignes : (5, oui, cochée), (0, non, décochée), (rien, non répondu, jamais touchée)
  let(:dossier) do
    tdc('Positif').update!(formule_expression: "{tdc#{tdc('Prix').stable_id}} > 0")
    tdc('ListeOuiNon').update!(formule_expression: "JOINDRE(#{sub('OuiNon')})")
    tdc('ListeCases').update!(formule_expression: "JOINDRE(#{sub('Case')})")
    tdc('ListePositifs').update!(formule_expression: "JOINDRE(#{sub('Positif')})")
    tdc('NbOuiNon').update!(formule_expression: "NB(#{sub('OuiNon')})")

    d = create(:dossier, procedure:)
    d.repetition_row_ids(bloc).each { d.repetition_remove_row(bloc, _1, updated_by: 'test') }
    lignes = [['5', 'true', 'true'], ['0', 'false', 'false'], [nil, nil, nil]]
    lignes.each do |prix, oui_non, case_cochee|
      row_id = d.repetition_add_row(bloc, updated_by: 'test')
      { 'Prix' => prix, 'OuiNon' => oui_non, 'Case' => case_cochee }.each do |libelle, valeur|
        next if valeur.nil?

        d.champ_for_update(tdc(libelle), row_id:, updated_by: 'test').update!(value: valeur)
      end
    end
    Dossier.find(d.id).tap(&:compute_formulas_in_order)
  end

  def lues(libelle) = FormulaPass.new(Dossier.find(dossier.id)).read_sub_values(bloc, tdc(libelle))
  def en_base(libelle) = Champ.find_by(dossier:, stable_id: tdc(libelle).stable_id, row_id: nil).read_attribute(:value)

  it 'garde « non » et ignore « non répondu » pour un oui/non' do
    expect(lues('OuiNon')).to eq([true, false])
    expect(en_base('ListeOuiNon')).to eq('true, false')
  end

  it 'lit une case cochée, et compte décochée une case jamais touchée' do
    expect(lues('Case')).to eq([true, false, false])
    expect(en_base('ListeCases')).to eq('true, false, false')
  end

  it 'garde les résultats faux d’une formule-ligne booléenne' do
    expect(lues('Positif')).to eq([true, false, false])
    expect(en_base('ListePositifs')).to eq('true, false, false')
  end

  it 'compte les réponses, pas seulement les « oui »' do
    expect(en_base('NbOuiNon')).to eq('2')
  end
end
