# frozen_string_literal: true

# pf: champ « Lien vers un autre dossier » limité à une démarche : choix dans la liste des dossiers
# de l'usager, saisie d'un autre numéro, refus de l'auto-référence.
describe 'Dossier link limited to a procedure', js: true do
  let(:user) { create(:user, password: SECURE_PASSWORD) }
  let(:cible) { create(:procedure, :published, libelle: 'Démarche cible') }
  let(:procedure) do
    create(:procedure, :published, :for_individual, types_de_champ_public: [
      { type: :dossier_link, libelle: 'Dossier de subvention', mandatory: true, procedures_limit: '1', dossier_link_procedure_ids: [cible.id] },
    ])
  end
  let!(:own_dossier) { create(:dossier, :en_instruction, procedure: cible, user:) }
  let!(:another_account_dossier) { create(:dossier, :en_construction, procedure: cible, user: create(:user)) }
  let(:dossier) { create(:dossier, :brouillon, :with_individual, procedure:, user:) }

  before do
    login_as user, scope: :user
    visit brouillon_dossier_path(dossier)
    find('.dom-ready')
  end

  scenario 'the user picks one of their dossiers' do
    select_dossier "N° #{own_dossier.id}"
    expect(page).to have_css('.fr-message--info', text: 'Démarche cible')
    wait_until { stored_value == own_dossier.id.to_s }

    visit brouillon_dossier_path(dossier)
    expect(page).to have_css('option:checked', text: "N° #{own_dossier.id}")
  end

  scenario 'the user enters the number of someone else, then submits' do
    select_dossier 'Autre numéro de dossier…'
    fill_in 'Numéro du dossier', with: another_account_dossier.id.to_s
    wait_for_autosave
    wait_until { stored_value == another_account_dossier.id.to_s }
    expect(page).to have_text('Ce dossier a été déposé depuis un autre compte que le vôtre.')

    click_on 'Déposer le dossier'
    expect(page).to have_current_path(merci_dossier_path(dossier))
  end

  scenario 'the user cannot enter the number of the current dossier' do
    select_dossier 'Autre numéro de dossier…'
    fill_in 'Numéro du dossier', with: dossier.id.to_s
    wait_for_autosave
    wait_until { stored_value == dossier.id.to_s }

    click_on 'Déposer le dossier'
    expect(page).to have_text('Ce numéro est celui du dossier que vous êtes en train de remplir.')
    expect(dossier.reload).to be_brouillon
  end

  private

  def select_dossier(text)
    list = find('.editable-champ-dossier_link select')
    list.find('option', text:).select_option
    wait_for_autosave
  end

  def stored_value = Dossier.find(dossier.id).project_champs_public.first.value
end
