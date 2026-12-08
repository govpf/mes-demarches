# frozen_string_literal: true

require "rails_helper"

module Maintenance
  RSpec.describe T20261208recalculerTypeSortieFormulesTask do
    let(:procedure) do
      create(:procedure, :published, types_de_champ_public: [
        { type: :drop_down_list, libelle: 'Provenance', options: ['Nouvelle-Zélande', 'Autre pays'] },
        { type: :pays, libelle: 'Pays de provenance' },
        { type: :integer_number, libelle: 'Quantité' },
        { type: :formule, libelle: "Pays d'origine" },
        { type: :formule, libelle: 'Double' },
      ])
    end
    let(:revision) { procedure.active_revision }

    def tdc(libelle) = revision.types_de_champ.find { _1.libelle == libelle }

    before do
      tdc("Pays d'origine").update!(formule_expression: "SI({tdc#{tdc('Provenance').stable_id}} == \"Autre pays\", " \
                                                         "{tdc#{tdc('Pays de provenance').stable_id}}, {tdc#{tdc('Provenance').stable_id}})")
      tdc('Double').update!(formule_expression: "{tdc#{tdc('Quantité').stable_id}} * 2")
      # état laissé par l'ancienne inférence
      pays = tdc("Pays d'origine")
      pays.update_column(:options, pays.options.merge('formule_output_type' => 'number'))
    end

    it 'corrige le type de sortie d\'un SI à branches texte' do
      described_class.process(TypeDeChamp.find(tdc("Pays d'origine").id))
      expect(TypeDeChamp.find(tdc("Pays d'origine").id).formule_output_type).to eq('string')
    end

    it 'ne touche pas une formule dont le type est déjà juste' do
      double = TypeDeChamp.find(tdc('Double').id)
      expect { described_class.process(double) }.not_to change { double.reload.updated_at }
      expect(double.formule_output_type).to eq('number')
    end

    it 'ne parcourt que les formules' do
      expect(described_class.collection.pluck(:type_champ).uniq).to eq(['formule'])
    end
  end
end
