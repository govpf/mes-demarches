# frozen_string_literal: true

class Champs::PieceJustificativeController < Champs::ChampController
  include VerificationLinkAccessConcern

  before_action :ensure_legitimate_access

  def show
    # pf used to redirect to this route to download PJ ==> if param h is present (old pf link) then redirect to new route
    return redirect_to download_path if params[:h].present?

    respond_to do |format|
      format.turbo_stream
      format.html { redirect_back(fallback_location: root_url) }
    end
  end

  def download_path
    champs_piece_justificative_download_path({ dossier_id: params[:dossier_id], stable_id: params[:stable_id], row_id: params[:row_id], h: params[:h], i: "0" })
  end

  def update
    if attach_piece_justificative
      render :show
    else
      render json: { errors: @champ.errors.full_messages }, status: 422
    end
  end

  def download
    if @champ&.is_a? Champs::PieceJustificativeChamp
      index = (params[:i] || "0").to_i
      if (0...@champ.piece_justificative_file.size).cover?(index)
        blob = @champ.piece_justificative_file[index]
        if blob.filename.extension == 'pdf' && @champ.dossier.procedure.feature_enabled?(:qrcoded_pdf)
          begin
            send_data StampService.new.stamp(blob, @champ.type_de_champ.dynamic_type.download_url(@champ, index)), filename: blob.filename.to_s, type: 'application/pdf'
          rescue HexaPDF::MalformedPDFError => e
            log_malformed_pdf_to_sentry(blob, e)
            redirect_to blob.url, status: :found, allow_other_host: true
          end
        else
          redirect_to blob.url, status: :found, allow_other_host: true
        end
      else
        flash.alert = "Le document demandé n'existe pas."
        redirect_to :root, status: :bad_request
      end
    else
      flash.alert = "Le document demandé n'existe pas ou vous n'avez pas l'autorisation d'y accéder."
      redirect_to :root, status: :bad_request
    end
  end

  def template
    piece_justificative_template = @champ.type_de_champ.piece_justificative_template
    if piece_justificative_template.attached?
      redirect_to rails_blob_url(piece_justificative_template.blob, disposition: 'attachment')
    else
      flash.alert = "Le modèle demandé n’existe pas."
      redirect_to :root, status: :bad_request
    end
  end

  private

  def log_malformed_pdf_to_sentry(blob, error)
    extra = {
      procedure_id: @champ.dossier.procedure.id,
      dossier_id: @champ.dossier.id,
      champ_id: @champ.id,
      blob_id: blob.id,
      blob_filename: blob.filename.to_s,
      blob_byte_size: blob.byte_size,
      blob_content_type: blob.content_type,
      hexapdf_error: error.message,
    }
    Sentry.capture_message("PieceJustificative: PDF malformé, tampon QR-code non apposé", level: :warning, extra: extra)
  end

  def ensure_legitimate_access
    # pf: @champ est nil si le lien permanent (h) ne correspond pas ; download gère ce cas
    return if @champ.nil? || @champ.piece_justificative_or_titre_identite?

    head :not_found
  end

  def attach_piece_justificative
    save_succeed = nil

    ActiveStorage::Attachment.transaction do
      @champ.piece_justificative_file.attach(params[:blob_signed_id])
      # pf: lot C DLNUF — un fichier ajouté par l'usager : le champ n'est plus « prérempli », une
      # nouvelle sélection dans le référentiel ne doit plus le remplacer
      @champ.prefilled = false
      context = @champ.public? ? :champs_public_value : :champs_private_value
      save_succeed = @champ.save(context:)
    end

    # pf: track revisions for private champs (annotations) modified by instructeurs
    # Note: current_instructeur must be present when modifying private champs
    if @champ.private?
      ChampRevision.create_or_update_revision(@champ, current_instructeur.id)
    end

    # pf: pas de bump inconditionnel de last_champ_updated_at ici (ligne upstream 2022 retirée depuis) :
    # update_timestamps distingue public / privé, sinon une PJ d'annotation rendait le dossier « modifié »
    if save_succeed
      @champ.fetch_later! if @champ.uses_external_data? && @champ.may_fetch_later?

      @champ.update_timestamps

      # pf: cascade explicite des formules dépendantes — remplace l'ancien
      # callback after_save sur Champ.
      @champ.dossier.refresh_formulas_after(@champ)

      dossier = DossierPreloader.load_one(@champ.dossier, pj_template: true)
      # because preloader reassigns new champ instances champs, we have to reassign it
      @champ = dossier.champs.find { it.id == @champ.id }
    end

    save_succeed
  end

  def find_champ
    h = params[:h]
    return super if h.blank?

    dossier = Dossier.includes(:champs, revision: [:revision_types_de_champ]).find(params[:dossier_id])
    type_de_champ = dossier.find_type_de_champ_by_stable_id(params[:stable_id])
    champ = dossier.project_champ(type_de_champ, row_id: params_row_id)
    verification_link_granted?(champ, h) ? champ : nil
  end
end
