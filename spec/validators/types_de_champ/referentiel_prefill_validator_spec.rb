# frozen_string_literal: true

require 'rails_helper'

RSpec.describe TypesDeChamp::ReferentielPrefillValidator do
  let(:mapping) { { '$.Fin de mandat' => { 'type' => 'date', 'prefill' => '1', 'prefill_stable_id' => target } } }
  let(:target) { '502' }
  let(:referentiel_type) { :referentiel_de_polynesie }
  let(:referentiel) { create(:baserow_referentiel) }
  let(:referentiel_params) { { type: referentiel_type, libelle: 'Association', stable_id: 500, referentiel:, referentiel_mapping: mapping } }
  let(:types_de_champ_public) { [referentiel_params, { type: :date, stable_id: 502 }] }
  let(:types_de_champ_private) { [] }
  let(:procedure) { create(:procedure, types_de_champ_public:, types_de_champ_private:) }

  def prefill_errors(context)
    procedure.validate(context)
    procedure.errors.full_messages.grep(/préremplissage/)
  end

  it 'accepte une cible présente' do
    expect(prefill_errors(:types_de_champ_public_editor)).to be_empty
  end

  context 'quand la cible n’existe plus' do
    let(:target) { '66098' }

    it 'nomme la colonne et désigne le référentiel' do
      expect(prefill_errors(:types_de_champ_public_editor)).to contain_exactly(include('Fin de mandat'))
      expect(procedure.errors.map { _1.options[:type_de_champ]&.stable_id }).to include(500)
    end

    it 'bloque la publication' do
      expect(prefill_errors(:publication)).to be_present
    end

    context 'avec un référentiel API' do
      let(:referentiel_type) { :referentiel }
      let(:referentiel) { create(:api_referentiel, :exact_match) }

      it { expect(prefill_errors(:types_de_champ_public_editor)).to be_present }
    end

    context 'avec un référentiel dans un bloc répétable' do
      let(:types_de_champ_public) { [{ type: :repetition, children: [referentiel_params] }] }

      it { expect(prefill_errors(:types_de_champ_public_editor)).to be_present }
    end

    context 'avec un référentiel en annotation privée' do
      let(:types_de_champ_public) { [] }
      let(:types_de_champ_private) { [referentiel_params] }

      it { expect(prefill_errors(:types_de_champ_private_editor)).to be_present }
    end

    context 'quand le préremplissage est décoché' do
      let(:mapping) { { '$.Fin de mandat' => { 'type' => 'date', 'prefill' => '0', 'prefill_stable_id' => target } } }

      it { expect(prefill_errors(:types_de_champ_public_editor)).to be_empty }
    end
  end

  context 'quand un champ public préremplit une annotation privée' do
    let(:types_de_champ_public) { [referentiel_params] }
    let(:types_de_champ_private) { [{ type: :date, stable_id: 502 }] }

    it { expect(prefill_errors(:types_de_champ_public_editor)).to be_empty }
  end
end
