# frozen_string_literal: true

describe EditableChamp::DossierLinkComponent, type: :component do
  let(:user) { create(:user) }
  let(:viewer) { user }
  let(:cible) { create(:procedure, :published, libelle: 'Démarche cible') }
  let(:targets) { [cible] }
  let(:options) { { procedures_limit: '1', dossier_link_procedure_ids: targets.map(&:id) } }
  let(:procedure) { create(:procedure, types_de_champ_public: [{ type: :dossier_link, **options }]) }
  let(:dossier) { create(:dossier, :en_construction, procedure:, user:) }
  let(:champ) { dossier.project_champs_public.first }
  let(:own_dossier) { create(:dossier, :en_instruction, procedure: cible, user:, depose_at: Date.new(2026, 3, 14)) }
  let(:another_account_dossier) { create(:dossier, :en_construction, procedure: cible, user: create(:user)) }

  before { Current.user = viewer }
  after { Current.reset }

  def render_champ(champ)
    component = nil
    ActionView::Base.empty.form_for(champ, url: '/') do |form|
      component = EditableChamp::EditableChampComponent.new(champ:, form:)
    end

    render_inline(component)
  end

  context 'when the user owns a dossier in the target' do
    before { own_dossier }

    it 'lists it without selecting it' do
      render_champ(champ)

      expect(page.all('option').map(&:text)).to eq([
        'Sélectionnez un dossier',
        "N° #{own_dossier.id} - déposé le #{I18n.l(Date.new(2026, 3, 14))} - en\u00A0instruction",
        'Autre numéro de dossier…',
      ])
      expect(page).not_to have_css('option[selected]')
      expect(page).not_to have_css('input[type=text]')
      expect(page).not_to have_css('optgroup')
    end

    it 'shows the text field once another number is chosen' do
      champ.value = '__other__'
      render_champ(champ)

      expect(page).to have_css('option[selected]', text: 'Autre numéro de dossier…')
      expect(page).to have_field('Numéro du dossier')
      expect(page).to have_css('input[type=text][required]')
    end

    it 'keeps a number which is not in the list' do
      champ.value = another_account_dossier.id.to_s
      render_champ(champ)

      expect(page).to have_css('option[selected]', text: 'Autre numéro de dossier…')
      expect(page).to have_field('Numéro du dossier', with: another_account_dossier.id.to_s)
      expect(page).to have_css('.fr-message--info', text: 'Démarche cible')
      expect(page).to have_text('Ce dossier a été déposé depuis un autre compte que le vôtre.')
    end

    it 'does not mention another account for an own dossier' do
      champ.value = own_dossier.id.to_s
      render_champ(champ)

      expect(page).to have_css('option[selected]', text: "N° #{own_dossier.id}")
      expect(page).to have_css('.fr-message--info', text: 'Démarche cible')
      expect(page).not_to have_text('un autre compte que le vôtre')
    end

    it 'shows no summary for a dossier of another procedure, even before validation' do
      champ.value = create(:dossier, :en_construction, procedure: create(:procedure, libelle: 'Hors sujet')).id.to_s
      render_champ(champ)

      expect(page).not_to have_text('Hors sujet')
      expect(page).not_to have_text('un autre compte que le vôtre')
    end

    context 'when the viewer is only invited' do
      let(:viewer) { create(:user) }

      it 'does not disclose the dossiers of the owner' do
        render_champ(champ)

        expect(page).to have_css('input[type=text]')
        expect(page).not_to have_css('select')
        expect(page).not_to have_text(own_dossier.id.to_s)
      end
    end

    context 'with several targets' do
      let(:other_cible) { create(:procedure, :published, libelle: 'Autre cible') }
      let(:targets) { [cible, other_cible] }

      it 'groups the dossiers by procedure' do
        create(:dossier, :accepte, procedure: other_cible, user:)
        render_champ(champ)

        expect(page.all('optgroup').pluck(:label)).to eq(['Démarche cible', 'Autre cible'])
      end
    end

    context 'without any target' do
      let(:options) { {} }

      it 'does not look for dossiers to propose' do
        champ
        queries = []
        callback = -> (*, payload) { queries << payload[:sql] }
        ActiveSupport::Notifications.subscribed(callback, 'sql.active_record') { render_champ(champ) }

        expect(queries.grep(/FROM "dossiers".*"procedure_revisions"/m)).to be_empty
      end

      it 'keeps the free input, without mentioning another account' do
        champ.value = another_account_dossier.id.to_s
        render_champ(champ)

        expect(page).to have_css('input[type=text]')
        expect(page).to have_css('.fr-message--info', text: 'Démarche cible')
        expect(page).not_to have_text('un autre compte que le vôtre')
      end
    end

    context 'in a private annotation' do
      let(:procedure) { create(:procedure, types_de_champ_private: [{ type: :dossier_link, **options }]) }
      let(:champ) { dossier.project_champs_private.first }

      it 'keeps the free input, without mentioning another account' do
        champ.value = another_account_dossier.id.to_s
        render_champ(champ)

        expect(page).to have_css('input[type=text]')
        expect(page).not_to have_css('select')
        expect(page).not_to have_text('un autre compte que le vôtre')
      end
    end

    context 'in two rows of a repetition' do
      let(:procedure) { create(:procedure, types_de_champ_public: [{ type: :repetition, mandatory: true, children: [{ type: :dossier_link, **options }] }]) }
      let(:dossier) { create(:dossier, :en_construction, :with_populated_champs, procedure:, user:) }

      it 'keeps the state of each row' do
        first, second = dossier.project_champs_public.first.rows.first(2).map(&:first)
        first.value = '__other__'
        second.value = own_dossier.id.to_s

        render_champ(first)
        expect(page).to have_css('option[selected]', text: 'Autre numéro de dossier…')

        render_champ(second)
        expect(page).to have_css('option[selected]', text: "N° #{own_dossier.id}")
        expect(page).not_to have_css('input[type=text]')
      end
    end
  end

  context 'when the user owns no dossier in the target' do
    context 'with several targets' do
      let(:targets) { [cible, create(:procedure, :published, libelle: 'Autre cible')] }

      it 'uses the plural' do
        render_champ(champ)

        expect(page).to have_text('Vous n’avez pas de dossier déposé dans les démarches « Démarche cible », « Autre cible ».')
      end
    end

    it 'explains it, with a link to the procedure' do
      render_champ(champ)

      expect(page).to have_css('input[type=text]')
      expect(page).to have_text('Vous n’avez pas de dossier déposé dans la démarche « Démarche cible ».')
      expect(page).to have_link('Déposer un dossier dans la démarche « Démarche cible »', href: "/commencer/#{cible.path}")
    end

    context 'when the target is not published' do
      let(:cible) { create(:procedure, libelle: 'Démarche cible') }

      it 'shows no link' do
        render_champ(champ)

        expect(page).to have_text('Vous n’avez pas de dossier déposé')
        expect(page).not_to have_link('Déposer un dossier', exact: false)
      end
    end
  end
end
