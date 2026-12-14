# frozen_string_literal: true

# pf: modifie un champ existant de la révision brouillon (construction MCP).
module Mutations
  class DemarcheModifierChamp < Mutations::DemarcheChampMutation
    description "Modifier un champ existant de la révision brouillon d'une démarche."

    argument :stable_id, String, "stable_id du champ à modifier.", required: true
    argument :libelle, String, required: false
    argument :description, String, required: false
    argument :obligatoire, Boolean, required: false
    argument :type_champ, String, "Nouveau type. Restreint aux types compatibles si le champ est déjà publié.", required: false
    argument :options, Types::OptionsBlob, "Options spécifiques au type (ex. { positive_number: true, max_number: '100' }).", required: false

    def resolve(demarche:, stable_id:, libelle: nil, description: nil, obligatoire: nil, type_champ: nil, options: nil)
      procedure, error = find_authorized_procedure(demarche)
      return { errors: [error] } if error

      draft = procedure.draft_revision
      coordinate, current_tdc = draft.coordinate_and_tdc(stable_id)
      return { errors: ["Le champ \"#{stable_id}\" n'existe pas dans cette démarche."] } if coordinate.nil?

      if type_champ.present? && type_champ != current_tdc.type_champ
        return { errors: ["Type de champ inconnu : \"#{type_champ}\"."] } unless TypeDeChamp.type_champs.key?(type_champ)

        feature_error = erreur_fonctionnalite_requise(procedure, type_champ)
        return { errors: [feature_error] } if feature_error

        # pf: on RÉUTILISE (sans la refactorer ni la déplacer) la logique de l'éditeur upstream
        # qui détermine les types cibles compatibles, via sa constante publique ACCEPTED_TYPES
        # (dérivée de Columns::ChampColumn::CAST) + les garde-fous routage/éligibilité de la
        # coordonnée. Si upstream fait évoluer la matrice, le MCP en bénéficie automatiquement.
        if coordinate.used_by_routing_rules? || coordinate.used_by_ineligibilite_rules?
          return { errors: ["Le type de ce champ n'est pas modifiable : il est utilisé par une règle de routage ou d'éligibilité."] }
        end

        published_type_champ = procedure.published_revision
          &.types_de_champ&.find { _1.stable_id.to_s == stable_id.to_s }&.type_champ

        if published_type_champ.present?
          accepted = ([published_type_champ] + TypesDeChampEditor::ChampComponent::ACCEPTED_TYPES.fetch(published_type_champ, [])).uniq
          unless accepted.map(&:to_s).include?(type_champ.to_s)
            return { errors: ["Ce champ est déjà publié : son type ne peut être changé que vers un type compatible (#{accepted.join(', ')}), pour préserver les dossiers existants."] }
          end
        end
      end

      attrs = {}
      attrs[:libelle] = libelle unless libelle.nil?
      attrs[:description] = description unless description.nil?
      attrs[:mandatory] = obligatoire unless obligatoire.nil?
      attrs[:type_champ] = type_champ if type_champ.present?
      return { errors: ["Aucune modification fournie."] } if attrs.empty? && options.blank?

      # pf: tout ou rien. La configuration d'une source de référentiel enregistre le champ
      # et son référentiel avant que les options restantes ne soient contrôlées : sans
      # transaction, un appel pouvait renvoyer une erreur en ayant déjà changé le type.
      result = nil
      ActiveRecord::Base.transaction(requires_new: true) do
        result = appliquer_modifications(draft, stable_id, attrs, options)
        raise ActiveRecord::Rollback if result[:errors]
      end
      result
    rescue ActiveRecord::RecordInvalid => e
      { errors: e.record.errors.full_messages }
    end

    private

    def appliquer_modifications(draft, stable_id, attrs, options)
      type_de_champ = draft.find_and_ensure_exclusive_use(stable_id)

      # pf: le nouveau type est appliqué AVANT les options, pour qu'elles soient contrôlées
      # d'après lui (ex. repasser un titre en formule en lui donnant son expression).
      type_de_champ.assign_attributes(attrs)

      if options.present?
        # pf: extraire table_id/mode/hint et les router vers configurer_source! (BaserowReferentiel),
        # puis passer les options restantes (ex: drop_down_other) au chemin générique appliquer_options!.
        remaining_options, source_error = extraire_et_appliquer_source_referentiel!(type_de_champ, options)
        return { errors: [source_error] } if source_error

        options = remaining_options
        if options.present?
          error = appliquer_options!(type_de_champ, options, draft)
          return { errors: [error] } if error
        end
      end

      if type_de_champ.save
        { champ_stable_id: stable_id.to_s }
      else
        { errors: type_de_champ.errors.full_messages }
      end
    end
  end
end
