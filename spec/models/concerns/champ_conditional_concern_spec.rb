# frozen_string_literal: true

describe ChampConditionalConcern do
  include Logic

  let(:procedure) { create(:procedure, types_de_champ_public: [{ type: :decimal_number, stable_id: 99 }, { type: :decimal_number, stable_id: 999, condition: }]) }
  let(:dossier) { create(:dossier, :en_construction, :with_populated_champs, procedure:) }
  let(:champ) { dossier.champs.find { _1.stable_id == 99 }.tap { _1.update_column(:value, '1.1234') } }
  let(:last_champ) { dossier.champs.find { _1.stable_id == 999 }.tap { _1.update_column(:value, '1.1234') } }
  let(:condition) { nil }

  describe '#dependent_conditions?' do
    context "when there are no condition" do
      it { expect(champ.dependent_conditions?).to eq(false) }
    end

    context "when other tdc has a condition" do
      let(:condition) { ds_eq(champ_value(99), constant(1)) }

      it { expect(champ.dependent_conditions?).to eq(true) }
    end
  end

  describe '#visible?' do
    context "when there are no condition" do
      it {
        expect(champ.visible?).to eq(true)
        expect(champ.valid?(:champs_public_value)).to eq(false)

        expect(last_champ.visible?).to eq(true)
        expect(last_champ.valid?(:champs_public_value)).to eq(false)
      }
    end

    context "when other tdc has a condition" do
      let(:condition) { ds_eq(champ_value(99), constant(1)) }

      it {
        expect(champ.visible?).to eq(true)
        expect(champ.valid?(:champs_public_value)).to eq(false)

        expect(last_champ.visible?).to eq(false)
        expect(last_champ.valid?(:champs_public_value)).to eq(true)
      }
    end

    context 'inside a repetition' do
      let(:procedure) do
        create(:procedure, :published, types_de_champ_public: [
          {
            type: :repetition,
            children: [{ type: :yes_no }],
            condition:,
          },
        ])
      end

      let(:dossier) { create(:dossier, :with_populated_champs, procedure:) }
      let(:first_repet) { dossier.champs.find { it.type == "Champs::RepetitionChamp" } }
      let(:first_yes_no) { dossier.champs.find { it.type == "Champs::YesNoChamp" && it.row_id == first_repet.row_id } }

      context 'when the repetition is visible' do
        let(:condition) { nil }

        it 'the enclosed champ is hidden' do
          expect(first_repet.visible?).to be true
          expect(first_yes_no.visible?).to be true
        end
      end

      context 'when the repetition is hidden' do
        let(:condition) { ds_eq(constant(true), constant(false)) }

        it 'the enclosed champ is hidden' do
          expect(first_repet.visible?).to be false
          expect(first_yes_no.visible?).to be false
        end
      end
    end
  end

  describe '#submitted_filled?' do
    context 'when dossier on submitted revision' do
      it { expect(champ.submitted_filled?).to be_falsey }
    end

    context 'when dossier not on submitted revision' do
      before {
        procedure.publish!(procedure.administrateurs.first)
        dossier
        procedure.publish_revision!(procedure.administrateurs.first)
        dossier.reload.rebase!
        dossier.reload
      }

      it { expect(champ.submitted_filled?).to be_truthy }

      context 'when champ is empty' do
        before { champ.update(value: nil) }
        it { expect(champ.submitted_filled?).to be_falsey }
      end
    end
  end

  # pf: une case à cocher jamais enregistrée (annotation ajoutée après coup, ou jamais touchée) n'existe pas
  # en base ; la condition « case = non » doit la traiter comme décochée, sinon le champ conditionné reste masqué
  # (et son caractère obligatoire ne bloque plus la décision). Cas DBS 3899 : « Pas de laissez-passer ».
  describe 'source case à cocher absente en base' do
    let(:procedure) do
      create(:procedure, types_de_champ_private: [
        { type: :checkbox, stable_id: 10, libelle: 'Pas de laissez-passer' },
        { type: :piece_justificative, stable_id: 11, mandatory: true, condition: ds_eq(champ_value(10), constant(false)) },
      ])
    end
    let(:dossier) do
      create(:dossier, :en_instruction, procedure:).tap do |d|
        d.champs.where(stable_id: 10).destroy_all # comme une annotation ajoutée après la création du dossier
        d.reload
      end
    end
    let(:annotation) { dossier.project_champs_private.find { _1.stable_id == 11 } }

    it 'rend le champ conditionné visible, donc obligatoire' do
      expect(dossier.champs.where(stable_id: 10)).to be_empty
      expect(annotation.visible?).to be(true)
      expect(dossier.any_annotations_privees_with_errors?).to be(true)
    end

    it 'masque le champ conditionné quand la case est cochée' do
      dossier.project_champs_private.find { _1.stable_id == 10 }.update!(value: 'true')
      dossier.reload
      expect(annotation.visible?).to be(false)
      expect(dossier.any_annotations_privees_with_errors?).to be(false)
    end
  end
end
