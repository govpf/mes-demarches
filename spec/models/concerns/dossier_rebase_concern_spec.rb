# frozen_string_literal: true

describe DossierRebaseConcern do
  describe '#can_rebase?' do
    let(:procedure) { create(:procedure, types_de_champ_public: [{ mandatory: true }, { type: :yes_no, mandatory: false }], types_de_champ_private: [{}]) }
    let(:attestation_template) { procedure.draft_revision.attestation_acceptation_template.find_or_revise! }
    let(:type_de_champ) { procedure.active_revision.types_de_champ_public.find { |tdc| !tdc.mandatory? } }
    let(:private_type_de_champ) { procedure.active_revision.types_de_champ_private.first }
    let(:mandatory_type_de_champ) { procedure.active_revision.types_de_champ_public.find(&:mandatory?) }

    context 'on unpublished procedure' do
      context 'en_construction' do
        let(:dossier) { create(:dossier, :en_construction, procedure: procedure) }

        it 'should be false' do
          expect(dossier.pending_changes).to be_empty
          expect(dossier.can_rebase?).to be_falsey
        end
      end
    end

    context 'en_construction' do
      let(:dossier) { create(:dossier, :en_construction, procedure: procedure) }

      before do
        procedure.publish!(procedure.administrateurs.first)
        procedure.reload
        dossier
      end

      context 'with added type de champ' do
        before do
          procedure.draft_revision.add_type_de_champ({
            type_champ: TypeDeChamp.type_champs.fetch(:text),
            libelle: "Un champ text",
          })
          procedure.publish_revision!(procedure.administrateurs.first)
          dossier.reload
        end

        it 'should be true' do
          expect(dossier.pending_changes).not_to be_empty
          expect(dossier.can_rebase?).to be_truthy
        end
      end
    end

    context 'en_instruction' do
      let(:dossier) { create(:dossier, :en_instruction, procedure: procedure) }

      before do
        procedure.publish!(procedure.administrateurs.first)
        procedure.reload
        dossier
      end

      context 'with added type de champ' do
        before do
          procedure.draft_revision.add_type_de_champ({
            type_champ: TypeDeChamp.type_champs.fetch(:text),
            libelle: "Un champ text",
          })
          procedure.publish_revision!(procedure.administrateurs.first)
          dossier.reload
        end

        it 'should be true' do
          expect(dossier.pending_changes).not_to be_empty
          expect(dossier.can_rebase?).to be_truthy
        end
      end
    end

    context 'accepte' do
      let(:dossier) { create(:dossier, :accepte, procedure: procedure) }

      before do
        procedure.publish!(procedure.administrateurs.first)
        procedure.reload
        dossier
      end

      context 'with added type de champ' do
        before do
          procedure.draft_revision.add_type_de_champ({
            type_champ: TypeDeChamp.type_champs.fetch(:text),
            libelle: "Un champ text",
          })
          procedure.publish_revision!(procedure.administrateurs.first)
          dossier.reload
        end

        it 'should be true' do
          expect(dossier.pending_changes).not_to be_empty
          expect(dossier.can_rebase?).to be_falsey
        end
      end
    end

    context 'dossier de test sur la révision brouillon' do
      let(:dossier) { create(:dossier, :en_instruction, procedure: procedure) }

      before do
        procedure.publish!(procedure.administrateurs.first)
        procedure.draft_revision.add_type_de_champ({
          type_champ: TypeDeChamp.type_champs.fetch(:text),
          libelle: "Un champ text",
        })
        procedure.reload
        dossier.update_column(:revision_id, procedure.draft_revision_id)
        dossier.reload
      end

      it 'ne doit pas être rebasé vers la révision publiée' do
        expect(dossier.revision).to be_draft
        expect(dossier.can_rebase?).to be_falsey
      end

      it 'reste sur la révision brouillon après rebase!' do
        expect { dossier.rebase! }.not_to change { dossier.reload.revision_id }
      end
    end
  end

  describe "#rebase" do
    let(:procedure) { create(:procedure, types_de_champ_public:, types_de_champ_private:) }
    let(:types_de_champ_public) do
      [
        { type: :text, mandatory: true, stable_id: 1 },
        {
          type: :repetition, stable_id: 101, mandatory: true, children: [
            { type: :text, stable_id: 102 },
          ],
        },
        { type: :datetime, stable_id: 103 },
        { type: :yes_no, stable_id: 104 },
        { type: :integer_number, stable_id: 105 },
      ]
    end
    let(:types_de_champ_private) { [{ type: :text, stable_id: 11 }] }
    let(:dossier) { create(:dossier, :with_entreprise, procedure: procedure) }
    let(:types_de_champ) { procedure.active_revision.types_de_champ }

    let(:text_type_de_champ) { types_de_champ.find { _1.stable_id == 1 } }
    let(:repetition_type_de_champ) { types_de_champ.find { _1.stable_id == 101 } }
    let(:repetition_text_type_de_champ) { types_de_champ.find { _1.stable_id == 102 } }
    let(:datetime_type_de_champ) { types_de_champ.find { _1.stable_id == 103 } }
    let(:yes_no_type_de_champ) { types_de_champ.find { _1.stable_id == 104 } }

    let(:text_champ) { dossier.project_champs_public.find { _1.stable_id == 1 } }
    let(:repetition_champ) { dossier.project_champs_public.find { _1.stable_id == 101 } }
    let(:datetime_champ) { dossier.project_champs_public.find { _1.stable_id == 103 } }

    let(:rebased_text_champ) { dossier.project_champs_public.find { _1.stable_id == 1 } }
    let(:rebased_repetition_champ) { dossier.project_champs_public.find { _1.stable_id == 101 } }
    let(:rebased_datetime_champ) { dossier.project_champs_public.find { _1.stable_id == 103 } }
    let(:rebased_number_champ) { dossier.project_champs_public.find { _1.stable_id == 105 } }

    let(:rebased_new_repetition_champ) { dossier.project_champs_public.find { _1.libelle == "une autre repetition" } }

    let(:private_text_type_de_champ) { types_de_champ.find { _1.stable_id == 11 } }
    let(:rebased_private_text_champ) { dossier.project_champs_private.find { _1.stable_id == 11 } }

    context "when revision is published" do
      before do
        procedure.publish!(procedure.administrateurs.first)
        procedure.draft_revision.add_type_de_champ({
          type_champ: TypeDeChamp.type_champs.fetch(:text),
          libelle: "Un champ text",
        })
        procedure.draft_revision.add_type_de_champ({
          type_champ: TypeDeChamp.type_champs.fetch(:piece_justificative),
          libelle: "Un champ pj",
        })
        procedure.draft_revision.find_and_ensure_exclusive_use(text_type_de_champ.stable_id).update(mandatory: false, libelle: "nouveau libelle")
        procedure.draft_revision.find_and_ensure_exclusive_use(datetime_type_de_champ.stable_id).update(type_champ: TypeDeChamp.type_champs.fetch(:date))
        procedure.draft_revision.find_and_ensure_exclusive_use(repetition_text_type_de_champ.stable_id).update(libelle: "nouveau libelle dans une repetition")
        procedure.draft_revision.add_type_de_champ({
          type_champ: TypeDeChamp.type_champs.fetch(:checkbox),
          libelle: "oui ou non",
          parent_stable_id: repetition_type_de_champ.stable_id,
        })
        procedure.draft_revision.remove_type_de_champ(yes_no_type_de_champ.stable_id)
        new_repetition_type_de_champ = procedure.draft_revision.add_type_de_champ({
          type_champ: TypeDeChamp.type_champs.fetch(:repetition),
          libelle: "une autre repetition",
          mandatory: true,
        })
        procedure.draft_revision.add_type_de_champ({
          type_champ: TypeDeChamp.type_champs.fetch(:text),
          libelle: "un champ text dans une autre repetition",
          parent_stable_id: new_repetition_type_de_champ.stable_id,
        })
        procedure.draft_revision.add_type_de_champ({
          type_champ: TypeDeChamp.type_champs.fetch(:date),
          libelle: "un champ date dans une autre repetition",
          parent_stable_id: new_repetition_type_de_champ.stable_id,
        })

        datetime_champ.update(value: Time.zone.now.to_s)
        text_champ.update(value: 'bonjour')
        text_champ.type_de_champ
        # Add two rows then remove previous to last row in order to create a "hole" in the sequence
        repetition_champ.add_row(updated_by: 'test')
        repetition_champ.add_row(updated_by: 'test')
        repetition_champ.dossier.champs.where(row_id: repetition_champ.row_ids[-2]).destroy_all
        dossier.reload
      end

      it "updates the brouillon champs with the latest revision changes", :slow do
        expect(dossier.revision).to eq(procedure.published_revision)
        expect(dossier.project_champs_public.size).to eq(5)
        expect(dossier.champs.count(&:public?)).to eq(6)
        expect(repetition_champ.rows.size).to eq(2)
        expect(repetition_champ.rows[0].size).to eq(1)
        expect(repetition_champ.rows[1].size).to eq(1)

        procedure.publish_revision!(procedure.administrateurs.first)
        perform_enqueued_jobs
        procedure.reload
        dossier.reload

        expect(procedure.revisions.size).to eq(3)
        expect(dossier.revision).to eq(procedure.published_revision)
        expect(dossier.project_champs_public.size).to eq(7)
        expect(dossier.champs.count(&:public?)).to eq(7)
        expect(rebased_text_champ.value).to eq(text_champ.value)
        expect(rebased_text_champ.type_de_champ).not_to eq(text_champ.type_de_champ)
        expect(rebased_datetime_champ.type_champ).to eq(TypeDeChamp.type_champs.fetch(:date))
        expect(rebased_datetime_champ.value).to be_nil
        expect(rebased_repetition_champ.rows.size).to eq(2)
        expect(rebased_repetition_champ.rows[0].size).to eq(2)
        expect(rebased_repetition_champ.rows[1].size).to eq(2)
        expect(rebased_text_champ.rebased_at).not_to be_nil
        expect(rebased_datetime_champ.rebased_at).not_to be_nil
        expect(rebased_number_champ.rebased_at).to be_nil
        expect(rebased_new_repetition_champ).not_to be_nil
        expect(rebased_new_repetition_champ.rows.size).to eq(1)
        expect(rebased_new_repetition_champ.rows[0].size).to eq(2)

        dossier.passer_en_construction!
        procedure.draft_revision.find_and_ensure_exclusive_use(private_text_type_de_champ.stable_id).update(type_champ: TypeDeChamp.type_champs.fetch(:textarea))
        procedure.publish_revision!(procedure.administrateurs.first)
        perform_enqueued_jobs
        procedure.reload
        dossier.reload

        expect(rebased_private_text_champ.type_champ).to eq(TypeDeChamp.type_champs.fetch(:textarea))
        expect(rebased_private_text_champ.type).to eq("Champs::TextareaChamp")
      end
    end

    context 'rebase en construction' do
      subject { dossier.rebase! }

      context 'procedure not published' do
        let(:procedure) { create(:procedure, :draft, types_de_champ_public:, types_de_champ_private:) }
        let(:dossier) { create(:dossier, :en_construction, procedure:) }

        it 'is noop' do
          expect { subject }.not_to change { dossier.reload.project_champs_public[0].rebased_at }
          expect { subject }.not_to change { dossier.updated_at }
        end
      end
    end
  end

  context 'small grained' do
    subject do
      procedure.publish_revision!(procedure.administrateurs.first)
      perform_enqueued_jobs

      dossier.reload
    end

    context 'with a procedure with a dropdown tdc' do
      let!(:procedure) do
        create(:procedure).tap do |p|
          p.draft_revision.add_type_de_champ(type_champ: :drop_down_list, libelle: 'l1', drop_down_options: ["option", "v1"])
          p.publish!(p.administrateurs.first)
        end
      end
      let!(:dossier) { create(:dossier, procedure: procedure) }

      context 'when a dropdown option is added' do
        before do
          dossier.project_champs_public.first.update(value: 'v1')

          stable_id = procedure.draft_revision.types_de_champ.find { _1.libelle == 'l1' }
          tdc_to_update = procedure.draft_revision.find_and_ensure_exclusive_use(stable_id)
          tdc_to_update.update(drop_down_options: ["option", "updated", "v1"])
        end

        it { expect { subject }.not_to change { dossier.project_champs_public.first.to_s } }
      end

      context 'when a dropdown option is removed' do
        before do
          dossier.project_champs_public.first.update(value: 'v1')

          stable_id = procedure.draft_revision.types_de_champ.find { _1.libelle == 'l1' }
          tdc_to_update = procedure.draft_revision.find_and_ensure_exclusive_use(stable_id)
          tdc_to_update.update(drop_down_options: ["option", "updated"])
        end

        it { expect { subject }.not_to change { dossier.project_champs_public.first.to_s } }
      end

      context 'when a dropdown unused option is removed' do
        before do
          dossier.project_champs_public.first.update(value: 'v1')

          stable_id = procedure.draft_revision.types_de_champ.find { _1.libelle == 'l1' }
          tdc_to_update = procedure.draft_revision.find_and_ensure_exclusive_use(stable_id)
          tdc_to_update.update(drop_down_options: ["v1", "updated"])
        end

        it { expect { subject }.not_to change { dossier.project_champs_public.first.to_s } }
      end
    end

    context 'with a procedure with a multiple dropdown tdc' do
      let!(:procedure) do
        create(:procedure).tap do |p|
          p.draft_revision.add_type_de_champ(type_champ: :multiple_drop_down_list, libelle: 'l1', drop_down_options: ["option", "v1"])
          p.publish!(p.administrateurs.first)
        end
      end
      let!(:dossier) { create(:dossier, procedure: procedure) }

      context 'when a dropdown option is added' do
        before do
          dossier.project_champs_public.first.update(value: '["v1"]')

          stable_id = procedure.draft_revision.types_de_champ.find { _1.libelle == 'l1' }
          tdc_to_update = procedure.draft_revision.find_and_ensure_exclusive_use(stable_id)
          tdc_to_update.update(drop_down_options: ["option", "updated", "v1"])
        end

        it { expect { subject }.not_to change { dossier.project_champs_public.first.to_s } }
      end

      context 'when a dropdown option is removed' do
        before do
          dossier.project_champs_public.first.update(value: '["v1", "option"]')

          stable_id = procedure.draft_revision.types_de_champ.find { _1.libelle == 'l1' }
          tdc_to_update = procedure.draft_revision.find_and_ensure_exclusive_use(stable_id)
          tdc_to_update.update(drop_down_options: ["option", "updated"])
        end

        it { expect { subject }.not_to change { dossier.project_champs_public.first.to_s } }
      end

      context 'when a dropdown unused option is removed' do
        before do
          dossier.project_champs_public.first.update(value: '["v1"]')

          stable_id = procedure.draft_revision.types_de_champ.find { _1.libelle == 'l1' }
          tdc_to_update = procedure.draft_revision.find_and_ensure_exclusive_use(stable_id)
          tdc_to_update.update(drop_down_options: ["v1", "updated"])
        end

        it { expect { subject }.not_to change { dossier.project_champs_public.first.to_s } }
      end
    end

    context 'with a procedure with a linked dropdown tdc' do
      let!(:procedure) do
        create(:procedure).tap do |p|
          p.draft_revision.add_type_de_champ(type_champ: :linked_drop_down_list, libelle: 'l1', drop_down_options: ["--titre1--", "option", "v1", "--titre2--", "option2", "v2"])
          p.publish!(p.administrateurs.first)
        end
      end
      let!(:dossier) { create(:dossier, procedure: procedure) }

      context 'when a dropdown option is added' do
        before do
          dossier.project_champs_public.first.update(value: '["titre1",""]')

          stable_id = procedure.draft_revision.types_de_champ.find { _1.libelle == 'l1' }
          tdc_to_update = procedure.draft_revision.find_and_ensure_exclusive_use(stable_id)
          tdc_to_update.update(drop_down_options: ["--titre1--", "option", "v1", "updated", "--titre2--", "option2", "v2"])
        end

        it { expect { subject }.not_to change { dossier.project_champs_public.first.to_s } }
      end

      context 'when a dropdown option is removed' do
        before do
          dossier.project_champs_public.first.update(value: '["titre2","option2"]')

          stable_id = procedure.draft_revision.types_de_champ.find { _1.libelle == 'l1' }
          tdc_to_update = procedure.draft_revision.find_and_ensure_exclusive_use(stable_id)
          tdc_to_update.update(drop_down_options: ["--titre1--", "option", "updated", "--titre2--", "v2"])
        end

        it { expect { subject }.to change { dossier.project_champs_public.first.to_s }.from('titre2 / option2').to('titre2') }
      end

      context 'when a dropdown unused option is removed' do
        before do
          dossier.project_champs_public.first.update(value: '["titre2",""]')

          stable_id = procedure.draft_revision.types_de_champ.find { _1.libelle == 'l1' }
          tdc_to_update = procedure.draft_revision.find_and_ensure_exclusive_use(stable_id)
          tdc_to_update.update(drop_down_options: ["--titre1--", "v1", "updated", "--titre2--", "option2", "v2"])
        end

        it { expect { subject }.not_to change { dossier.project_champs_public.first.to_s } }
      end
    end

    context 'with a procedure with a carte tdc' do
      let!(:procedure) do
        create(:procedure).tap do |p|
          champ = p.draft_revision.add_type_de_champ(type_champ: :carte, libelle: 'l1', cadastres: true)
          p.publish!(p.administrateurs.first)
        end
      end
      let!(:dossier) { create(:dossier, procedure: procedure) }

      context 'and the cadastre are removed' do
        before do
          dossier.project_champs_public.first.update(value: 'v1', geo_areas: [build(:geo_area, :cadastre)])

          stable_id = procedure.draft_revision.types_de_champ.find { _1.libelle == 'l1' }
          tdc_to_update = procedure.draft_revision.find_and_ensure_exclusive_use(stable_id)
          tdc_to_update.update(cadastres: false)
        end

        it { expect { subject }.to change { dossier.project_champs_public.first.cadastres.count }.from(1).to(0) }
      end
    end

    # pf: formule ajoutée dans un bloc répétable : le rebase crée le champ
    # formule de chaque ligne existante, avec sa valeur.
    context 'when a formule tdc is added in a repetition' do
      let!(:procedure) do
        create(:procedure, :published, types_de_champ_public: [
          { type: :repetition, libelle: 'Lignes', mandatory: false, children: [{ type: :integer_number, libelle: 'Prix' }] },
        ])
      end
      let!(:dossier) { create(:dossier, procedure:) }
      let(:bloc_tdc) { dossier.revision.types_de_champ.find(&:repetition?) }
      let(:prix_tdc) { dossier.revision.types_de_champ.find { _1.libelle == 'Prix' } }
      let!(:row_ids) do
        dossier.repetition_row_ids(bloc_tdc).each { dossier.repetition_remove_row(bloc_tdc, _1, updated_by: 'test') }
        [10, 20].map do |valeur|
          row_id = dossier.repetition_add_row(bloc_tdc, updated_by: 'test')
          dossier.champ_for_update(prix_tdc, row_id:, updated_by: 'test').update!(value: valeur.to_s)
          row_id
        end
      end

      before do
        draft = procedure.draft_revision
        bloc = draft.types_de_champ.find(&:repetition?)
        prix = draft.types_de_champ.find { _1.libelle == 'Prix' }
        draft.add_type_de_champ(
          type_champ: :formule, libelle: 'Montant', parent_stable_id: bloc.stable_id,
          after_stable_id: prix.stable_id, formule_expression: "{tdc#{prix.stable_id}} * 3"
        )
        procedure.publish_revision!(procedure.administrateurs.first)
      end

      it 'creates the row formule champ of each existing row with its value' do
        Dossier.find(dossier.id).rebase!

        montant = procedure.reload.active_revision.types_de_champ.find { _1.libelle == 'Montant' }
        champs = Champ.where(dossier_id: dossier.id, stable_id: montant.stable_id, stream: Champ::MAIN_STREAM)
        expect(champs.to_h { [_1.row_id, _1.read_attribute(:value)] }).to eq(row_ids.zip(['30', '60']).to_h)
      end
    end

    context 'with a procedure with 2 tdc' do
      let!(:procedure) do
        create(:procedure, :published, types_de_champ_public: [{ type: :text, libelle: 'l1' }, { type: :text, libelle: 'l2' }])
      end
      let!(:dossier) { create(:dossier, procedure: procedure) }

      def champ_libelles = dossier.revision.types_de_champ_public.map(&:libelle)

      context 'when a tdc is added in the middle' do
        before do
          added_tdc = procedure.draft_revision.add_type_de_champ(type_champ: :text, libelle: 'l3')
          procedure.draft_revision.move_type_de_champ(added_tdc.stable_id, 1)
        end

        it { expect { subject }.to change { champ_libelles }.from(['l1', 'l2']).to(['l1', 'l3', 'l2']) }
      end

      # pf: quand un champ formule est ajouté dans une nouvelle révision, le
      # rebase doit créer le champ en BDD avec sa valeur calculée pour que
      # les tableaux instructeur l'affichent correctement.
      context 'when a formule tdc is added' do
        before do
          # Étape 1 : ajouter un champ Montant et publier
          procedure.draft_revision.add_type_de_champ(
            type_champ: :integer_number, libelle: 'Montant',
            after_stable_id: procedure.draft_revision.types_de_champ_public.last.stable_id
          )
          procedure.publish_revision!(procedure.administrateurs.first)
          # Rebaser le dossier pour qu'il voie le champ Montant
          dossier.reload
          dossier.rebase!
          dossier.reload

          # L'usager remplit le champ Montant
          montant = dossier.project_champs_public.find { _1.libelle == 'Montant' }
          montant.update!(value: '100')

          # Étape 2 : l'admin ajoute un champ formule dans la prochaine révision
          montant_tdc = procedure.draft_revision.types_de_champ.find { _1.libelle == 'Montant' }
          expr, _deps = FormulaExpressionService.convert_to_stable_ids('{Montant} * 2', procedure.draft_revision)
          procedure.draft_revision.add_type_de_champ(
            type_champ: :formule, libelle: 'Double', formule_expression: expr,
            after_stable_id: montant_tdc.stable_id
          )
        end

        it 'creates the formule champ with its computed value on rebase' do
          procedure.publish_revision!(procedure.administrateurs.first)
          dossier.reload
          dossier.rebase!
          dossier.reload

          formule_champ = dossier.champs.find { _1.libelle == 'Double' }
          expect(formule_champ).to be_present
          expect(formule_champ).to be_persisted
          expect(formule_champ.value).to eq('200')
        end

        # pf: cas qui faisait planter le rebase avec
        # 'Can not write to "main" stream on a dossier "en construction"'
        # avant le fix (système d'écriture stream main bypassée par
        # system_write: true).
        context 'on a dossier en_construction' do
          before do
            dossier.passer_en_construction!
            dossier.reload
          end

          it 'creates the formule champ in main stream with its computed value' do
            procedure.publish_revision!(procedure.administrateurs.first)
            dossier.reload
            expect { dossier.rebase! }.not_to raise_error
            dossier.reload

            formule_champ = dossier.champs.find { _1.libelle == 'Double' && _1.stream == Champ::MAIN_STREAM }
            expect(formule_champ).to be_present
            expect(formule_champ).to be_persisted
            expect(formule_champ.value).to eq('200')

            # pas de pollution du user_buffer
            expect(Champ.where(dossier_id: dossier.id, stream: Champ::USER_BUFFER_STREAM,
                               stable_id: formule_champ.stable_id)).to be_empty
          end
        end
      end

      context 'when the first tdc is removed' do
        before do
          stable_id = procedure.draft_revision.types_de_champ.find { _1.libelle == 'l1' }
          tdc_to_remove = procedure.draft_revision.find_and_ensure_exclusive_use(stable_id)
          procedure.draft_revision.remove_type_de_champ(tdc_to_remove.stable_id)
        end

        it { expect { subject }.to change { champ_libelles }.from(['l1', 'l2']).to(['l2']) }
      end

      context 'when the second tdc is moved at the first place' do
        before do
          stable_id = procedure.draft_revision.types_de_champ.find { _1.libelle == 'l2' }
          procedure.draft_revision.move_type_de_champ(stable_id, 0)
        end

        it { expect { subject }.to change { champ_libelles }.from(['l1', 'l2']).to(['l2', 'l1']) }
      end

      context 'when the first tdc libelle is updated' do
        before do
          stable_id = procedure.draft_revision.types_de_champ.find { _1.libelle == 'l1' }
          tdc_to_update = procedure.draft_revision.find_and_ensure_exclusive_use(stable_id)
          tdc_to_update.update(libelle: 'l1 updated')
        end

        it { expect { subject }.to change { champ_libelles }.from(['l1', 'l2']).to(['l1 updated', 'l2']) }
      end

      context 'when the first tdc type is updated' do
        def first_champ = dossier.project_champs_public.first

        before do
          first_champ.update(value: 'v1', external_id: '123', geo_areas: [build(:geo_area)])
          first_champ.update(data: { a: 1 })

          first_champ.piece_justificative_file.attach(
            io: StringIO.new("toto"),
            filename: "toto.txt",
            content_type: "text/plain",
            # we don't want to run virus scanner on this file
            metadata: { virus_scan_result: ActiveStorage::VirusScanner::SAFE }
          )

          first_champ.update_column('updated_at', Time.zone.parse('01/01/1901'))

          stable_id = procedure.draft_revision.types_de_champ.find { _1.libelle == 'l1' }
          tdc_to_update = procedure.draft_revision.find_and_ensure_exclusive_use(stable_id)
          tdc_to_update.update(type_champ: :integer_number)
        end

        it { expect { subject }.to change { dossier.revision.types_de_champ_public.map(&:type_champ) }.from(['text', 'text']).to(['integer_number', 'text']) }
        it { expect { subject }.to change { first_champ.class }.from(Champs::TextChamp).to(Champs::IntegerNumberChamp) }
        it { expect { subject }.not_to change { first_champ.to_s } }
        it { expect { subject }.to change { first_champ.external_id }.from('123').to(nil) }
        it { expect { subject }.to change { first_champ.data }.from({ 'a' => 1 }).to(nil) }
        it { expect { subject }.to change { first_champ.geo_areas.count }.from(1).to(0) }
        it { expect { subject }.to change { first_champ.piece_justificative_file.attached? }.from(true).to(false) }
        it { expect { subject }.not_to change { first_champ.updated_at }.from(Time.zone.parse('01/01/1901')) }
      end
    end

    context 'with a procedure with a repetition' do
      let!(:procedure) do
        create(:procedure, :published, types_de_champ_public: [
          {
            type: :repetition,
            libelle: 'p1',
            mandatory: true,
            children: [
              { type: :text, libelle: 'c1' },
              { type: :text, libelle: 'c2' },
            ],
          },
        ])
      end
      let!(:dossier) { create(:dossier, procedure: procedure) }
      let(:repetition) { procedure.draft_revision.types_de_champ.find(&:repetition?) }

      def child_libelles = dossier.revision.revision_types_de_champ_public.first.revision_types_de_champ.map(&:libelle)
      def child_types_champ = dossier.revision.revision_types_de_champ_public.first.revision_types_de_champ.map(&:type_champ)

      context 'when a child tdc is added in the middle' do
        before do
          last_child = procedure.draft_revision.children_of(repetition).last
          added_tdc = procedure.draft_revision.add_type_de_champ(type_champ: :text, libelle: 'c3', parent_stable_id: repetition.stable_id, after_stable_id: last_child)
          procedure.draft_revision.move_type_de_champ(added_tdc.stable_id, 1)
          # procedure.publish_revision!(procedure.administrateurs.first)
        end

        it 'does somehting' do
          expect { subject }.to change { child_libelles }.from(['c1', 'c2']).to(['c1', 'c3', 'c2'])
        end
      end

      context 'when the first child tdc is removed' do
        before do
          tdc_to_remove = procedure.draft_revision.types_de_champ.find { _1.libelle == 'c1' }
          procedure.draft_revision.remove_type_de_champ(tdc_to_remove.stable_id)
        end

        it { expect { subject }.to change { child_libelles }.from(['c1', 'c2']).to(['c2']) }
      end

      context 'when the first child libelle tdc is updated' do
        before do
          stable_id = procedure.draft_revision.types_de_champ.find { _1.libelle == 'c1' }
          tdc_to_update = procedure.draft_revision.find_and_ensure_exclusive_use(stable_id)
          tdc_to_update.update(libelle: 'c1 updated')
        end

        it { expect { subject }.to change { child_libelles }.from(['c1', 'c2']).to(['c1 updated', 'c2']) }
      end

      context 'when the first child tdc type is updated' do
        before do
          stable_id = procedure.draft_revision.types_de_champ.find { _1.libelle == 'c1' }
          tdc_to_update = procedure.draft_revision.find_and_ensure_exclusive_use(stable_id)
          tdc_to_update.update(type_champ: :integer_number)
        end

        it { expect { subject }.to change { child_types_champ }.from(['text', 'text']).to(['integer_number', 'text']) }
      end

      context 'when the parents type is changed' do
        before do
          stable_id = procedure.draft_revision.types_de_champ.find { _1.libelle == 'p1' }
          parent = procedure.draft_revision.find_and_ensure_exclusive_use(stable_id)
          parent.update(type_champ: :integer_number)
        end

        it { expect { subject }.to change { dossier.project_champs_public.find(&:repetition?)&.libelle }.from('p1').to(nil) }
        it { expect { subject }.not_to change { Champ.count } }
      end
    end

    # pf: au rebase comme à la création, seule une annotation répétable obligatoire reçoit une première ligne
    context 'when private repetitions are added' do
      let!(:procedure) { create(:procedure, :published, types_de_champ_public: [{ type: :text }]) }
      let!(:dossier) { create(:dossier, procedure:) }

      before do
        [['annotation facultative', false], ['annotation obligatoire', true]].each do |libelle, mandatory|
          repetition = procedure.draft_revision.add_type_de_champ(type_champ: :repetition, libelle:, private: true)
          # une annotation est toujours créée facultative, l'administrateur la rend obligatoire ensuite
          repetition.update!(mandatory:)
          procedure.draft_revision.add_type_de_champ(type_champ: :text, libelle: 'enfant', private: true, parent_stable_id: repetition.stable_id)
        end
        procedure.publish_revision!(procedure.administrateurs.first)
        dossier.reload.rebase!
      end

      def row_count(libelle) = dossier.reload.project_champs_private.find { _1.libelle == libelle }.row_ids.size

      it 'creates a first row only for the mandatory one' do
        expect(dossier.revision).to eq(procedure.published_revision)
        expect(row_count('annotation facultative')).to eq(0)
        expect(row_count('annotation obligatoire')).to eq(1)
      end
    end
  end
end
