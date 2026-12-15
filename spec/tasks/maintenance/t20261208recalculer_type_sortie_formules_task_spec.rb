# frozen_string_literal: true

require "rails_helper"

module Maintenance
  RSpec.describe T20261208recalculerTypeSortieFormulesTask do
    def tdc(revision, libelle) = revision.types_de_champ.find { _1.libelle == libelle }
    def ref(revision, libelle) = "{tdc#{tdc(revision, libelle).stable_id}}"

    # état laissé par l'ancienne inférence (ou par une révision divergente)
    def forcer_type(type_de_champ, type)
      type_de_champ.update_column(:options, type_de_champ.options.merge('formule_output_type' => type))
    end

    def type_en_base(type_de_champ) = TypeDeChamp.find(type_de_champ.id).formule_output_type

    def run_task = described_class.collection.find_each { described_class.process(_1) }

    context 'avec un SI à branches texte typé « number »' do
      let(:procedure) do
        create(:procedure, :published, types_de_champ_public: [
          { type: :drop_down_list, libelle: 'Provenance', options: ['Nouvelle-Zélande', 'Autre pays'] },
          { type: :pays, libelle: 'Pays de provenance' },
          { type: :integer_number, libelle: 'Quantité' },
          { type: :formule, libelle: "Pays d'origine" },
          { type: :formule, libelle: 'Double' },
        ])
      end
      let(:revision) { procedure.published_revision }

      before do
        tdc(revision, "Pays d'origine").update!(formule_expression: "SI(#{ref(revision, 'Provenance')} == \"Autre pays\", " \
                                                                    "#{ref(revision, 'Pays de provenance')}, #{ref(revision, 'Provenance')})")
        tdc(revision, 'Double').update!(formule_expression: "#{ref(revision, 'Quantité')} * 2")
        forcer_type(tdc(revision, "Pays d'origine"), 'number')
      end

      it 'corrige le type de sortie' do
        run_task
        expect(type_en_base(tdc(revision, "Pays d'origine"))).to eq('string')
      end

      it 'n\'écrit rien quand tous les types sont déjà justes' do
        forcer_type(tdc(revision, "Pays d'origine"), 'string')
        expect_any_instance_of(TypeDeChamp).not_to receive(:update_column)
        run_task
        expect(type_en_base(tdc(revision, 'Double'))).to eq('number')
      end

      it 'ne parcourt que les démarches qui ont une formule' do
        create(:procedure, types_de_champ_public: [{ type: :text }])
        expect(described_class.collection).to contain_exactly(procedure)
      end
    end

    context 'avec une formule qui hérite d\'une autre formule, d\'id plus grand' do
      let(:procedure) do
        create(:procedure, types_de_champ_public: [
          { type: :text, libelle: 'Texte' },
          { type: :integer_number, libelle: 'Nombre' },
          { type: :formule, libelle: 'Héritière' },
          { type: :formule, libelle: 'Source' },
          { type: :formule, libelle: 'Petite-fille' },
        ])
      end
      let(:revision) { procedure.draft_revision }

      before do
        # « Source » est créée après « Héritière » (id plus grand) mais placée avant
        revision.move_type_de_champ(tdc(revision, 'Source').stable_id, 2)
        revision.reload
        tdc(revision, 'Source').update!(formule_expression: "SI(#{ref(revision, 'Nombre')} > 0, #{ref(revision, 'Texte')}, #{ref(revision, 'Texte')})")
        tdc(revision, 'Héritière').update!(formule_expression: ref(revision, 'Source'))
        tdc(revision, 'Petite-fille').update!(formule_expression: ref(revision, 'Héritière'))
        ['Source', 'Héritière', 'Petite-fille'].each { forcer_type(tdc(revision, _1), 'number') }
      end

      it 'calcule les changements sans rien écrire' do
        retypages = described_class.new.retypages(procedure)
        expect(retypages.map { [_1.type_de_champ.libelle, _1.ancien, _1.nouveau] }).to eq([
          ['Source', 'number', 'string'], ['Héritière', 'number', 'string'], ['Petite-fille', 'number', 'string'],
        ])
        expect(type_en_base(tdc(revision, 'Source'))).to eq('number')
      end

      it 'type la source avant celle qui en hérite' do
        expect(tdc(revision, 'Héritière').id).to be < tdc(revision, 'Source').id
        run_task
        expect(type_en_base(tdc(revision, 'Source'))).to eq('string')
        expect(type_en_base(tdc(revision, 'Héritière'))).to eq('string')
        expect(type_en_base(tdc(revision, 'Petite-fille'))).to eq('string')
      end
    end

    context 'avec un brouillon qui diverge de la révision publiée' do
      let(:procedure) do
        create(:procedure, :published, types_de_champ_public: [
          { type: :text, libelle: 'Source' },
          { type: :formule, libelle: 'Copie' },
        ])
      end
      let(:published) { procedure.published_revision }
      let(:draft) { procedure.draft_revision }

      before do
        tdc(published, 'Copie').update!(formule_expression: ref(published, 'Source'))
        # dans le brouillon seulement, « Source » devient un nombre : la ligne
        # « Copie » reste partagée entre les deux révisions
        draft.find_and_ensure_exclusive_use(tdc(published, 'Source').stable_id).update!(type_champ: :integer_number)
      end

      it 'garde le type lu par les dossiers de la révision publiée' do
        expect(tdc(draft.reload, 'Copie').id).to eq(tdc(published, 'Copie').id)
        expect(tdc(draft, 'Source').id).not_to eq(tdc(published, 'Source').id)
        run_task
        expect(type_en_base(tdc(published, 'Copie'))).to eq('string')
      end

      it 'retype une formule propre au brouillon d\'après une formule partagée corrigée' do
        forcer_type(tdc(published, 'Copie'), 'number')
        nouvelle = draft.add_type_de_champ(type_champ: :formule, libelle: 'Nouvelle', after_stable_id: tdc(published, 'Copie').stable_id)
        nouvelle.update!(formule_expression: ref(published, 'Copie'))
        forcer_type(nouvelle, 'number')

        run_task
        expect(type_en_base(tdc(published, 'Copie'))).to eq('string')
        expect(type_en_base(nouvelle)).to eq('string')
      end
    end

    context 'avec une expression que Dentaku ne sait pas analyser sans planter' do
      let(:procedure) do
        create(:procedure, types_de_champ_public: [
          { type: :text, libelle: 'Texte' },
          { type: :formule, libelle: 'Cassée' },
          { type: :formule, libelle: 'Saine' },
        ])
      end
      let(:revision) { procedure.draft_revision }

      before do
        # parenthèses vides dans une fonction : NoMethodError dans l'analyseur Dentaku,
        # que la validation laisse passer (rescue StandardError)
        tdc(revision, 'Cassée').update!(formule_expression: "SI((), 1, 2)")
        tdc(revision, 'Saine').update!(formule_expression: "SI(1 > 0, #{ref(revision, 'Texte')}, #{ref(revision, 'Texte')})")
        forcer_type(tdc(revision, 'Cassée'), 'number')
        forcer_type(tdc(revision, 'Saine'), 'number')
      end

      it 'laisse son type en l\'état et retype les autres formules de la démarche' do
        expect { run_task }.not_to raise_error
        expect(type_en_base(tdc(revision, 'Cassée'))).to eq('number')
        expect(type_en_base(tdc(revision, 'Saine'))).to eq('string')
      end
    end
  end
end
