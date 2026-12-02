# frozen_string_literal: true

RSpec.describe ProConnectSessionConcern, type: :controller do
  class TestController < ActionController::Base
    include ProConnectSessionConcern
  end

  controller TestController do
  end

  describe '#set_pro_connect_session_info_cookie and #session_info' do
    before do
      controller.set_pro_connect_session_info_cookie(42, mfa: true)
      # pf: le concern PF interroge aussi loged_in_with_france_connect (connexion Microsoft)
      allow(controller).to receive(:current_user).and_return(double(id: user_id, loged_in_with_france_connect:))
    end

    let(:loged_in_with_france_connect) { nil }

    describe 'when the user id matches' do
      let(:user_id) { 42 }

      it 'stores and retrieves the session info correctly' do
        expect(controller.logged_in_with_pro_connect?).to be true
        expect(controller.pro_connect_mfa?).to be true
      end
    end

    describe 'when the user id does not match' do
      let(:user_id) { 43 }

      it 'does not retrieve the session info' do
        expect(controller.logged_in_with_pro_connect?).to be false
        expect(controller.pro_connect_mfa?).to be false
      end
    end

    # pf: une connexion Microsoft @administration.gov.pf vaut connexion professionnelle,
    # mais ne porte pas d'information MFA (le lien de connexion sécurisée reste envoyé)
    describe 'when the user is logged in with Microsoft without ProConnect cookie' do
      let(:user_id) { 43 }
      let(:loged_in_with_france_connect) { 'microsoft' }

      it 'is considered logged in with pro connect, without mfa' do
        expect(controller.logged_in_with_pro_connect?).to be true
        expect(controller.pro_connect_mfa?).to be false
      end
    end
  end
end
