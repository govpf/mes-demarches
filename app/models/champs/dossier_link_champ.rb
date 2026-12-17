# frozen_string_literal: true

class Champs::DossierLinkChamp < Champ
  validate :value_integerable, if: -> { value.present? }, on: :prefill
  validate :dossier_exists, if: -> { validate_champ_value? && value.present? }
  # pf: un dossier ne peut pas se citer lui-même (upstream ne l'interdit pas explicitement)
  validate :not_self_reference, if: -> { validate_champ_value? && value.present? }

  def self_reference?
    value.present? && value.to_i == dossier_id
  end

  private

  def not_self_reference
    errors.add(:value, :self_reference) if self_reference?
  end

  def dossier_exists
    if !Dossier.exists?(value)
      errors.add(:value, :not_found)
    end
  end

  def value_integerable
    Integer(value)
  rescue ArgumentError
    errors.add(:value, :not_integerable)
  end
end
