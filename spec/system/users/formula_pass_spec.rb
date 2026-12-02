# frozen_string_literal: true

# pf: la passe accumulante prouvée à travers l'interface. Bloc répétable avec
# une formule-ligne chaînée (Net lit Montant) et un agrégat hors bloc (Total).
# L'écran suit la saisie et se réaffiche à l'identique au rechargement ;
# l'enregistrement des formules-ligne est prouvé par la lecture en base.
describe 'Passe de formules : formule-ligne chaînée et agrégat', js: true do
  let(:password) { SECURE_PASSWORD }
  let!(:user) { create(:user, password: password) }

  let!(:procedure) do
    create(:procedure, :published, :for_individual, types_de_champ_public: [
      {
        type: :repetition, libelle: 'Lignes', mandatory: false, children: [
          { type: :integer_number, libelle: 'Prix' },
          { type: :formule, libelle: 'Montant' },
          { type: :formule, libelle: 'Net' },
        ],
      },
      { type: :formule, libelle: 'Total' },
    ])
  end
  let(:revision) { procedure.active_revision }
  let(:bloc_tdc) { revision.types_de_champ.find { _1.libelle == 'Lignes' } }
  let(:prix_tdc) { revision.types_de_champ.find { _1.libelle == 'Prix' } }
  let(:montant_tdc) { revision.types_de_champ.find { _1.libelle == 'Montant' } }
  let(:net_tdc) { revision.types_de_champ.find { _1.libelle == 'Net' } }
  let(:total_tdc) { revision.types_de_champ.find { _1.libelle == 'Total' } }
  let!(:dossier) do
    # pf: expressions posées avant la création du dossier (révision partagée)
    montant_tdc.update!(formule_expression: "{tdc#{prix_tdc.stable_id}} * 2")
    net_tdc.update!(formule_expression: "{tdc#{montant_tdc.stable_id}} + 1")
    total_tdc.update!(formule_expression: "SOMME({tdc#{bloc_tdc.stable_id}/sub_#{net_tdc.stable_id}})")
    create(:dossier, :brouillon, :with_individual, procedure:, user:)
  end

  scenario 'les formules-ligne et le total suivent la saisie, se réaffichent au rechargement et sont enregistrés en base' do
    login_as user, scope: :user
    visit brouillon_dossier_path(dossier)
    find('.dom-ready')

    # le bloc est facultatif et vide au départ : on ajoute les deux lignes à la main
    click_on 'Ajouter un élément supplémentaire à « Lignes »'
    expect(page).to have_css('.repetition .champs-group', count: 1)
    fill_in_prix(0, '10')
    click_on 'Ajouter un élément supplémentaire à « Lignes »'
    expect(page).to have_css('.repetition .champs-group', count: 2)
    fill_in_prix(1, '20')

    verifie_ecran

    visit brouillon_dossier_path(dossier)
    find('.dom-ready')
    verifie_ecran

    # garde-fou : les quatre champs formule-ligne existent en base
    lignes = Champ.where(dossier_id: dossier.id, stable_id: [montant_tdc.stable_id, net_tdc.stable_id]).where.not(row_id: nil)
    expect(lignes.count).to eq(4)
    expect(lignes.map { _1.read_attribute(:value) }).to match_array(['20', '40', '21', '41'])
    expect(Champ.find_by(dossier_id: dossier.id, stable_id: total_tdc.stable_id, row_id: nil).read_attribute(:value)).to eq('62')
  end

  private

  def fill_in_prix(index, valeur)
    within(page.all('.repetition .champs-group', minimum: index + 1)[index]) { fill_in('Prix', with: valeur) }
    wait_for_autosave
  end

  def verifie_ecran
    groupes = page.all('.repetition .champs-group', count: 2)
    { 0 => ['20', '21'], 1 => ['40', '41'] }.each do |index, (montant, net)|
      within(groupes[index]) do
        within('.editable-champ', text: 'Montant') { expect(page).to have_css('[role=status]', exact_text: montant) }
        within(all('.editable-champ', text: 'Net').last) { expect(page).to have_css('[role=status]', exact_text: net) }
      end
    end
    within('.editable-champ', text: 'Total') { expect(page).to have_css('[role=status]', exact_text: '62') }
  end
end
