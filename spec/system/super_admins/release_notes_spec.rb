# frozen_string_literal: true

describe 'Attachments in release notes', js: true do
  # `bytes` commence par une signature MP4 : le type est réidentifié à l’enregistrement
  def build_transfer_js(name, type, size)
    <<~JS
      const bytes = new Uint8Array(#{size});
      bytes.set([0, 0, 0, 24, 102, 116, 121, 112, 109, 112, 52, 50]);
      const transfer = new DataTransfer();
      transfer.items.add(new File([bytes], #{name.to_json}, { type: #{type.to_json} }));
      const editor = document.querySelector('trix-editor');
    JS
  end

  def drop_file(name, type, size: 12)
    page.execute_script(<<~JS)
      #{build_transfer_js(name, type, size)}
      const { x, y } = editor.getBoundingClientRect();
      // différé : une alerte ouverte pendant execute_script bloquerait le pilote
      setTimeout(() => editor.dispatchEvent(new DragEvent('drop', { bubbles: true, cancelable: true, dataTransfer: transfer, clientX: x + 20, clientY: y + 20 })));
    JS
  end

  def paste_file(name, type)
    page.execute_script(<<~JS)
      #{build_transfer_js(name, type, 12)}
      setTimeout(() => editor.dispatchEvent(new ClipboardEvent('paste', { bubbles: true, cancelable: true, clipboardData: transfer })));
    JS
  end

  context 'when a super admin edits an announce' do
    before do
      login_as create(:super_admin), scope: :super_admin
      visit new_super_admins_release_note_path
      expect(page).to have_css('trix-editor[contenteditable]')
    end

    it 'publishes an announce with a video' do
      drop_file('demo.mp4', 'video/mp4')
      expect(page).to have_css('trix-editor figure.attachment--mp4')
      expect(page).to have_no_css('trix-editor progress')
      find('label', text: 'Instructeur').click
      click_on 'Valider'
      expect(page).to have_text('L’annonce a été sauvegardée.')

      visit release_notes_path(categories: ['instructeur'])
      expect(page).to have_css('figure.attachment--video video[src*="demo.mp4"]')
      # le lecteur occupe toute la largeur avant même le chargement : la page ne saute pas au clic
      expect(page.evaluate_script("document.querySelector('.trix-content').clientWidth - document.querySelector('.trix-content video').clientWidth")).to eq(0)
    end

    it 'accepts a pasted screenshot' do
      paste_file('capture.png', 'image/png')
      expect(page).to have_css('trix-editor figure.attachment--png')
    end

    it 'refuses a webm' do
      message = accept_alert { drop_file('demo.webm', 'video/webm') }
      expect(message).to include('Format non accepté')
      expect(page).to have_no_css('trix-editor figure')
    end

    it 'refuses a file over 20 MB' do
      message = accept_alert { drop_file('demo.mp4', 'video/mp4', size: 20.megabytes + 1) }
      expect(message).to include('20 Mo maximum')
      expect(page).to have_no_css('trix-editor figure')
    end

    it 'does not save while a file is uploading' do
      # une URL d’envoi sans réponse valable laisse le fichier en attente
      page.execute_script("document.querySelector('trix-editor').dataset.directUploadUrl = '/404'")
      drop_file('demo.mp4', 'video/mp4')
      expect(page).to have_css('trix-editor figure.attachment--mp4')
      find('label', text: 'Instructeur').click
      message = accept_alert { click_on 'Valider' }
      expect(message).to include('pas encore envoyé')
      expect(ReleaseNote.count).to eq(0)
    end

    it 'shows the attach button' do
      expect(page).to have_css('.trix-button-group--file-tools', visible: :visible)
    end
  end

  context 'when an administrateur edits a mail template' do
    let(:administrateur) { administrateurs(:default_admin) }
    let(:procedure) { create(:procedure, administrateurs: [administrateur]) }

    it 'keeps the attach button hidden' do
      login_as administrateur.user, scope: :user
      visit edit_admin_procedure_mail_template_path(procedure, Mails::InitiatedMail::SLUG)

      expect(page).to have_css('trix-editor[contenteditable]')
      expect(page).to have_css('.trix-button-group--text-tools', visible: :visible)
      expect(page).to have_no_css('.trix-button-group--file-tools', visible: :visible)
    end
  end
end
