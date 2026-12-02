# frozen_string_literal: true

require 'rails_helper'

# pf: préremplissage des champs commune / code postal de Polynésie depuis un référentiel
describe Champs::ReferentielChamp, type: :model do
  let(:referentiel) { create(:api_referentiel, :exact_match) }
  let(:prefillable_stable_id) { 2 }
  let(:types_de_champ_public) do
    [
      {
        type: :referentiel,
        referentiel:,
        referentiel_mapping: { "$.ok" => { prefill: "1", prefill_stable_id: prefillable_stable_id } },
      },
      { type: prefilled_type_de_champ_type, stable_id: prefillable_stable_id },
    ]
  end
  let(:procedure) { create(:procedure, types_de_champ_public:) }
  let(:dossier) { create(:dossier, procedure:) }
  let(:referentiel_champ) { dossier.champs.find(&:referentiel?) }
  # méthode et non let : relue à chaque appel, pour les matchers `change`
  def cible = dossier.reload.project_champs.find { it.stable_id == prefillable_stable_id }

  subject { referentiel_champ.update_external_data!(data:) }

  context 'when data is mapped to commune_de_polynesie' do
    let(:prefilled_type_de_champ_type) { :commune_de_polynesie }

    context 'with the exact label of the list' do
      let(:data) { { ok: 'Arue - Tahiti - 98701' } }

      it 'prefills the champ and its sous-champs' do
        subject
        expect(cible.value).to eq('Arue - Tahiti - 98701')
        expect(cible.prefilled).to be(true)
        expect(cible.ile).to eq('Tahiti')
        expect(cible.code_postal).to eq(98701)
      end
    end

    context 'with the label in another case, without accents' do
      let(:data) { { ok: '  arue - TAHITI - 98701 ' } }

      it { expect { subject }.to change { cible.value }.from(nil).to('Arue - Tahiti - 98701') }
    end

    context 'with the label of the code postal list' do
      let(:data) { { ok: '98701 - Arue - Tahiti' } }

      it { expect { subject }.to change { cible.value }.from(nil).to('Arue - Tahiti - 98701') }
    end

    context 'with a commune name alone, unique in the list' do
      let(:data) { { ok: 'arue' } }

      it { expect { subject }.to change { cible.value }.from(nil).to('Arue - Tahiti - 98701') }
    end

    context 'with a code postal shared by several communes' do
      let(:data) { { ok: 98701 } }

      it 'does not guess' do
        expect { subject }.not_to change { cible.value }.from(nil)
      end
    end

    context 'with an unknown commune' do
      let(:data) { { ok: 'Paris' } }

      it { expect { subject }.not_to change { cible.value }.from(nil) }
    end
  end

  context 'when data is mapped to code_postal_de_polynesie' do
    let(:prefilled_type_de_champ_type) { :code_postal_de_polynesie }

    context 'with the label of the commune list' do
      let(:data) { { ok: 'Arue - Tahiti - 98701' } }

      it { expect { subject }.to change { cible.value }.from(nil).to('98701 - Arue - Tahiti') }
    end

    context 'with a commune name alone, unique in the list' do
      let(:data) { { ok: 'Arue' } }

      it { expect { subject }.to change { cible.value }.from(nil).to('98701 - Arue - Tahiti') }
    end
  end

  describe 'target types offered to the administrateur' do
    subject { Referentiels::ReferentielPrefillComponent::MAPPING_TYPE_TO_TYPE_DE_CHAMP }

    it 'accepts the Polynesian location champs for string and integer columns' do
      expect(subject[:string]).to include('commune_de_polynesie', 'code_postal_de_polynesie')
      expect(subject[:integer_number]).to include('commune_de_polynesie', 'code_postal_de_polynesie')
    end
  end
end
