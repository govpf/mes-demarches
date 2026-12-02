# frozen_string_literal: true

# pf: un dossier accepté est figé (§ 6.4 du design doc de la refonte des
# formules), sauf pour les annotations privées : l'instructeur modifie une
# annotation, la formule privée qui en dépend suit, la formule publique reste
# à sa valeur enregistrée.
describe 'Formules sur un dossier accepté', js: true do
  let!(:instructeur) { create(:instructeur) }
  let!(:procedure) do
    create(:procedure, :published, instructeurs: [instructeur],
      types_de_champ_public: [
        { type: :integer_number, libelle: 'Source' },
        { type: :formule, libelle: 'Double' },
      ],
      types_de_champ_private: [
        { type: :integer_number, libelle: 'Note' },
        { type: :formule, libelle: 'Bonus' },
      ])
  end
  let(:revision) { procedure.active_revision }
  let(:source_tdc) { revision.types_de_champ.find { _1.libelle == 'Source' } }
  let(:note_tdc) { revision.types_de_champ.find { _1.libelle == 'Note' } }
  let(:double_tdc) { revision.types_de_champ.find { _1.libelle == 'Double' } }
  let(:bonus_tdc) { revision.types_de_champ.find { _1.libelle == 'Bonus' } }

  let!(:dossier) do
    # pf: expressions posées avant la création du dossier (révision partagée)
    double_tdc.update!(formule_expression: "{tdc#{source_tdc.stable_id}} * 2")
    bonus_tdc.update!(formule_expression: "{tdc#{note_tdc.stable_id}} + {tdc#{double_tdc.stable_id}}")
    created = create(:dossier, :accepte, :with_entreprise, procedure:)
    created.champ_for_update(source_tdc, row_id: nil, updated_by: 'test').update!(value: '5')
    created.champ_for_update(note_tdc, row_id: nil, updated_by: 'test').update!(value: '1')
    # pf: formules enregistrées avant de lire le dossier (une fois terminé, il est figé)
    created.compute_formulas_in_order(system_write: true)
    Dossier.find(created.id)
  end

  scenario "l'annotation modifiée recalcule la formule privée, pas la formule publique" do
    login_as instructeur.user, scope: :user
    visit instructeur_dossier_path(procedure, dossier)
    affiche_demande('Double', '10')

    click_on 'Annotations privées'
    affiche_annotation('Bonus', '11')

    fill_in 'Note', with: '10'
    expect(page).to have_text 'Annotations enregistrées'

    affiche_annotation('Bonus', '20')
    # garde-fous : valeurs persistées en base
    expect(en_base(bonus_tdc)).to eq('20')
    expect(en_base(double_tdc)).to eq('10')

    visit instructeur_dossier_path(procedure, dossier)
    affiche_demande('Double', '10')
    click_on 'Annotations privées'
    affiche_annotation('Bonus', '20')
  end

  private

  # onglet Demande : la valeur est portée par data-to-copy de la zone du champ
  def affiche_demande(libelle, valeur)
    within('.champ-row', text: "#{libelle} :", match: :prefer_exact) do
      expect(page).to have_css(".champ-content.formule .copy-zone[data-to-copy='#{valeur}']")
    end
  end

  def affiche_annotation(libelle, valeur)
    within('.editable-champ', text: libelle, match: :prefer_exact) do
      expect(page).to have_css('[role=status]', exact_text: valeur)
    end
  end

  # pf: lecture directe en DB (project_champs est mémoïsé)
  def en_base(tdc)
    Champ.where(dossier_id: dossier.id, stable_id: tdc.stable_id, row_id: nil).first&.read_attribute(:value)
  end
end
