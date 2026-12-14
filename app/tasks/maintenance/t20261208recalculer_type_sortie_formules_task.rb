# frozen_string_literal: true

module Maintenance
  # pf: recalcule le type de sortie des formules existantes. Avant le correctif de
  # l'inférence, `SI(cond, {champ texte}, {champ texte})` était typée « number »
  # (Dentaku ne type pas une référence de champ) : la valeur, bien stockée en
  # texte, s'affichait 0. Le type n'est recalculé qu'à l'enregistrement d'une
  # formule ; cette tâche le fait pour toutes. Seul `formule_output_type` est
  # réécrit ; les valeurs des dossiers sont intactes (stockées en texte brut).
  #
  # Une ligne type_de_champ est partagée entre les révisions tant que le champ
  # n'y est pas modifié, alors que son type dépend des champs référencés, qui
  # peuvent différer d'une révision à l'autre. Chaque formule est donc typée une
  # seule fois, dans la révision qui fait autorité pour elle : la révision
  # publiée si elle la contient (les dossiers en cours la lisent), sinon la plus
  # récente qui la contient. Dans une révision, les formules sont prises dans
  # l'ordre de calcul du graphe : une formule référencée est typée avant celles
  # qui en héritent.
  class T20261208recalculerTypeSortieFormulesTask < MaintenanceTasks::Task
    # Lancée à la main, pas au déploiement : elle n'a de sens qu'une fois, et la
    # liste de ses changements (`retypages`, en lecture seule) est relue en
    # production avant de l'exécuter.

    def collection
      Procedure.with_discarded.where(id: procedure_ids_with_formula)
    end

    def process(procedure)
      retypages(procedure).each do |retypage|
        type_de_champ = retypage.type_de_champ
        type_de_champ.update_column(:options, type_de_champ.options.merge('formule_output_type' => retypage.nouveau))
        Rails.logger.info("[FormulaOutputType] procedure=#{procedure.id} revision=#{retypage.revision.id} " \
                          "type_de_champ=#{type_de_champ.id} #{retypage.ancien.inspect} -> #{retypage.nouveau.inspect}")
      end
    end

    Retypage = Data.define(:type_de_champ, :revision, :ancien, :nouveau)

    # Formules de la démarche dont le type de sortie doit changer. Lecture seule :
    # les types recalculés ne circulent que par `known_types`, donc ce calcul sert
    # aussi à lister les changements avant de lancer la tâche.
    def retypages(procedure)
      types_by_id = {} # type_de_champ.id => type retenu, pour toute la démarche
      retypages = []

      revisions_by_authority(procedure).each do |revision|
        known_types = {} # stable_id => type, dans cette révision
        revision.formula_graph.formula_types_de_champ.each do |type_de_champ|
          if !types_by_id.key?(type_de_champ.id)
            ancien = type_de_champ.formule_output_type
            nouveau = type_de_champ.dynamic_type.output_type_in(revision, known_types:) || ancien
            types_by_id[type_de_champ.id] = nouveau
            retypages << Retypage.new(type_de_champ:, revision:, ancien:, nouveau:) if nouveau != ancien
          end
          known_types[type_de_champ.stable_id] = types_by_id[type_de_champ.id]
        end
      end

      retypages
    end

    private

    def procedure_ids_with_formula
      formules = TypeDeChamp.where(type_champ: TypeDeChamp.type_champs.fetch(:formule))
      coordinates = ProcedureRevisionTypeDeChamp.where(type_de_champ_id: formules.select(:id))
      ProcedureRevision.where(id: coordinates.select(:revision_id)).select(:procedure_id)
    end

    def revisions_by_authority(procedure)
      [procedure.published_revision, *procedure.revisions.sort_by(&:id).reverse].compact.uniq
    end
  end
end
