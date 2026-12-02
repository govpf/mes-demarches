# frozen_string_literal: true

# pf: dossier de test (aperçu) d'une démarche brouillon. Modifier l'expression
# d'une formule amont dans l'éditeur change la valeur affichée de ses aval sur
# le dossier de test, sans nouvelle saisie : l'affichage d'une valeur non
# figée passe par Champs::FormuleChamp#value (la passe), pas par la base.
describe 'Formule modifiée dans l’éditeur puis relue sur le dossier de test', js: true do
  let(:procedure) do
    create(:procedure, types_de_champ_public: [
      { type: :integer_number, libelle: 'Montant' },
      { type: :formule, libelle: 'Double' },
      { type: :formule, libelle: 'Plus un' },
    ])
  end
  let(:administrateur) { procedure.administrateurs.first }
  let(:revision) { procedure.draft_revision }
  let(:montant_tdc) { revision.types_de_champ_public.find { _1.libelle == 'Montant' } }
  let(:double_tdc) { revision.types_de_champ_public.find { _1.libelle == 'Double' } }
  let(:plus_un_tdc) { revision.types_de_champ_public.find { _1.libelle == 'Plus un' } }

  before do
    Flipper.enable(:formule, procedure)
    double_tdc.update!(formule_expression: "{tdc#{montant_tdc.stable_id}} * 2")
    plus_un_tdc.update!(formule_expression: "{tdc#{double_tdc.stable_id}} + 1")
    login_as administrateur.user, scope: :user
  end

  scenario 'la valeur aval suit la nouvelle expression sans nouvelle saisie' do
    visit apercu_admin_procedure_path(procedure)
    find('.dom-ready')
    fill_in 'Montant', with: '10'
    # pas de pied d'enregistrement sur l'aperçu : les formules affichées prouvent le retour serveur
    affiche('Double', '20')
    affiche('Plus un', '21')

    # l'administrateur change l'expression amont dans l'éditeur
    visit champs_admin_procedure_path(procedure)
    # le bloc est repéré par son libellé (le texte de « Plus un » cite aussi {Double})
    within(all('.type-de-champ').find { _1.has_field?('Libellé du champ', with: 'Double') }) do
      fill_in 'Expression de la formule', with: '{Montant} * 3'
      # conversion libellés -> identifiants côté JS (debounce) avant le blur
      expect(page).to have_css("input[type=hidden][name$='[formule_expression]'][value='{tdc#{montant_tdc.stable_id}} * 3']", visible: false)
    end
    # le clic sur le body tomberait sur le champ lui-même (page longue, champ centré)
    page.execute_script('document.activeElement.blur()')
    wait_until { double_tdc.reload.formule_expression == "{tdc#{montant_tdc.stable_id}} * 3" }

    visit apercu_admin_procedure_path(procedure)
    find('.dom-ready')
    expect(page).to have_field('Montant', with: '10')
    affiche('Double', '30')
    affiche('Plus un', '31')
  end

  private

  def affiche(libelle, valeur)
    within('.editable-champ', text: libelle, match: :prefer_exact) do
      expect(page).to have_css('[role=status]', exact_text: valeur)
    end
  end
end
