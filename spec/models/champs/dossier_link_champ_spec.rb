# frozen_string_literal: true

describe Champs::DossierLinkChamp, type: :model do
  let(:types_de_champ_public) { [{ type: :dossier_link, mandatory: }] }
  let(:procedure) { create(:procedure, types_de_champ_public:) }
  let(:dossier) { create(:dossier, procedure:) }
  let(:champ) { dossier.champs.first.tap { _1.update(value:) } }
  let(:value) { nil }
  let(:mandatory) { false }

  describe 'prefilling validations' do
    let(:linked_dossier) { create(:dossier) }
    describe 'value' do
      subject { champ.valid?(:prefill) }

      context 'when nil' do
        let(:value) { nil }

        it { expect(subject).to eq(true) }
      end

      context 'when empty' do
        let(:value) { '' }

        it { expect(subject).to eq(true) }
      end

      context 'when an integer' do
        let(:value) { linked_dossier.id }

        it { expect(subject).to eq(true) }
      end

      context 'when a string representing an integer' do
        let(:value) { linked_dossier.id.to_s }

        it { expect(subject).to eq(true) }
      end

      context 'when it can be casted as integer' do
        let(:value) { 'totoro' }

        it { expect(subject).to eq(false) }
      end
    end
  end

  describe 'validation' do
    subject { champ.validate(:champs_public_value) }

    context 'when not mandatory' do
      let(:mandatory) { false }
      let(:value) { nil }
      it { is_expected.to be_truthy }
    end

    context 'when mandatory' do
      let(:mandatory) { true }
      context 'when valid id' do
        let(:value) { create(:dossier).id }
        it { is_expected.to be_truthy }
      end

      context 'when invalid id' do
        let(:value) { 'kthxbye' }
        it { is_expected.to be_falsey }
      end
    end

    context 'when the value is the number of its own dossier' do
      let(:value) { dossier.id.to_s }

      it do
        is_expected.to be_falsey
        expect(champ.errors.map(&:type)).to eq([:self_reference])
      end

      it 'is rejected by prefill too' do
        expect(champ.valid?(:prefill)).to be_falsey
      end

      context 'in a private annotation' do
        let(:procedure) { create(:procedure, types_de_champ_private: [{ type: :dossier_link }]) }
        let(:champ) { dossier.project_champs_private.first.tap { _1.update(value:) } }

        it do
          expect(champ.validate(:champs_private_value)).to be_falsey
          expect(champ.errors.map(&:type)).to eq([:self_reference])
        end
      end

      context 'in a repetition' do
        let(:types_de_champ_public) { [{ type: :repetition, mandatory: true, children: [{ type: :dossier_link }] }] }
        let(:dossier) { create(:dossier, :with_populated_champs, procedure:) }
        let(:champ) { dossier.project_champs_public.first.rows.first.first.tap { _1.update(value:) } }

        it do
          is_expected.to be_falsey
          expect(champ.errors.map(&:type)).to eq([:self_reference])
        end
      end
    end
  end

  describe 'validation when limited to some procedures' do
    let(:cible) { create(:procedure, :published, libelle: 'Démarche cible') }
    let(:options) { { procedures_limit: '1', dossier_link_procedure_ids: [cible.id] } }
    let(:types_de_champ_public) { [{ type: :dossier_link, mandatory: false, **options }] }
    let(:user) { create(:user) }
    let(:dossier) { create(:dossier, procedure:, user:) }

    subject(:error_types) do
      champ.validate(:champs_public_value)
      champ.errors.map(&:type)
    end

    context 'with a dossier of the user in the target' do
      let(:value) { create(:dossier, :en_construction, procedure: cible, user:).id.to_s }
      it { is_expected.to be_empty }
    end

    # pf: signale l'arrivée de la règle stricte d'upstream, qui refuse le dossier d'un autre compte.
    # Un agent ou un employé cite légitimement un dossier déposé par quelqu'un d'autre.
    context 'with a dossier of another account in the target' do
      let(:value) { create(:dossier, :en_construction, procedure: cible, user: create(:user)).id.to_s }
      it { is_expected.to be_empty }
    end

    context 'with a dossier of another procedure' do
      let(:value) { create(:dossier, :en_construction, user:).id.to_s }

      it do
        is_expected.to eq([:not_in_allowed_procedures])
        expect(champ.errors.full_messages.join).to include('« Démarche cible »')
      end

      context 'when the target has been discarded' do
        before { cible.discard! }

        it 'still names it' do
          is_expected.to eq([:not_in_allowed_procedures])
          expect(champ.errors.full_messages.join).to include('« Démarche cible »')
        end
      end

      context 'when the option is enabled without any procedure' do
        let(:options) { { procedures_limit: '1', dossier_link_procedure_ids: [] } }
        it { is_expected.to be_empty }
      end

      context 'in a private annotation' do
        let(:procedure) { create(:procedure, types_de_champ_private: [{ type: :dossier_link, **options }]) }
        let(:champ) { dossier.project_champs_private.first.tap { _1.update(value:) } }

        it do
          champ.validate(:champs_private_value)
          expect(champ.errors.map(&:type)).to eq([:not_in_allowed_procedures])
        end
      end
    end

    context 'with a brouillon of the target' do
      let(:value) { create(:dossier, procedure: cible, user:).id.to_s }
      it { is_expected.to eq([:brouillon_not_allowed]) }
    end

    context 'with an unknown number' do
      let(:value) { '99999999' }
      it { is_expected.to eq([:not_found]) }
    end

    context 'with a number followed by text' do
      let(:value) { "#{create(:dossier, :en_construction, procedure: cible, user:).id} abc" }
      it { is_expected.to eq([:not_found]) }
    end

    context 'with its own number' do
      let(:value) { dossier.id.to_s }
      it { is_expected.to eq([:self_reference]) }
    end
  end

  # pf: « Autre numéro », même mécanisme que les listes déroulantes
  describe 'another number' do
    let(:champ) { dossier.project_champs_public.first }

    it 'switches to another number, then back to the list' do
      champ.assign_attributes(value: '__other__', value_other: '123')
      expect(champ).to have_attributes(value: '123', value_other: '123', other?: true)

      champ.assign_attributes(value: '456', value_other: '123')
      expect(champ).to have_attributes(value: '456', value_other: '', other?: false)
    end

    it 'ignores the spaces around a pasted number' do
      champ.value = " 123\u00A0"
      expect(champ.value).to eq('123')

      champ.assign_attributes(value: '__other__', value_other: ' 456 ')
      expect(champ.value).to eq('456')
    end

    it 'leaves value_json untouched for a plain number' do
      champ.value = '123'
      expect(champ.value_json).to be_nil
    end
  end

  describe '#linkable_dossiers_for' do
    let(:user) { create(:user) }
    let(:cible) { create(:procedure, :published) }
    let(:other_cible) { create(:procedure, :published) }
    let(:types_de_champ_public) { [{ type: :dossier_link, procedures_limit: '1', dossier_link_procedure_ids: [cible.id, other_cible.id, procedure_without_dossier.id] }] }
    let(:procedure_without_dossier) { create(:procedure, :published) }
    let(:dossier) { create(:dossier, :en_construction, procedure:, user:) }
    let(:champ) { dossier.project_champs_public.first }

    let!(:old) { create(:dossier, :en_instruction, procedure: cible, user:, depose_at: 2.months.ago) }
    let!(:recent) { create(:dossier, :en_construction, procedure: cible, user:, depose_at: 1.day.ago) }
    let!(:in_other_cible) { create(:dossier, :accepte, procedure: other_cible, user:) }

    before do
      create(:dossier, procedure: cible, user:) # brouillon
      create(:dossier, :en_construction, procedure: cible, user:, hidden_by_user_at: 1.day.ago)
      create(:dossier, :en_construction, procedure: cible, user: create(:user))
      create(:dossier, :en_construction, user:)
    end

    it 'returns the submitted dossiers of the user, newest first, by procedure' do
      expect(champ.linkable_dossiers_for(user)).to eq({ cible => [recent, old], other_cible => [in_other_cible] })
    end

    it 'never proposes the current dossier' do
      champ.type_de_champ.update!(dossier_link_procedure_ids: [procedure.id])
      expect(champ.linkable_dossiers_for(user)).to eq({})
    end
  end
end
