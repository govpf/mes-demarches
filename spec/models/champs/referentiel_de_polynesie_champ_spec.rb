# frozen_string_literal: true

describe Champs::ReferentielDePolynesieChamp, type: :model do
  let(:table_id) { '24' }
  let(:types_de_champ_public) { [{ type: :referentiel_de_polynesie, table_id: }] }
  let(:procedure) { create(:procedure, types_de_champ_public:) }
  let(:dossier) { create(:dossier, procedure:) }
  let(:champ) { dossier.project_champs_public.first }

  describe '#referentiel?' do
    it 'retourne true (pour être traité comme un referentiel upstream)' do
      expect(champ.referentiel?).to be true
    end

    it 'active le flux inline dans update_dossier_and_compute_errors' do
      # La méthode dossiers_controller#update_dossier_and_compute_errors ajoute :data
      # aux champ_attributes uniquement si champ.referentiel? && champ.autocomplete?
      expect(champ).to respond_to(:referentiel?)
    end
  end

  describe '#uses_external_data?' do
    context 'en mode autocomplete (inline — pas de job)' do
      let(:referentiel) { create(:baserow_referentiel, :autocomplete) }
      let(:types_de_champ_public) { [{ type: :referentiel_de_polynesie, referentiel: }] }

      it 'retourne false (le job ne doit pas se lancer)' do
        expect(champ.uses_external_data?).to be false
      end
    end

    context 'en mode exact_match (job asynchrone)' do
      let(:referentiel) { create(:baserow_referentiel, :exact_match) }
      let(:types_de_champ_public) { [{ type: :referentiel_de_polynesie, referentiel: }] }

      it 'retourne true (le job doit se lancer)' do
        expect(champ.uses_external_data?).to be true
      end

      context 'quand external_id = __other__ (drop_down_other)' do
        before { champ.update_column(:external_id, Champs::DropDownListChamp::OTHER) }

        it 'retourne false (saisie libre, pas de fetch externe à tenter)' do
          expect(champ.uses_external_data?).to be false
        end
      end
    end
  end

  describe '#autocomplete?' do
    context 'sans référentiel lié' do
      it 'retourne false (nil-safe)' do
        expect(champ.autocomplete?).to be_falsey
      end
    end

    context 'avec un référentiel autocomplete' do
      let(:referentiel) { create(:baserow_referentiel, :autocomplete) }
      let(:types_de_champ_public) { [{ type: :referentiel_de_polynesie, referentiel: }] }

      it 'retourne true' do
        expect(champ.autocomplete?).to be true
      end
    end

    context 'avec un référentiel exact_match' do
      let(:referentiel) { create(:baserow_referentiel, :exact_match) }
      let(:types_de_champ_public) { [{ type: :referentiel_de_polynesie, referentiel: }] }

      it 'retourne false' do
        expect(champ.autocomplete?).to be false
      end
    end
  end

  describe '#data= (flux inline)' do
    let(:encryptor) { MessageEncryptorService.new }
    let(:row_data) { { 'Nom' => 'Papeete', 'Code' => '98714' } }

    context 'en mode autocomplete avec blob chiffré valide' do
      let(:referentiel) { create(:baserow_referentiel, :autocomplete) }
      let(:types_de_champ_public) do
        [
          {
            type: :referentiel_de_polynesie,
            referentiel:,
            referentiel_mapping: {
              '$.Nom' => { 'type' => 'string', 'libelle' => 'Nom', 'display_usager' => '1' },
            },
          },
        ]
      end
      let(:encrypted_blob) { encryptor.encrypt_and_sign(row_data.to_json, purpose: :storage, expires_in: 1.hour) }

      it 'déchiffre le blob et stocke les données en hash' do
        champ.data = encrypted_blob
        expect(champ.data).to eq(row_data)
      end

      it 'positionne @inline_data_present à true' do
        champ.data = encrypted_blob
        expect(champ.instance_variable_get(:@inline_data_present)).to be true
      end

      it 'calcule value_json pour que ReferentielDisplayComponent affiche les colonnes displayable' do
        champ.data = encrypted_blob
        expect(champ.value_json).to eq({ '$.Nom' => 'Papeete' })
      end

      it 'persiste value_json au save (rechargement de page)' do
        champ.data = encrypted_blob
        champ.external_id = '24:1'
        champ.value = 'Papeete'
        champ.save!
        expect(champ.reload.value_json).to eq({ '$.Nom' => 'Papeete' })
      end
    end

    context 'en mode autocomplete avec blob chiffré invalide' do
      let(:referentiel) { create(:baserow_referentiel, :autocomplete) }
      let(:types_de_champ_public) { [{ type: :referentiel_de_polynesie, referentiel: }] }

      it 'stocke la valeur brute sans lever d\'exception' do
        expect { champ.data = 'blob_invalide' }.not_to raise_error
        expect(champ.data).to eq('blob_invalide')
      end

      it 'ne positionne pas @inline_data_present' do
        champ.data = 'blob_invalide'
        expect(champ.instance_variable_get(:@inline_data_present)).to be_nil
      end
    end

    context 'en mode exact_match (pas de déchiffrement)' do
      let(:referentiel) { create(:baserow_referentiel, :exact_match) }
      let(:types_de_champ_public) { [{ type: :referentiel_de_polynesie, referentiel: }] }

      it 'stocke la valeur telle quelle (hash direct)' do
        champ.data = row_data
        expect(champ.data).to eq(row_data)
      end

      it 'ne positionne pas @inline_data_present' do
        champ.data = row_data
        expect(champ.instance_variable_get(:@inline_data_present)).to be_nil
      end
    end

    context 'sans référentiel (mode legacy)' do
      it 'stocke la valeur telle quelle' do
        champ.data = row_data
        expect(champ.data).to eq(row_data)
      end
    end
  end

  describe '#clear_previous_result' do
    let(:referentiel) { create(:baserow_referentiel, :autocomplete) }
    let(:types_de_champ_public) { [{ type: :referentiel_de_polynesie, referentiel: }] }

    before { champ.update!(data: { 'Nom' => 'Papeete' }, value_json: { '$.Nom' => 'Papeete' }) }

    context 'quand @inline_data_present est true (données inline venant de data=)' do
      before { champ.instance_variable_set(:@inline_data_present, true) }

      it 'ne wipe pas les données' do
        champ.send(:clear_previous_result)
        expect(champ.data).to be_present
        expect(champ.value_json).to be_present
      end
    end

    context 'quand c\'est un new_record avec data présente (fork/deep_clone)' do
      it 'ne wipe pas les données' do
        new_champ = champ.dup
        new_champ.data = { 'Nom' => 'Papeete' }
        expect(new_champ).to be_new_record
        new_champ.send(:clear_previous_result)
        expect(new_champ.data).to be_present
      end
    end

    context 'dans le cas normal (record existant, pas d\'inline data)' do
      it 'wipe data, value_json et fetch_external_data_exceptions' do
        champ.send(:clear_previous_result)
        expect(champ.data).to be_nil
        expect(champ.value_json).to be_nil
        expect(champ.fetch_external_data_exceptions).to eq([])
      end
    end
  end

  describe 'flux inline autocomplete — propagate_prefill dans data= + reset flag après save' do
    let(:encryptor) { MessageEncryptorService.new }
    let(:row_data) { { 'Nom' => 'Papeete', 'Code' => '98714', 'Ile' => 'Tahiti' } }
    let(:prefillable_stable_id) { 999 }
    let(:referentiel) { create(:baserow_referentiel, :autocomplete) }

    context 'réinitialisation du flag après save' do
      let(:types_de_champ_public) { [{ type: :referentiel_de_polynesie, referentiel: }] }
      let(:encrypted_blob) { encryptor.encrypt_and_sign(row_data.to_json, purpose: :storage, expires_in: 1.hour) }

      it 'réinitialise @inline_data_present à false après save' do
        champ.data = encrypted_blob
        champ.external_id = '24:1'
        champ.value = 'Papeete'
        champ.save!

        expect(champ.instance_variable_get(:@inline_data_present)).to be false
      end
    end

    context 'avec préfillage (propagate_prefill appelé dans data=)' do
      let(:types_de_champ_public) do
        [
          {
            type: :referentiel_de_polynesie,
            referentiel:,
            referentiel_mapping: {
              '$.Code' => { 'prefill' => '1', 'prefill_stable_id' => prefillable_stable_id.to_s },
            },
          },
          { type: :text, libelle: 'Code pré-rempli', stable_id: prefillable_stable_id },
        ]
      end

      let(:text_champ) { dossier.project_champs_public.find { |c| c.stable_id == prefillable_stable_id } }
      let(:encrypted_blob) { encryptor.encrypt_and_sign(row_data.to_json, purpose: :storage, expires_in: 1.hour) }

      it 'pré-remplit instantanément les champs liés dès data= (avant le save)' do
        # propagate_prefill est appelé dans data=, pas dans after_save
        champ.data = encrypted_blob

        expect(text_champ.reload.value).to eq('98714')
        expect(text_champ.reload.prefilled).to be true
      end
    end
  end

  describe 'préremplissage dont une cible a été supprimée de la démarche' do
    let(:types_de_champ_public) do
      [
        {
          type: :referentiel_de_polynesie, table_id:, referentiel_mapping: {
            '$.Fin' => { 'type' => 'date', 'prefill' => '1', 'prefill_stable_id' => '66098' },
            '$.Nom' => { 'type' => 'string', 'prefill' => '1', 'prefill_stable_id' => '502' },
          },
        },
        { type: :text, libelle: 'Nom', stable_id: 502 },
      ]
    end

    it 'ignore la cible absente, remplit les autres et prévient Sentry' do
      expect(Sentry).to receive(:capture_message).with(/cible/, hash_including(extra: hash_including(missing_stable_ids: [66098])))

      champ.send(:propagate_prefill, { 'Fin' => '2027-01-31', 'Nom' => 'Manuia' })

      expect(dossier.project_champs_public.find { _1.stable_id == 502 }.value).to eq('Manuia')
    end
  end

  # pf: lot C DLNUF — une pièce justificative se rattache par référence, elle ne s'affecte pas
  describe 'préremplissage d’une pièce justificative' do
    let(:pj_stable_id) { 501 }
    let(:texte_stable_id) { 502 }
    let(:mapping) do
      {
        '$.Statuts' => { 'type' => 'piece_justificative', 'prefill' => '1', 'prefill_stable_id' => pj_stable_id.to_s },
        '$.Nom' => { 'type' => 'string', 'prefill' => '1', 'prefill_stable_id' => texte_stable_id.to_s },
      }
    end
    let(:types_de_champ_public) do
      [
        { type: :referentiel_de_polynesie, table_id:, referentiel_mapping: mapping },
        { type: :piece_justificative, libelle: 'Statuts', stable_id: pj_stable_id },
        { type: :text, libelle: 'Nom', stable_id: texte_stable_id },
      ]
    end
    let(:service) { instance_double(ReferentielDePolynesie::PrefillPieceJustificative, call: :rattache) }

    before { allow(ReferentielDePolynesie::PrefillPieceJustificative).to receive(:new).and_return(service) }

    it 'délègue la PJ au service et laisse le chemin upstream pour le texte' do
      champ.send(:propagate_prefill, { 'Statuts' => 'md:12:34', 'Nom' => 'Manuia' })

      expect(ReferentielDePolynesie::PrefillPieceJustificative).to have_received(:new)
        .with(referentiel_champ: champ, cible: having_attributes(stable_id: pj_stable_id), reference: 'md:12:34')
      expect(service).to have_received(:call)
      expect(dossier.project_champs_public.find { _1.stable_id == texte_stable_id }.value).to eq('Manuia')
    end

    context 'référentiel et PJ dans la même ligne d’un bloc répétable' do
      let(:types_de_champ_public) do
        [
          {
            type: :repetition, libelle: 'Membres', children: [
              { type: :referentiel_de_polynesie, table_id:, referentiel_mapping: mapping.slice('$.Statuts') },
              { type: :piece_justificative, libelle: 'Statuts', stable_id: pj_stable_id },
            ],
          },
        ]
      end
      let(:repetition) { dossier.revision.types_de_champ.find(&:repetition?) }
      let(:row_id) { dossier.repetition_row_ids(repetition).first }
      let(:champ) { dossier.project_champ(dossier.revision.types_de_champ.find(&:referentiel_de_polynesie?), row_id:) }

      it 'appelle le service sur la PJ de la même ligne' do
        champ.send(:propagate_prefill, { 'Statuts' => 'md:12:34' })

        expect(ReferentielDePolynesie::PrefillPieceJustificative).to have_received(:new)
          .with(referentiel_champ: champ, cible: having_attributes(stable_id: pj_stable_id, row_id:), reference: 'md:12:34')
      end
    end
  end

  describe '#fetch_external_data' do
    let(:external_id) { '24:123' }

    before do
      # pf: mocke dlnuf_config pour que la garde DLNUF soit transparente sur les tables catalogue
      allow(ReferentielDePolynesie::API).to receive(:dlnuf_config).with('24').and_return(nil)
    end

    context 'when API returns valid data' do
      let(:api_response) do
        { 'Nom' => 'Papeete', 'Archipel' => 'Îles du Vent', 'Code' => '98714' }
      end

      before do
        allow(ReferentielDePolynesie::API).to receive(:fetch_row)
          .with(external_id)
          .and_return(api_response)
        champ.update!(external_id:)
      end

      it 'returns a Success monad with flat data' do
        result = champ.fetch_external_data

        expect(result).to be_success
        expect(result.value!).to eq(api_response.with_indifferent_access)
      end
    end

    context 'when API returns nil' do
      before do
        allow(ReferentielDePolynesie::API).to receive(:fetch_row)
          .with(external_id)
          .and_return(nil)
        champ.update!(external_id:)
      end

      it 'returns a Failure monad with code 404' do
        result = champ.fetch_external_data

        expect(result).to be_failure
        expect(result.failure).to include(code: 404, retryable: false)
      end
    end

    context 'when API raises an exception' do
      before do
        allow(ReferentielDePolynesie::API).to receive(:fetch_row)
          .with(external_id)
          .and_raise(StandardError, 'Connection error')
        champ.update!(external_id:)
      end

      it 'returns a Failure monad with code 500' do
        result = champ.fetch_external_data

        expect(result).to be_failure
        expect(result.failure).to include(code: 500, retryable: false)
      end

      it 'logs the error' do
        expect(Rails.logger).to receive(:error).with(/ReferentielDePolynesieChamp fetch error.*Connection error/)
        champ.fetch_external_data
      end
    end
  end

  describe '#fetch_external_data — rempart DLNUF en mode exact_match' do
    let(:procedure) { create(:procedure, types_de_champ_public: [{ type: :referentiel_de_polynesie, libelle: 'Mes informations', table_id: '24' }]) }
    let(:dossier) { create(:dossier, procedure:) }
    let(:champ) { dossier.champs.first }
    let(:dlnuf) { { field_id: 9, field_name: 'Email', field_type: 'email' } }
    let(:row) { { 'Nom' => 'Ma ligne', 'Email' => row_email }.with_indifferent_access }

    subject { champ.fetch_external_data }

    before do
      allow(ReferentielDePolynesie::API).to receive(:dlnuf_config).with('24').and_return(dlnuf)
      allow(ReferentielDePolynesie::API).to receive(:fetch_row).and_return(row)
      champ.update_columns(external_id: '24:1')
      champ.reload
    end

    context 'quand la ligne appartient au titulaire' do
      let(:row_email) { dossier.user.email }

      it { is_expected.to be_success }
    end

    context 'quand la ligne appartient à quelqu\'un d\'autre (tentative d\'exfiltration)' do
      let(:row_email) { 'autre@exemple.pf' }

      it 'refuse le rapatriement' do
        expect(subject).to be_failure
        expect(subject.failure[:code]).to eq(403)
      end
    end

    context 'quand la config DLNUF est invalide (champ propriétaire mort)' do
      let(:dlnuf) { :invalid }
      let(:row_email) { 'autre@exemple.pf' }

      it 'refuse le rapatriement (fail-closed : exposition de données)' do
        expect(subject).to be_failure
      end
    end

    context 'sur une table catalogue' do
      let(:dlnuf) { nil }
      let(:row_email) { 'autre@exemple.pf' }

      it { is_expected.to be_success }
    end
  end

  describe '#selected' do
    it 'returns external_id' do
      champ.external_id = '24:456'
      expect(champ.selected).to eq('24:456')
    end
  end

  describe '#selected_items' do
    context 'when external_id and value are present' do
      before do
        champ.external_id = '24:123'
        champ.value = 'Papeete'
      end

      it 'returns array with label and value' do
        expect(champ.selected_items).to eq([{ label: 'Papeete', value: '24:123' }])
      end
    end

    context 'when external_id is blank' do
      before do
        champ.external_id = nil
        champ.value = 'Papeete'
      end

      it 'returns empty array' do
        expect(champ.selected_items).to eq([])
      end
    end

    context 'when value is blank' do
      before do
        champ.external_id = '24:123'
        champ.value = nil
      end

      it 'returns empty array' do
        expect(champ.selected_items).to eq([])
      end
    end

    context 'when external_id is __other__ (drop_down_other selected)' do
      before do
        champ.external_id = Champs::DropDownListChamp::OTHER
        champ.value = 'whatever'
      end

      it 'returns the "Autre" label so the combobox shows the selected option' do
        expect(champ.selected_items).to eq([
          { label: I18n.t('shared.champs.drop_down_list.other'), value: Champs::DropDownListChamp::OTHER },
        ])
      end
    end
  end

  describe 'drop_down_other (option "Autre" + texte libre)' do
    let(:referentiel) { create(:baserow_referentiel, :autocomplete) }
    let(:types_de_champ_public) { [{ type: :referentiel_de_polynesie, referentiel:, drop_down_other: '1', mandatory: true }] }
    let(:autre_label) { I18n.t('shared.champs.drop_down_list.other') }

    it 'persiste la saisie libre et passe le mandatory check' do
      champ.update!(value: autre_label, external_id: Champs::DropDownListChamp::OTHER)
      expect(champ.other?).to be true
      expect(champ.value_other).to eq('')

      champ.update!(value_other: 'Mon texte')
      expect(champ.reload.value).to eq('Mon texte')
      expect(champ.type_de_champ.champ_blank?(champ)).to be false
    end

    it 'efface value quand l\'usager vide l\'input texte libre' do
      champ.update!(external_id: Champs::DropDownListChamp::OTHER, value: 'old')
      champ.update!(value_other: '')
      expect(champ.value).to be_nil
    end

    it 'ignore value_other hors mode "Autre"' do
      champ.update!(external_id: '24:123', value: 'Papeete', value_other: 'ignored')
      expect(champ.reload.value).to eq('Papeete')
    end
  end

  describe '#referentiel_item_value' do
    context 'with new flat format' do
      before do
        champ.update!(data: { 'Nom' => 'Papeete', 'Code' => '98714' })
      end

      it 'extracts value by path' do
        expect(champ.referentiel_item_value('Nom')).to eq('Papeete')
        expect(champ.referentiel_item_value('Code')).to eq('98714')
      end

      it 'returns nil for non-existent paths' do
        expect(champ.referentiel_item_value('Inexistant')).to be_nil
      end
    end

    context 'with legacy row format' do
      before do
        champ.update!(data: {
          'row' => { 'Nom' => 'Papeete', 'Code' => '98714' },
        })
      end

      it 'extracts value from row by path' do
        expect(champ.referentiel_item_value('Nom')).to eq('Papeete')
        expect(champ.referentiel_item_value('Code')).to eq('98714')
      end
    end

    context 'when data is nil' do
      before { champ.update!(data: nil) }

      it 'returns nil' do
        expect(champ.referentiel_item_value('Nom')).to be_nil
      end
    end
  end

  describe '#focusable_input_id' do
    it 'returns an id with suffix to avoid collision with input_group_id' do
      expect(champ.focusable_input_id).to include(champ.html_id)
      expect(champ.focusable_input_id).not_to eq(champ.html_id)
      expect(champ.focusable_input_id).not_to eq(champ.input_group_id)
    end
  end

  describe 'validation DLNUF au dépôt (second rempart)' do
    let(:procedure) { create(:procedure, types_de_champ_public: [{ type: :referentiel_de_polynesie, libelle: 'Mes informations', table_id: '24' }]) }
    let(:dossier) { create(:dossier, procedure:) }
    let(:champ) { dossier.champs.first }
    let(:dlnuf) { { field_id: 9, field_name: 'Email', field_type: 'email' } }
    let(:row_email) { dossier.user.email }

    subject { champ.validate(:champs_public_value) }

    before do
      allow(ReferentielDePolynesie::API).to receive(:dlnuf_config).with('24').and_return(dlnuf)
      champ.update_columns(external_id: '24:1', value: 'Ma ligne', data: { 'Email' => row_email })
      champ.reload
    end

    context 'quand la ligne appartient au titulaire' do
      it { is_expected.to be_truthy }
    end

    context 'quand le mail diffère par la casse' do
      let(:row_email) { dossier.user.email.upcase }

      it { is_expected.to be_truthy }
    end

    context 'quand la ligne appartient à quelqu\'un d\'autre' do
      let(:row_email) { 'autre@exemple.pf' }

      it 'ajoute une erreur bloquante sur ce champ précis' do
        expect(subject).to be_falsey
        expect(champ.errors[:value].join).to match(/ne correspond plus aux données enregistrées/)
      end
    end

    context 'quand row_data ne contient pas la colonne propriétaire' do
      before do
        champ.update_columns(data: { 'Nom' => 'Ma ligne' })
        champ.reload
      end

      it 'invalide (fail-closed : DLNUF est une feature neuve, pas de données legacy)' do
        expect(subject).to be_falsey
      end
    end

    context 'quand la table est un catalogue (pas de config DLNUF)' do
      let(:dlnuf) { nil }
      let(:row_email) { 'autre@exemple.pf' }

      it { is_expected.to be_truthy }
    end

    context 'quand la config DLNUF est indisponible ou invalide' do
      let(:dlnuf) { :invalid }
      let(:row_email) { 'autre@exemple.pf' }

      it 'ne bloque pas le dépôt (le rempart n°1 reste la protection principale)' do
        expect(subject).to be_truthy
      end
    end

    context 'quand le champ est vide' do
      before do
        champ.update_columns(external_id: nil, value: nil, data: nil)
        champ.reload
      end

      it { is_expected.to be_truthy }
    end
  end

  describe 'validation cascade au dépôt (second rempart)' do
    let(:referentiel) { create(:baserow_referentiel) }
    let(:procedure) do
      create(:procedure, types_de_champ_public: [
        { type: :drop_down_list, libelle: 'Type de produit', options: ['Semences', 'Plants'] },
        { type: :referentiel_de_polynesie, libelle: 'Produit', referentiel: },
      ])
    end
    let(:pilot_tdc) { procedure.draft_revision.types_de_champ_public.first }
    let(:rdp_tdc) { procedure.draft_revision.types_de_champ_public.second }
    let(:dossier) { create(:dossier, procedure:) }
    let(:champ) { dossier.project_champ(rdp_tdc) }
    let(:row_category) { 'Semences' }

    subject { champ.validate(:champs_public_value) }

    before do
      allow(ReferentielDePolynesie::API).to receive(:dlnuf_config).and_return(nil)
      rdp_tdc.update!(referentiel_filter: { 'baserow_field_id' => 12, 'baserow_field_name' => 'Catégorie', 'pilot_column_id' => "type_de_champ/#{pilot_tdc.stable_id}" })
      dossier.project_champ(pilot_tdc).update!(value: 'Semences')
      champ.update_columns(external_id: '24:1', value: 'Blé', data: { 'Nom' => 'Blé', 'Catégorie' => row_category })
      dossier.reload
    end

    context 'quand la ligne correspond au pilote' do
      it { is_expected.to be_truthy }
    end

    context 'quand la ligne correspond à la casse près' do
      let(:row_category) { 'semences' }
      it { is_expected.to be_truthy }
    end

    context 'quand le pilote a changé après la sélection' do
      before { dossier.project_champ(pilot_tdc).update!(value: 'Plants') && dossier.reload }

      it 'ajoute une erreur bloquante nommant les deux valeurs et le pilote' do
        expect(subject).to be_falsey
        expect(champ.errors[:value].join).to include('« Semences »', '« Plants »', '« Type de produit »')
      end
    end

    context 'quand le pilote est vide alors que le référentiel est renseigné' do
      before { dossier.project_champ(pilot_tdc).update!(value: nil) && dossier.reload }

      it 'ajoute une erreur demandant de renseigner le pilote' do
        expect(subject).to be_falsey
        expect(champ.errors[:value].join).to include('« Type de produit »')
      end
    end

    context 'quand la ligne a été choisie avant la config (colonne absente de data)' do
      before { champ.update_columns(data: { 'Nom' => 'Blé' }) && champ.reload }
      it('n\'invalide pas (antériorité tolérée)') { is_expected.to be_truthy }
    end

    # pf: sans row_data, la correspondance est invérifiable.
    context 'quand data est entièrement absent' do
      before { champ.update_columns(data: nil) && champ.reload }

      it 'exige une nouvelle sélection en autocomplete' do
        expect(subject).to be_falsey
        expect(champ.errors[:value].join).to include('sélectionné à nouveau')
      end

      context 'en mode exact_match (données récupérées de façon asynchrone)' do
        let(:referentiel) { create(:baserow_referentiel, :exact_match) }

        it('ne bloque pas le dépôt (fail-open assumé)') { is_expected.to be_truthy }
      end
    end

    context 'quand data est une chaîne brute (échec de déchiffrement)' do
      before { champ.update_columns(data: 'blob-illisible') && champ.reload }

      it 'traite les données comme absentes, sans lever' do
        expect { subject }.not_to raise_error
        expect(champ.errors[:value].join).to include('sélectionné à nouveau')
      end
    end

    context 'quand la config est invalide (pilote disparu)' do
      before { rdp_tdc.update!(referentiel_filter: rdp_tdc.referentiel_filter.merge('pilot_column_id' => 'type_de_champ/424242')) && dossier.reload }
      it('ne bloque pas l\'usager pour une erreur d\'administration') { is_expected.to be_truthy }
    end

    context 'sans referentiel_filter' do
      before { rdp_tdc.update!(referentiel_filter: nil) && dossier.reload }
      let(:row_category) { 'Plants' }
      it { is_expected.to be_truthy }
    end
  end

  describe 'inheritance from ReferentielChamp' do
    it 'inherits from Champs::ReferentielChamp' do
      expect(described_class.ancestors).to include(Champs::ReferentielChamp)
    end
  end

  describe 'pré-remplissage (propagate_prefill)' do
    include ActiveJob::TestHelper

    let(:prefillable_stable_id) { 999 }
    let(:types_de_champ_public) do
      [
        {
          type: :referentiel_de_polynesie,
          libelle: 'Référentiel',
          table_id: '24',
          referentiel_mapping: {
            '$.Code' => { 'prefill' => '1', 'prefill_stable_id' => prefillable_stable_id.to_s },
          },
        },
        { type: :text, libelle: 'Code pré-rempli', stable_id: prefillable_stable_id },
      ]
    end

    let(:referentiel_champ) { dossier.project_champs_public.find(&:referentiel_de_polynesie?) }
    let(:text_champ) { dossier.project_champs_public.find { |c| c.stable_id == prefillable_stable_id } }
    let(:baserow_row_data) do
      { 'Nom' => 'Papeete', 'Code' => '98714', 'Ile' => 'Tahiti' }
    end

    before do
      allow(ReferentielDePolynesie::API).to receive(:dlnuf_config).and_return(nil)
      allow(ReferentielDePolynesie::API).to receive(:fetch_row)
        .with('24:123')
        .and_return(baserow_row_data)
    end

    it 'pré-remplit le champ texte quand le job ChampFetchExternalDataJob est exécuté' do
      referentiel_champ.update!(external_id: '24:123', value: 'Papeete - Tahiti')
      referentiel_champ.update_column(:external_state, 'waiting_for_job') # pf: upstream exige waiting_for_job avant fetch

      expect(text_champ.reload.value).to be_nil

      ChampFetchExternalDataJob.perform_now(referentiel_champ.reload, '24:123')

      expect(text_champ.reload.value).to eq('98714')
      expect(text_champ.prefilled).to be true
    end

    it 'conserve le label dans value après le fetch' do
      referentiel_champ.update!(external_id: '24:123', value: 'Papeete - Tahiti')
      referentiel_champ.update_column(:external_state, 'waiting_for_job') # pf: upstream exige waiting_for_job avant fetch

      ChampFetchExternalDataJob.perform_now(referentiel_champ.reload, '24:123')

      # pf: value doit conserver le label (pas être remplacé par external_id comme upstream)
      expect(referentiel_champ.reload.value).to eq('Papeete - Tahiti')
      expect(referentiel_champ.data).to be_present
    end

    it 'stocke les données brutes de l\'API en format plat dans data' do
      referentiel_champ.update!(external_id: '24:123', value: 'Papeete - Tahiti')
      referentiel_champ.update_column(:external_state, 'waiting_for_job') # pf: upstream exige waiting_for_job avant fetch

      ChampFetchExternalDataJob.perform_now(referentiel_champ.reload, '24:123')

      expect(referentiel_champ.reload.data).to include('Nom' => 'Papeete', 'Code' => '98714')
    end

    context 'avec un mapping displayable' do
      let(:types_de_champ_public) do
        [
          {
            type: :referentiel_de_polynesie,
            libelle: 'Référentiel',
            table_id: '24',
            referentiel_mapping: {
              '$.Code' => { 'prefill' => '1', 'prefill_stable_id' => prefillable_stable_id.to_s },
              '$.Nom' => { 'type' => 'string', 'libelle' => 'Nom', 'display_instructeur' => '1' },
            },
          },
          { type: :text, libelle: 'Code pré-rempli', stable_id: prefillable_stable_id },
        ]
      end

      it 'calcule value_json via cast_displayable_values' do
        referentiel_champ.update!(external_id: '24:123', value: 'Papeete - Tahiti')
        referentiel_champ.update_column(:external_state, 'waiting_for_job') # pf: upstream exige waiting_for_job avant fetch

        ChampFetchExternalDataJob.perform_now(referentiel_champ.reload, '24:123')

        expect(referentiel_champ.reload.value_json).to be_present
        expect(referentiel_champ.value_json['$.Nom']).to eq('Papeete')
      end
    end

    context 'avec erreur API' do
      before do
        allow(ReferentielDePolynesie::API).to receive(:fetch_row)
          .with('24:999')
          .and_return(nil)
      end

      it 'gère gracieusement les erreurs API sans pré-remplir' do
        referentiel_champ.update!(external_id: '24:999', value: 'Entrée invalide')

        expect {
          ChampFetchExternalDataJob.perform_now(referentiel_champ, '24:999')
        }.not_to raise_error

        expect(text_champ.reload.value).to be_nil
      end
    end

    context 'avec plusieurs champs à pré-remplir' do
      let(:second_prefillable_stable_id) { 998 }
      let(:types_de_champ_public) do
        [
          {
            type: :referentiel_de_polynesie,
            libelle: 'Référentiel',
            table_id: '24',
            referentiel_mapping: {
              '$.Code' => { 'prefill' => '1', 'prefill_stable_id' => prefillable_stable_id.to_s },
              '$.Nom' => { 'prefill' => '1', 'prefill_stable_id' => second_prefillable_stable_id.to_s },
            },
          },
          { type: :text, libelle: 'Code pré-rempli', stable_id: prefillable_stable_id },
          { type: :text, libelle: 'Nom pré-rempli', stable_id: second_prefillable_stable_id },
        ]
      end

      let(:second_text_champ) { dossier.project_champs_public.find { |c| c.stable_id == second_prefillable_stable_id } }

      it 'pré-remplit plusieurs champs en une seule opération' do
        referentiel_champ.update!(external_id: '24:123', value: 'Papeete - Tahiti')
        referentiel_champ.update_column(:external_state, 'waiting_for_job') # pf: upstream exige waiting_for_job avant fetch

        ChampFetchExternalDataJob.perform_now(referentiel_champ.reload, '24:123')

        expect(text_champ.reload.value).to eq('98714')
        expect(second_text_champ.reload.value).to eq('Papeete')
      end
    end
  end
end
