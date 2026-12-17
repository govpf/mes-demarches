# frozen_string_literal: true

# pf: chaque colonne d'un référentiel à préremplir doit viser un champ encore présent dans la démarche.
# La suppression d'un champ nettoie le mapping (ProcedureRevision#remove_type_de_champ) ; ce contrôle
# couvre les configurations antérieures et bloque la publication en nommant les colonnes en cause.
class TypesDeChamp::ReferentielPrefillValidator < ActiveModel::EachValidator
  def validate_each(procedure, collection, tdcs)
    return if tdcs.empty?

    revision = procedure.draft_revision
    stable_ids = revision.types_de_champ.map { _1.stable_id.to_s }

    tdcs_with_children(revision, tdcs).filter(&:any_referentiel?).each do |tdc|
      columns = tdc.referentiel_mapping_prefillable_with_stable_id
        .reject { |_jsonpath, mapping| mapping[:prefill_stable_id].to_s.in?(stable_ids) }
        .keys
      next if columns.empty?

      procedure.errors.add(
        collection,
        procedure.errors.generate_message(collection, :invalid_referentiel_prefill, {
          value: tdc.libelle,
          columns: columns.map { _1.delete_prefix('$.') }.join(', '),
        }),
        type_de_champ: tdc
      )
    end
  end

  private

  def tdcs_with_children(revision, tdcs)
    tdcs.to_a.flat_map { _1.repetition? ? revision.children_of(_1) : _1 }
  end
end
