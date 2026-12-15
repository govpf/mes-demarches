# frozen_string_literal: true

describe Champs::PieceJustificativeController, type: :controller do
  let(:user) { create(:user) }
  let(:procedure) { create(:procedure, :published, :with_instructeur, types_de_champ_public: [{ type: :piece_justificative }], types_de_champ_private: [{ type: :piece_justificative }]) }
  let(:dossier) { create(:dossier, user: user, procedure: procedure) }
  let(:champ) { dossier.project_champs_public.first }

  describe '#download' do
    # les annotations privées ne sont modifiables que sur un dossier déposé
    let(:dossier) { create(:dossier, :en_construction, user: user, procedure: procedure) }
    let(:instructeur) { procedure.defaut_groupe_instructeur.instructeurs.first }
    let(:annotation) { dossier.project_champs_private.first }
    let(:uploaded_file) { fixture_file_upload('spec/fixtures/files/piece_justificative_0.pdf', 'application/pdf') }
    let(:blob) do
      blob = ActiveStorage::Blob.create_before_direct_upload!(
        filename: uploaded_file.original_filename,
        byte_size: uploaded_file.size,
        checksum: Digest::MD5.base64digest(uploaded_file.read.tap { uploaded_file.rewind }),
        content_type: uploaded_file.content_type,
        metadata: { virus_scan_result: ActiveStorage::VirusScanner::SAFE }
      )
      blob.upload(uploaded_file)
      blob
    end

    before do
      sign_in instructeur.user
      put :update, params: {
        position: '1',
        dossier_id: dossier.id,
        stable_id: annotation.stable_id,
        blob_signed_id: blob.signed_id,
      }, format: 'turbo_stream'
      sign_out instructeur.user
      sign_in current_user
    end

    let(:params) do
      annotation.reload
      {
        dossier_id: dossier.id,
        stable_id: annotation.stable_id,
        h: annotation.encoded_date(:created_at),
        i: 0,
      }
    end

    subject do
      get :download, params: params
    end

    shared_examples_for "he can download qrcoded pdf" do
      it 'it should be able to download a qrcoded pdf' do
        subject
        expect(response.status).to eq(200) # generated pdfs
      end
    end

    shared_examples_for "he can download original pdf" do
      it 'he should be able to download original pdf' do
        subject
        expect(response.status).to eq(302)
        expect(response.location).to include('active_storage')
      end
    end

    shared_examples_for "he can't download pdf" do
      it "it shouldn't be able to download a qrcoded pdf" do
        subject
        expect(response.status).to eq(400)
        expect(response.location).to eq("http://test.host/")
      end
    end

    [false, true].each do |value|
      before do
        if value
          Flipper.enable(:champ_update_by_stable_id)
        else
          Flipper.disable(:champ_update_by_stable_id)
        end
      end

      context 'when user wants to download pdf piece_justificative,' do
        let(:current_user) { user }

        context 'when procedure qrcoding is not activated,' do
          before { Flipper.disable(:qrcoded_pdf, procedure) }
          it_behaves_like "he can download original pdf"
        end

        context 'when procedure qrcoding is activated,' do
          before { Flipper.enable(:qrcoded_pdf, procedure) }
          it_behaves_like "he can download qrcoded pdf"

          context 'when created_date is wrong' do
            let(:params) { { dossier_id: dossier.id, stable_id: annotation.stable_id, h: 'x', i: '0' } }
            it_behaves_like "he can't download pdf"
          end
        end
      end

      context 'when instructeur wants to download pdf piece_justificative,' do
        let(:current_user) { instructeur.user }

        context 'when procedure qrcoding is not activated,' do
          before { Flipper.disable(:qrcoded_pdf, procedure) }
          it_behaves_like "he can download original pdf"
        end

        context 'when procedure qrcoding is activated,' do
          before { Flipper.enable(:qrcoded_pdf, procedure) }
          it_behaves_like "he can download qrcoded pdf"

          context 'when created_date is wrong,' do
            let(:params) { { dossier_id: dossier.id, stable_id: annotation.stable_id, h: 'x', i: '0' } }
            it_behaves_like "he can't download pdf"
          end
        end
      end

      context 'when Another User wants to download pdf piece_justificative,' do
        let(:current_user) { create(:user) }

        context 'when procedure qrcoding is not activated,' do
          before { Flipper.disable(:qrcoded_pdf, procedure) }
          it_behaves_like "he can download original pdf"
        end

        context 'when procedure qrcoding is activated,' do
          before { Flipper.enable(:qrcoded_pdf, procedure) }
          it_behaves_like "he can download qrcoded pdf"
        end

        context 'when created_date is wrong,' do
          let(:params) { { dossier_id: dossier.id, stable_id: annotation.stable_id, h: 'x', i: '0' } }
          before { Flipper.enable(:qrcoded_pdf, procedure) }
          it_behaves_like "he can't download pdf"
        end

        context 'with the legacy format on a dossier submitted after the cutoff,' do
          before do
            dossier.update_columns(depose_at: 1.day.ago)
            allow(VerificationLinkToken).to receive(:legacy_until).and_return(1.week.ago)
          end
          it_behaves_like "he can't download pdf"
        end

        context 'with the legacy format on a dossier submitted before the cutoff,' do
          before do
            dossier.update_columns(depose_at: 1.month.ago)
            allow(VerificationLinkToken).to receive(:legacy_until).and_return(1.week.ago)
          end
          it_behaves_like "he can download original pdf"
        end

        context 'with a signed token,' do
          let(:params) { { dossier_id: dossier.id, stable_id: annotation.stable_id, h: annotation.reload.verification_link_token, i: 0 } }
          it_behaves_like "he can download original pdf"
        end

        context 'with the signed token of another champ,' do
          let(:other_champ) { create(:dossier, :with_populated_annotations).project_champs_private.first }
          let(:params) { { dossier_id: dossier.id, stable_id: annotation.stable_id, h: other_champ.verification_link_token, i: 0 } }
          it_behaves_like "he can't download pdf"
        end

        context 'with a forged token,' do
          let(:params) { { dossier_id: dossier.id, stable_id: annotation.stable_id, h: "k0_#{'A' * 22}", i: 0 } }
          it_behaves_like "he can't download pdf"
        end
      end
    end

    context 'when the PDF is malformed (qrcoding activated)' do
      let(:current_user) { instructeur.user }

      before do
        Flipper.enable(:qrcoded_pdf, procedure)
        allow(HexaPDF::Document).to receive(:open).and_raise(HexaPDF::MalformedPDFError.new("missing trailer"))
      end

      it 'logs a Sentry warning with blob context and redirects to the original blob' do
        expect(Sentry).to receive(:capture_message).with(
          "PieceJustificative: PDF malformé, tampon QR-code non apposé",
          hash_including(
            level: :warning,
            extra: hash_including(:procedure_id, :dossier_id, :champ_id, :blob_id, :blob_filename, :hexapdf_error)
          )
        )
        subject
        expect(response.status).to eq(302)
        expect(response.location).to include('active_storage')
      end
    end
  end

  describe 'ensure_legitimate_access' do
    let(:procedure) { create(:procedure, :published, types_de_champ_public: [{ type: :text }]) }
    let(:dossier) { create(:dossier, user: user, procedure: procedure) }
    let(:champ) { dossier.project_champs_public.first }

    before { sign_in user }

    it 'returns not found when the champ is not a piece_justificative' do
      put :update, params: { dossier_id: champ.dossier_id, stable_id: champ.stable_id }, format: :turbo_stream
      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'titre identite' do
    # pf: le champ « titre d'identité » rattache ses fichiers par ce contrôleur
    let(:procedure) { create(:procedure, :published, types_de_champ_public: [{ type: :titre_identite }]) }
    let(:dossier) { create(:dossier, user: user, procedure: procedure) }
    let(:champ) { dossier.project_champs_public.first }
    let(:file) { fixture_file_upload('spec/fixtures/files/image-no-exif.jpg', 'image/jpeg') }

    before { sign_in user }

    it 'attaches the file to a titre identite champ' do
      put :update, params: { dossier_id: champ.dossier_id, stable_id: champ.stable_id, blob_signed_id: file }, format: :turbo_stream
      expect(response).to have_http_status(:ok)
      expect(champ.reload.piece_justificative_file).to be_attached
    end
  end

  describe 'dossier state guard' do
    before { sign_in user }

    context 'when the dossier is en_instruction' do
      let(:dossier) { create(:dossier, :en_instruction, user: user, procedure: procedure) }
      let(:champ) { dossier.project_champs_public.first }

      it 'returns not found' do
        put :update, params: { dossier_id: champ.dossier_id, stable_id: champ.stable_id }, format: :turbo_stream
        expect(response).to have_http_status(:not_found)
      end
    end

    context 'when the dossier is accepte' do
      let(:dossier) { create(:dossier, :accepte, user: user, procedure: procedure) }
      let(:champ) { dossier.project_champs_public.first }

      it 'returns not found' do
        put :update, params: { dossier_id: champ.dossier_id, stable_id: champ.stable_id }, format: :turbo_stream
        expect(response).to have_http_status(:not_found)
      end
    end
  end

  describe 'private champ scope restriction' do
    before { sign_in user }

    context 'when a non-instructeur user tries to access a private champ' do
      let(:dossier) { create(:dossier, user: user, procedure: procedure) }
      let(:champ) { dossier.project_champs_private.first }

      it 'returns not found' do
        put :update, params: { dossier_id: champ.dossier_id, stable_id: champ.stable_id }, format: :turbo_stream
        expect(response).to have_http_status(:not_found)
      end
    end
  end

  describe '#update' do
    render_views
    before { sign_in user }

    subject do
      put :update, params: {
        dossier_id: champ.dossier_id,
        stable_id: champ.stable_id,
        blob_signed_id: file,
      }.compact, format: :turbo_stream
    end

    # pf: lot C DLNUF — un fichier ajouté par l'usager n'est plus « prérempli » : une nouvelle
    # sélection dans le référentiel ne doit pas l'écraser
    context 'when the champ was prefilled' do
      let(:file) { fixture_file_upload('spec/fixtures/files/piece_justificative_0.pdf', 'application/pdf') }

      before do
        dossier.champ_for_update(champ.type_de_champ, updated_by: :api).update!(prefilled: true)
      end

      it 'resets prefilled after the user adds a file' do
        subject
        expect(Champ.find_by(dossier_id: dossier.id, stable_id: champ.stable_id).prefilled).to be(false)
      end
    end

    context 'when the file is valid and then champ use external_data' do
      let(:file) { fixture_file_upload('spec/fixtures/files/piece_justificative_0.pdf', 'application/pdf') }

      before do
        allow_any_instance_of(Champs::PieceJustificativeChamp).to receive(:uses_external_data?).and_return(true)
        expect_any_instance_of(Champs::PieceJustificativeChamp).to receive(:fetch_later!)
      end

      it 'attach the file' do
        subject
        champ.reload
        expect(champ.piece_justificative_file.attached?).to be true
        expect(champ.piece_justificative_file[0].filename).to eq('piece_justificative_0.pdf')
      end

      it 'renders the attachment template as Javascript' do
        subject
        expect(response.status).to eq(200)
        expect(response.body).to include("<turbo-stream action=\"replace\" target=\"#{champ.input_group_id}\">")
      end

      it 'updates dossier.last_champ_updated_at' do
        expect { subject }.to change { dossier.reload.last_champ_updated_at }
      end

      it 'does not create a champ_revision' do
        subject
        expect(ChampRevision.where(champ_id: champ.id).first).to eq(nil)
      end

      context 'when the champ is private' do
        # les annotations privées ne sont modifiables que sur un dossier déposé
        let(:dossier) { create(:dossier, :en_construction, user: user, procedure: procedure) }
        let(:champ) { dossier.project_champs_private.first }
        let(:instructeur) { create(:instructeur) }
        let(:procedure) { create(:procedure, :published, :with_instructeur, types_de_champ_public: [{ type: :piece_justificative }], types_de_champ_private: [{ type: :piece_justificative }], instructeurs: [instructeur]) }

        before { sign_in instructeur.user }

        it 'create a champ_revision' do
          subject

          expect(ChampRevision.where(champ_id: champ.id).first.instructeur_id).to eq(instructeur.id)
        end

        it 'stocke les noms de fichiers dans la révision' do
          subject

          revision = ChampRevision.where(champ_id: champ.id).last
          expect(revision.value).to eq('piece_justificative_0.pdf')
          expect(revision.display_value).to eq('piece_justificative_0.pdf')
        end
      end
    end

    context 'when the champ uses external_data but is already fetched with another file' do
      let(:file) { fixture_file_upload('spec/fixtures/files/piece_justificative_0.pdf', 'application/pdf') }

      before do
        allow_any_instance_of(Champs::PieceJustificativeChamp).to receive(:uses_external_data?).and_return(true)
        champ.update_column(:external_state, :fetched)
      end

      it 'does not call fetch_later!' do
        expect_any_instance_of(Champs::PieceJustificativeChamp).not_to receive(:fetch_later!)
        subject
        expect(response.status).to eq(200)
      end
    end

    context 'when the champ is private and the dossier is not brouillon' do
      let(:file) { fixture_file_upload('spec/fixtures/files/piece_justificative_0.pdf', 'application/pdf') }
      let(:instructeur) { create(:instructeur) }
      let(:procedure) { create(:procedure, :published, :with_instructeur, types_de_champ_public: [{ type: :piece_justificative }], types_de_champ_private: [{ type: :piece_justificative }], instructeurs: [instructeur]) }
      let!(:dossier) { create(:dossier, :en_construction, user: user, procedure: procedure) }
      let!(:champ) { dossier.project_champs_private.first }

      # pf: must sign in as instructeur because only instructeurs can modify private champs
      # and ChampRevision.create_or_update_revision requires current_instructeur.id
      before { sign_in instructeur.user }

      it 'updates dossier.last_champ_private_updated_at' do
        expect { subject }.to change { dossier.reload.last_champ_private_updated_at }
      end

      # pf: une annotation privée ne doit pas rendre le dossier « modifié » côté usager,
      # sinon la notification dossier_modifie apparaît chez les instructeurs
      it 'does not update dossier.last_champ_updated_at' do
        expect { subject }.not_to change { dossier.reload.last_champ_updated_at }
      end
    end

    context 'when the champ is public and the dossier is en_construction' do
      let(:file) { fixture_file_upload('spec/fixtures/files/piece_justificative_0.pdf', 'application/pdf') }
      let!(:dossier) { create(:dossier, :en_construction, user: user, procedure: procedure) }
      let!(:champ) { dossier.project_champs_public.first }

      it 'renders the footer with submit button' do
        subject
        expect(response.body).to include('Déposer les modifications')
      end
    end

    context 'when the file is invalid' do
      let(:file) { fixture_file_upload('spec/fixtures/files/invalid_file_format.json', 'bad/bad') }

      it 'doesn’t attach the file' do
        subject
        expect(champ.reload.piece_justificative_file.attached?).to be false
      end

      it 'renders an error' do
        subject
        expect(response.status).to eq(422)
        expect(response.header['Content-Type']).to include('application/json')
        expect(response.parsed_body).to eq({ 'errors' => ['Piece justificative file n’est pas d’un type accepté'] })
      end
    end
  end

  describe '#template' do
    before { freeze_time }

    subject do
      get :template, params: {
        dossier_id: champ.dossier_id,
        stable_id: champ.stable_id,
      }
    end

    context "user signed in" do
      before { sign_in user }

      it 'redirects to the template' do
        subject
        expect(response).to redirect_to(rails_blob_url(champ.type_de_champ.piece_justificative_template.blob, disposition: 'attachment'))
      end
    end

    context "another user signed in" do
      before { sign_in create(:user) }

      it "should not share template url" do
        expect { subject }.to raise_error(ActiveRecord::RecordNotFound)
      end
    end

    context "user anonymous" do
      it 'does not redirect to the template' do
        subject
        expect(response).to redirect_to(new_user_session_path)
      end
    end
  end
end
