# frozen_string_literal: true

class Champs::DossierLinkChamp < Champ
  # pf: « Autre numéro de dossier… », même mécanisme que Champs::DropDownListChamp
  OTHER = '__other__'
  store_accessor :value_json, :other

  # pf: un numéro copié depuis un e-mail arrive souvent entouré d'espaces
  normalizes :value, with: -> { NORMALIZES_NON_PRINTABLE_PROC.call(_1)&.gsub(/\A[[:space:]]+|[[:space:]]+\z/, '') }

  validate :value_integerable, if: -> { value.present? }, on: :prefill
  validate :linked_dossier_allowed, if: -> { validate_champ_value? && value.present? }

  # lecture directe : l’accesseur `other` initialiserait value_json à {}
  def other? = value_json&.dig('other') == true

  def value=(value)
    self.other = value == OTHER if value == OTHER || other?
    super(value == OTHER ? nil : value)
  end

  def value_other
    other? ? value : ''
  end

  def value_other=(value)
    write_attribute(:value, value) if other?
  end

  # pf: un dossier ne peut pas se citer lui-même (upstream ne l'interdit pas explicitement)
  def self_reference?
    value.present? && value.to_i == dossier_id
  end

  # Les démarches auxquelles le champ est limité, dans l'ordre choisi par l'administrateur
  def linkable_procedures
    return [] if !type_de_champ.dossier_link_limited?

    ids = type_de_champ.dossier_link_procedure_ids
    @linkable_procedures ||= Procedure.with_discarded.where(id: ids).index_by(&:id).values_at(*ids).compact
  end

  # pf: les dossiers déposés par `user`, la personne qui saisit, et non par le titulaire du dossier :
  # un invité ne doit pas voir les dossiers du titulaire.
  def linkable_dossiers_for(user)
    dossiers = Dossier.visible_by_user
      .joins(:revision)
      .includes(:revision)
      .where(user:, state: Dossier::SOUMIS, procedure_revisions: { procedure_id: linkable_procedures.map(&:id) })
      .where.not(id: dossier_id)
      .order(depose_at: :desc)
      .group_by { _1.revision.procedure_id }

    linkable_procedures.filter_map { |procedure| [procedure, dossiers[procedure.id]] if dossiers.key?(procedure.id) }.to_h
  end

  def linked_dossier
    Dossier.find_by(id: value) if value&.match?(/\A\d+\z/)
  end

  # pf: contrairement à upstream, le compte qui a déposé le dossier n'est jamais un motif de refus :
  # un agent ou un employé cite légitimement le dossier d'une autre personne.
  def linked_dossier_error
    return if value.blank?
    return :self_reference if self_reference?
    return (:not_found if !Dossier.exists?(value)) if !type_de_champ.dossier_link_limited?

    linked = linked_dossier
    if linked.nil?
      :not_found
    elsif !linked.revision.procedure_id.in?(type_de_champ.dossier_link_procedure_ids)
      :not_in_allowed_procedures
    elsif linked.brouillon?
      :brouillon_not_allowed
    end
  end

  private

  def linked_dossier_allowed
    error = linked_dossier_error
    errors.add(:value, error, procedures: linkable_procedures.map { "« #{_1.libelle} »" }.join(', ')) if error
  end

  def value_integerable
    Integer(value)
  rescue ArgumentError
    errors.add(:value, :not_integerable)
  end
end
