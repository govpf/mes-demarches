# frozen_string_literal: true

# pf: upstream (#13298) ne propose que les dossiers du titulaire ; ici on garde « Autre numéro de dossier… »
class EditableChamp::DossierLinkComponent < EditableChamp::EditableChampBaseComponent
  def dsfr_input_classname
    selectable? ? 'fr-select' : 'fr-input'
  end

  # pf: on propose une liste à la personne titulaire du dossier quand le champ est limité à des démarches
  # où elle a déposé des dossiers. Sinon (invité, annotation privée, aucun dossier) : saisie libre.
  def selectable?
    dossiers_by_procedure.any?
  end

  def other_selected?
    @champ.other? || (@champ.value.present? && !@champ.value.in?(listed_ids))
  end

  def select_choices
    options = @champ.linkable_procedures.many? ? grouped_options : helpers.options_for_select(dossier_options, selected)
    safe_join([options, helpers.options_for_select([[t('.other_option'), Champs::DossierLinkChamp::OTHER]], selected)])
  end

  def no_dossier?
    viewed_by_owner? && @champ.linkable_procedures.any? && !selectable?
  end

  def procedures_label
    @champ.linkable_procedures.map { "« #{_1.libelle} »" }.join(', ')
  end

  def open_procedures
    @champ.linkable_procedures.filter(&:publiee?)
  end

  def describedby
    "#{@champ.describedby_id} #{@champ.error_id}"
  end

  private

  def selected
    other_selected? ? Champs::DossierLinkChamp::OTHER : @champ.value
  end

  def viewed_by_owner?
    # Current.user : `current_user` n'est pas disponible avant le rendu, or la classe CSS du groupe en dépend
    @champ.public? && Current.user.present? && Current.user.id == @champ.dossier.user_id
  end

  def dossiers_by_procedure
    @dossiers_by_procedure ||= viewed_by_owner? ? @champ.linkable_dossiers_for(Current.user) : {}
  end

  def listed_ids
    dossiers_by_procedure.values.flatten.map { _1.id.to_s }
  end

  def grouped_options
    helpers.grouped_options_for_select(dossiers_by_procedure.map { |procedure, dossiers| [procedure.libelle, options_from(dossiers)] }, selected)
  end

  def dossier_options
    options_from(dossiers_by_procedure.values.flatten)
  end

  def options_from(dossiers)
    dossiers.map do |dossier|
      state = I18n.t(dossier.state, scope: 'activerecord.attributes.dossier/state').downcase
      [t('.option', id: dossier.id, date: I18n.l(dossier.depose_at.to_date), state:), dossier.id.to_s]
    end
  end
end
