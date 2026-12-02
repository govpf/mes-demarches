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
      expect { described_class.process(Dossier.find(en_construction.id)) }.not_to change(Champ, :count)
    end

    it 'exclut les dossiers sur révision brouillon' do
      expect(described_class.collection).to contain_exactly(en_construction, accepte)
      expect(described_class.collection).to be_a(ActiveRecord::Relation)
    end

    it 'journalise une erreur sans l’exposer' do
      allow(FormulaPass).to receive(:new).and_raise(StandardError, 'boom')
      expect(Rails.logger).to receive(:error).with(/\[FormulaBackfill\] dossier=#{en_construction.id} error=StandardError: boom/)
      expect { described_class.process(en_construction) }.not_to raise_error
    end
  end
end
