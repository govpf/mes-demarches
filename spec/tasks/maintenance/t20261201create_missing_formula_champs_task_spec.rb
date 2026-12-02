# frozen_string_literal: true

require "rails_helper"

module Maintenance
  RSpec.describe T20261201createMissingFormulaChampsTask do
    let(:procedure) do
      create(:procedure, :published,
        types_de_champ_public: [
          {
            type: :repetition, libelle: 'Lignes', mandatory: false, children: [
              { type: :integer_number, libelle: 'Prix' },
              { type: :formule, libelle: 'Montant' },
            ],
          },
          { type: :formule, libelle: 'Total' },
        ])
    end
    let(:revision) { procedure.active_revision }
    let(:bloc) { tdc('Lignes') }
    let(:prix) { tdc('Prix') }
    let(:montant) { tdc('Montant') }
    let(:total) { tdc('Total') }

    def tdc(libelle) = revision.types_de_champ.find { _1.libelle == libelle }

    def poser_expressions
      montant.update!(formule_expression: "{tdc#{prix.stable_id}} * 2")
      total.update!(formule_expression: "SOMME({tdc#{bloc.stable_id}/sub_#{montant.stable_id}})")
    end

    # pf: expressions posées avant la création des dossiers (la factory partage
    # l'instance de la révision active).
    def creer_dossier(procedure_du_dossier, **attributs)
      dossier = create(:dossier, procedure: procedure_du_dossier)
      rev = dossier.revision
      bloc_tdc = rev.types_de_champ.find(&:repetition?)
      prix_tdc = rev.types_de_champ.find { _1.libelle == 'Prix' }
      dossier.repetition_row_ids(bloc_tdc).each { dossier.repetition_remove_row(bloc_tdc, _1, updated_by: 'test') }
      [10, 20].each do |valeur|
        row_id = dossier.repetition_add_row(bloc_tdc, updated_by: 'test')
        dossier.champ_for_update(prix_tdc, row_id:, updated_by: 'test').update!(value: valeur.to_s)
      end
      Champ.where(dossier_id: dossier.id, type: 'Champs::FormuleChamp').delete_all
      dossier.update_columns(attributs) if attributs.present?
      Dossier.find(dossier.id)
    end

    let(:depose_le) { Time.zone.local(2026, 3, 1, 10, 0, 0) }
    let!(:en_construction) do
      poser_expressions
      creer_dossier(procedure, state: :en_construction, depose_at: depose_le)
    end
    let!(:accepte) { creer_dossier(procedure, state: :accepte, depose_at: depose_le) }
    let!(:sur_brouillon) do
      brouillon = create(:procedure, types_de_champ_public: [
        {
          type: :repetition, libelle: 'Lignes', mandatory: false, children: [
            { type: :integer_number, libelle: 'Prix' }, { type: :formule, libelle: 'Montant' },
          ],
        },
      ])
      creer_dossier(brouillon)
    end

    def champs_de(dossier, type_de_champ)
      Champ.where(dossier:, stable_id: type_de_champ.stable_id, stream: Champ::MAIN_STREAM)
    end

    def en_base(type_de_champ, dossier:) = champs_de(dossier, type_de_champ).first&.read_attribute(:value)

    it 'crée les champs formule-ligne manquants, datés du dépôt' do
      described_class.process(en_construction)
      champs = champs_de(en_construction, montant)
      expect(champs.pluck(:value).sort).to eq(['20', '40'])
      expect(champs.pluck(:updated_at).uniq).to eq([en_construction.depose_at])
      expect(champs.pluck(:created_at).uniq).to eq([en_construction.depose_at])
    end

    it 'traite aussi un dossier terminé' do
      expect { described_class.process(accepte) }.to change { champs_de(accepte, montant).count }.by(2)
    end

    it 'ne réécrit aucun champ existant' do
      en_construction.send(:champ_upsert_by!, total, nil, system_write: true).update_columns(value: '999')
      expect { described_class.process(Dossier.find(en_construction.id)) }.not_to change { en_base(total, dossier: en_construction) }
      expect(en_base(total, dossier: en_construction)).to eq('999')
    end

    it 'ne touche pas le dossier' do
      expect { described_class.process(en_construction) }
        .not_to change { en_construction.reload.attributes.slice('updated_at', 'last_champ_updated_at') }
    end

    it 'crée aussi une formule racine jamais enregistrée' do
      described_class.process(accepte)
      expect(en_base(total, dossier: accepte)).to eq('60')
    end

    it 'est sans effet à la seconde exécution' do
      described_class.process(en_construction)
      avant = Champ.order(:id).pluck(:id, :value, :updated_at)
      described_class.process(Dossier.find(en_construction.id))
      expect(Champ.order(:id).pluck(:id, :value, :updated_at)).to eq(avant)
    end

    it 'ne réécrit pas une formule existante d’un dossier accepté, même différente du calcul' do
      accepte.send(:champ_upsert_by!, total, nil, system_write: true).update_columns(value: '999')
      described_class.process(Dossier.find(accepte.id))
      expect(en_base(total, dossier: accepte)).to eq('999')
    end

    it 'refuse un rattrapage hors du flux principal' do
      en_construction.with_update_stream(en_construction.user) do
        expect { FormulaPass.new(en_construction).backfill_missing_formulas(written_at: depose_le) }.to raise_error(ArgumentError)
      end
    end

    it 'exclut aussi les révisions brouillon de démarches supprimées' do
      sur_brouillon.procedure.discard!
      expect(described_class.collection).to contain_exactly(en_construction, accepte)
    end

    context 'avec une source modifiée sur le tampon usager' do
      let(:premiere_ligne) { en_construction.repetition_row_ids(bloc).first }

      def en_base_flux(type_de_champ, row_id, stream)
        Champ.find_by(dossier: en_construction, stable_id: type_de_champ.stable_id, row_id:, stream:)&.read_attribute(:value)
      end

      before do
        en_construction.with_update_stream(en_construction.user) do
          en_construction.champ_for_update(prix, row_id: premiere_ligne, updated_by: 'test').update!(value: '50')
        end
      end

      it 'rejoue la cascade sur le tampon, que la fusion promeut' do
        dossier = Dossier.find(en_construction.id)
        expect { described_class.process(dossier) }
          .not_to change { en_construction.reload.attributes.slice('updated_at', 'last_champ_updated_at') }

        expect(champs_de(en_construction, montant).pluck(:value).sort).to eq(['20', '40'])
        expect(en_base_flux(montant, premiere_ligne, Champ::USER_BUFFER_STREAM)).to eq('100')
        expect(en_base_flux(total, nil, Champ::USER_BUFFER_STREAM)).to eq('140')

        Dossier.find(en_construction.id).merge_user_buffer_stream!
        expect(en_base_flux(montant, premiere_ligne, Champ::MAIN_STREAM)).to eq('100')
        expect(en_base_flux(total, nil, Champ::MAIN_STREAM)).to eq('140')
      end
    end

    it 'exclut les dossiers sur révision brouillon' do
      expect(described_class.collection).to contain_exactly(en_construction, accepte)
      expect(described_class.collection).to be_a(ActiveRecord::Relation)
    end

    it 'journalise une erreur sans l’exposer et l’envoie à Sentry' do
      allow(FormulaPass).to receive(:new).and_raise(StandardError, 'boom')
      expect(Rails.logger).to receive(:error).with(/\[FormulaBackfill\] dossier=#{en_construction.id} error=StandardError: boom/)
      expect(Sentry).to receive(:capture_exception).with(an_instance_of(StandardError), extra: { dossier_id: en_construction.id })
      expect { described_class.process(en_construction) }.not_to raise_error
    end

    it 'annule les champs créés pour un dossier en échec et passe au suivant' do
      appels = 0
      allow_any_instance_of(FormulaPass).to receive(:store).and_wrap_original do |original, *args, **kwargs|
        appels += 1
        raise StandardError, 'boom' if appels == 2

        original.call(*args, **kwargs)
      end
      allow(Rails.logger).to receive(:error)
      allow(Sentry).to receive(:capture_exception)

      expect { described_class.process(en_construction) }.not_to raise_error
      expect(appels).to eq(2)
      expect(Champ.where(dossier: en_construction, type: 'Champs::FormuleChamp')).to be_empty

      described_class.process(accepte)
      expect(en_base(total, dossier: accepte)).to eq('60')
    end

    it 'ne rejoue pas le tampon usager quand rien n’a été créé' do
      premiere_ligne = en_construction.repetition_row_ids(bloc).first
      described_class.process(en_construction)
      en_construction.with_update_stream(en_construction.user) do
        en_construction.champ_for_update(prix, row_id: premiere_ligne, updated_by: 'test').update!(value: '50')
      end

      dossier = Dossier.find(en_construction.id)
      expect(dossier.user_buffer_changes?).to be(true)
      expect(dossier).not_to receive(:refresh_formulas_after)
      described_class.process(dossier)
    end
  end
end
