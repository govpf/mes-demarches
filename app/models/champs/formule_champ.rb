# frozen_string_literal: true

class Champs::FormuleChamp < Champ
  # pf: PAS de validates :value, presence — l'usager ne contrôle pas la
  # valeur d'une formule, donc bloquer le dépôt parce qu'une formule n'a
  # pas pu se calculer (source vide, etc.) est punitif. Le calcul peut
  # être nil (Dentaku silent fail) ou "" (résultat légitime), les deux
  # passent.
  #
  # pf: un seul chemin de calcul, la passe du dossier (FormulaPass) :
  #   - écriture : les points d'entrée de DossierFormulaRefreshConcern
  #     (création, source modifiée, rebase, état, horloge, identité…)
  #     calculent et enregistrent ;
  #   - lecture : #value rend la valeur en base quand elle est figée, sinon
  #     la valeur calculée en mémoire par dossier.formula_pass (dossier de
  #     test sur révision brouillon, champ pas encore enregistré, y compris
  #     sur un dossier terminé). La validation ne calcule rien.

  def blank?
    value.blank? && type_de_champ.formule_expression.blank?
  end

  # pf: § 6.3 du design doc 2026-11-27-formule-refonte-graphe-et-passe-design.md.
  # La passe ne lit jamais cette méthode sur un champ formule (read_attribute).
  def value
    if formula_value_frozen?
      # pf: un champ non enregistré n'a pas de valeur en base : jamais la valeur
      # posée à sa construction (project_champ reprend celle de l'ancien type
      # quand le type de champ a changé), sauf valeur posée par la passe.
      return new_record? && !value_computed? ? nil : super
    end

    dossier.formula_pass.value_for(self)
  end

  # pf: champ en mémoire portant une valeur posée par la passe (FormulaPass) :
  # #value rend cette valeur telle quelle, sans rappeler la passe.
  def mark_value_as_computed!
    @value_computed = true
    self
  end

  def value_computed? = @value_computed == true

  private

  # Valeur en base : posée par la passe, champ hors dossier ou hors révision,
  # champ enregistré d'un dossier terminé (§ 6.4), vue « version d'origine »
  # (flux user:history, du champ ou du dossier), archive history:<horodatage>,
  # ou champ enregistré sur une révision publiée. Un champ non enregistré d'un
  # dossier terminé est calculé à l'affichage, sans écriture (la tâche de
  # rattrapage l'enregistre).
  def formula_value_frozen?
    return true if value_computed?
    return true if dossier.nil? || dossier.revision.nil?
    return true if dossier.termine? && persisted?
    return true if Champ::USER_HISTORY_STREAM.in?([stream, dossier.stream])
    return true if stream&.start_with?(Champ::HISTORY_STREAM)

    persisted? && !dossier.revision.draft?
  end
end
