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
        .pluck(:revision_id) - Procedure.with_discarded.pluck(:draft_revision_id)

      Dossier.where(revision_id: revision_ids)
    end

    def process(dossier)
      Dossier.no_touching do
        FormulaPass.new(dossier).backfill_missing_formulas(written_at: dossier.depose_at || dossier.created_at)
        replay_user_buffer_sources(dossier)
      end
    rescue StandardError => e
      Rails.logger.error("[FormulaBackfill] dossier=#{dossier.id} error=#{e.class}: #{e.message}")
    end

    private

    # pf: un dossier en construction dont le tampon usager modifie une source :
    # le champ formule créé sur le flux principal part de l'ancienne source et
    # la fusion du tampon ne le corrigerait pas. On rejoue la cascade standard
    # pour chaque source du tampon (écrit les formules publiques en aval sur le
    # tampon, que la fusion promeut).
    def replay_user_buffer_sources(dossier)
      return unless dossier.en_construction? && dossier.user_buffer_changes?

      stable_ids = dossier.revision.types_de_champ.map(&:stable_id).to_set
      sources = dossier.champs.filter do
        _1.stream == Champ::USER_BUFFER_STREAM && stable_ids.include?(_1.stable_id) && !_1.type_de_champ.formule?
      end
      sources.each do |champ|
        dossier.refresh_formulas_after(champ)
      end
    end
  end
end
