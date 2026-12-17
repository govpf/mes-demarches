# frozen_string_literal: true

describe 'As an administrateur I can limit a dossier link to some procedures', js: true do
  let(:administrateur) { procedure.administrateurs.first }
  let(:procedure) { create(:procedure, types_de_champ_public: [{ type: :dossier_link, libelle: 'Lien' }]) }
  let!(:cible) { create(:procedure, :published, administrateur:, libelle: 'Demande de subvention') }
  let(:type_de_champ) { procedure.draft_revision.types_de_champ_public.first }

  before do
    login_as administrateur.user, scope: :user
    visit champs_admin_procedure_path(procedure)
    find('.dom-ready')
  end

  scenario 'enabling the option and choosing a procedure' do
    find('label', text: 'Limiter à certaines démarches').click
    expect(page).to have_text('Les dossiers déposés par l’usager dans ces démarches lui seront proposés.')

    select_combobox 'Liste des démarches', 'Demande de subvention'
    wait_until { type_de_champ.reload.dossier_link_procedure_ids == [cible.id] }

    visit champs_admin_procedure_path(procedure)
    expect(page).to have_text("N° #{cible.id} - Demande de subvention")
  end
end
