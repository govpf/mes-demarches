# frozen_string_literal: true

describe TypesDeChampEditor::DossierLinkChampComponent, type: :component do
  let(:administrateur) { administrateurs(:default_admin) }
  let(:procedure) { create(:procedure, administrateur:, types_de_champ_public: [{ type: :dossier_link }]) }
  let!(:mine) { create(:procedure, administrateur:, libelle: 'Ma démarche') }
  let!(:foreign) { create(:procedure, administrateur: create(:administrateur), libelle: 'Démarche déjà choisie') }
  let!(:unrelated) { create(:procedure, administrateur: create(:administrateur)) }
  let(:type_de_champ) { procedure.draft_revision.types_de_champ_public.first.tap { _1.update!(procedures_limit: '1', dossier_link_procedure_ids: [foreign.id]) } }
  let(:component) { described_class.new(procedures: administrateur.procedures, type_de_champ:, form: nil, procedure:) }

  it 'lists the administrateur procedures' do
    expect(component.items).to include(["N° #{mine.id} - Ma démarche", mine.id.to_s])
  end

  it 'keeps an already selected procedure of another administrateur' do
    expect(component.items).to include(["N° #{foreign.id} - Démarche déjà choisie", foreign.id.to_s])
  end

  it 'does not list other procedures of another administrateur' do
    expect(component.items.map(&:last)).not_to include(unrelated.id.to_s)
  end
end
