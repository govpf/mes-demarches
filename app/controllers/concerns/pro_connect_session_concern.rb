# frozen_string_literal: true

# pf: En Polynésie française, ProConnect est remplacé par Microsoft @administration.gov.pf
# Ce concern permet de restreindre l'accès à certaines procédures sensibles
# en obligeant les instructeurs/administrateurs à s'authentifier via leur compte professionnel.
module ProConnectSessionConcern
  extend ActiveSupport::Concern

  SESSION_INFO_COOKIE_NAME = :pro_connect_session_info

  included do
    helper_method :logged_in_with_pro_connect?

    def set_pro_connect_session_info_cookie(user_id, mfa: false)
      # pf: Gestion hybride - on set le cookie pour compatibilité upstream ProConnect
      value = { user_id:, mfa: }.to_json
      cookies.encrypted[SESSION_INFO_COOKIE_NAME] = { value:, secure: Rails.env.production?, httponly: true }
    end

    def logged_in_with_pro_connect?
      # pf: Gestion hybride pour supporter à la fois :
      # - upstream ProConnect (cookie chiffré)
      # - PF Microsoft @administration.gov.pf (loged_in_with_france_connect)
      return false if current_user.blank?

      # upstream : vérification via cookie ProConnect
      cookie_check = pro_connect_session.present?

      # pf : vérification via attribut Microsoft
      microsoft_check = current_user.loged_in_with_france_connect == 'microsoft'

      cookie_check || microsoft_check
    end

    def pro_connect_mfa?
      pro_connect_session['mfa'] == true
    end

    def delete_pro_connect_session_info_cookie
      # pf: Gestion hybride - on delete le cookie pour compatibilité upstream ProConnect
      # Note : en PF, loged_in_with_france_connect est écrasé lors de la prochaine connexion
      cookies.delete SESSION_INFO_COOKIE_NAME
    end
  end

  private

  def pro_connect_session
    session = if cookies.encrypted[SESSION_INFO_COOKIE_NAME].present?
      JSON.parse(cookies.encrypted[SESSION_INFO_COOKIE_NAME])
    else
      {}
    end

    session['user_id'] == current_user.id ? session : {}
  end
end
