# frozen_string_literal: true

require 'rails_helper'

describe ProcedureRevisionTypeDeChamp, '#prefilled_by_type_de_champ' do
  let(:mapping) { { '$.Nom' => { 'type' => 'string', 'prefill' => '1', 'prefill_stable_id' => '501' } } }
  let(:procedure) do
    create(:procedure, types_de_champ_public: [
      { type:, stable_id: 500, referentiel:, referentiel_mapping: mapping },
      { type: :text, stable_id: 501 },
      { type: :text, stable_id: 502 },
    ])
  end

  def prefilled_by(stable_id)
    procedure.draft_revision.revision_types_de_champ.find { _1.stable_id == stable_id }.prefilled_by_type_de_champ
  end

  {
    referentiel: -> { create(:api_referentiel, :exact_match) },
    referentiel_de_polynesie: -> { create(:baserow_referentiel) },
  }.each do |type_champ, build_referentiel|
    context "with a #{type_champ}" do
      let(:type) { type_champ }
      let(:referentiel) { instance_exec(&build_referentiel) }

      it 'finds the referentiel for a prefilled champ only' do
        expect(prefilled_by(501)&.stable_id).to eq(500)
        expect(prefilled_by(502)).to be_nil
      end
    end
  end
end
