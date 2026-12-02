# frozen_string_literal: true

module Maintenance
  # pf: crée les champs formule manquants des dossiers existants. Depuis la
  # passe de calcul, une formule non enregistrée d'un dossier terminé n'est plus
  # calculée à l'affichage : sans ce rattrapage, elle perdrait sa valeur. Aucun
  # champ existant n'est réécrit.
  class T20261201createMissingFormulaChampsTask < MaintenanceTasks::Task
    include RunnableOnDeployConcern
    include StatementsHelpersConcern

    run_on_first_deploy

    def collection
      revision_ids = ProcedureRevisionTypeDeChamp
        .joins(:type_de_champ)
        .where(types_de_champ: { type_champ: 'formule' })
        .distinct
        .pluck(:revision_id) - Procedure.pluck(:draft_revision_id)

      Dossier.where(revision_id: revision_ids)
    end

    def process(dossier)
      FormulaPass.new(dossier).backfill_missing_formulas(written_at: dossier.depose_at || dossier.created_at)
    rescue StandardError => e
      Rails.logger.error("[FormulaBackfill] dossier=#{dossier.id} error=#{e.class}: #{e.message}")
    end
  end
end
