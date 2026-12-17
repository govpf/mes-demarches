# frozen_string_literal: true

class TypesDeChampEditor::DossierLinkChampComponent < TypesDeChampEditor::BaseChampComponent
  def initialize(procedures:, type_de_champ:, form:, procedure:)
    super(type_de_champ: type_de_champ, form: form, procedure: procedure)
    @procedures = procedures
  end

  def react_props
    {
      id: dom_id(@type_de_champ, :procedures),
      label: "Sélectionnez la ou les démarches concernées",
      items:, # pf: liste à plat, notre MultiComboBox ne gère pas les sections avant la release 2026-03-03-01
      name: @form.field_name(:dossier_link_procedure_ids, multiple: true),
      selected_keys: @type_de_champ.dossier_link_procedure_ids.map(&:to_s),
      'aria-label': "Liste des démarches",
      value_separator: false, # pf: sinon l’espace valide la saisie en cours
    }
  end

  def items
    (@procedures.to_a + selected_procedures).uniq.sort_by { -_1.id }.map { ["N° #{_1.id} - #{_1.libelle}", _1.id.to_s] }
  end

  private

  # pf: une démarche déjà choisie reste proposée même si l'administrateur ne la gère pas,
  # sinon elle serait perdue à l'enregistrement
  def selected_procedures
    Procedure.with_discarded.where(id: @type_de_champ.dossier_link_procedure_ids)
  end
end
