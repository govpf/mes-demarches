# frozen_string_literal: true

module Maintenance
  # pf: recalcule le type de sortie des formules existantes. Avant le correctif de
  # l'inférence, `SI(cond, {champ texte}, {champ texte})` était typée « number »
  # (Dentaku ne type pas une référence de champ) : la valeur, bien stockée en
  # texte, s'affichait 0. Le type n'est recalculé qu'à l'enregistrement d'une
  # formule ; cette tâche le fait pour toutes. Seul `formule_output_type` est
  # réécrit ; les valeurs des dossiers sont intactes (stockées en texte brut).
  class T20261208recalculerTypeSortieFormulesTask < MaintenanceTasks::Task
    include RunnableOnDeployConcern

    run_on_first_deploy

    def collection
      TypeDeChamp.where(type_champ: TypeDeChamp.type_champs.fetch(:formule))
    end

    def process(type_de_champ)
      return if type_de_champ.formule_expression.blank?

      ancien = type_de_champ.formule_output_type
      type_de_champ.validate # effet de bord : recalcule formule_output_type
      nouveau = type_de_champ.formule_output_type
      return if nouveau.blank? || nouveau == ancien

      options = type_de_champ.reload.options.merge('formule_output_type' => nouveau)
      type_de_champ.update_column(:options, options)
    rescue StandardError => e
      Rails.logger.error("[FormulaOutputType] type_de_champ=#{type_de_champ.id} error=#{e.class}: #{e.message}")
      Sentry.capture_exception(e, extra: { type_de_champ_id: type_de_champ.id })
    end
  end
end
