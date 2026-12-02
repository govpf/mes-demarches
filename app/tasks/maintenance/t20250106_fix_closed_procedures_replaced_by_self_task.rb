# frozen_string_literal: true

module Maintenance
  class T20250106FixClosedProceduresReplacedBySelfTask < MaintenanceTasks::Task
    # Fixes closed procedures that have replaced_by_procedure_id set to themselves (circular reference).
    # Sets closing_reason to 'other' and clears the replaced_by_procedure_id.

    # pf: lancement automatique au premier déploiement — la validation
    # check_replaced_by_procedure_not_self de la même release bloque tout enregistrement
    # d'une démarche close remplacée par elle-même tant que la donnée n'est pas corrigée
    include RunnableOnDeployConcern

    run_on_first_deploy

    def collection
      Procedure
        .with_discarded
        .closes
        .where('replaced_by_procedure_id = id')
    end

    def process(procedure)
      procedure.update!(
        closing_reason: Procedure.closing_reasons.fetch(:other),
        replaced_by_procedure_id: nil
      )
    end
  end
end
