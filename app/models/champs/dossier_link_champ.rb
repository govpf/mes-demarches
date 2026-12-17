# frozen_string_literal: true

class Champs::DossierLinkChamp < Champ
  validate :value_integerable, if: -> { value.present? }, on: :prefill
  validate :linked_dossier_allowed, if: -> { validate_champ_value? && value.present? }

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
