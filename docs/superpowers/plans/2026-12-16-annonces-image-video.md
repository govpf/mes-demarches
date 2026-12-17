# Images et vidéos dans les annonces — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** permettre à un super-admin d’insérer une image ou une vidéo MP4 dans une annonce, et la lire sur la page Nouveautés.

**Architecture:** on réutilise l’envoi direct Trix/ActionText existant. Le rendu gagne une branche vidéo dans le gabarit de blob et quelques balises autorisées ; l’éditeur gagne un filtre et une garde d’envoi dans `TrixController`.

**Tech Stack:** Rails 7.2, ActionText, Trix 2.1, Stimulus (TypeScript), RSpec/Capybara.

**Spec:** `docs/superpowers/specs/2026-12-16-annonces-image-video-design.md`

## Global Constraints

- Types acceptés : `image/png`, `image/jpeg`, `image/gif`, `image/webp`, `video/mp4` ; taille maximale `20 * 1024 * 1024` octets.
- Aucune migration, aucune dépendance, aucun changement dans `form_component.html.haml`.
- Commentaires `pf:` sur chaque ajout ; apostrophe « ’ » dans les textes d’interface.
- Specs système en headless : préfixer par `NO_HEADLESS=`.

## Review Focus

1. Enregistrer pendant l’envoi d’une grosse vidéo : message, rien n’est perdu (tâche 2).
2. Déposer le WebM brut de Playwright : refus expliqué, pas un fichier invisible (tâche 2).
3. Coller une capture d’écran dans l’éditeur : acceptée comme par glisser-déposer (tâche 2).
4. Éditeur des modèles d’e-mail : le bouton « joindre » y reste masqué (tâche 2).
5. Autre pièce jointe non affichable (ex. ZIP d’une ancienne annonce) : la page s’affiche toujours (tâche 1).

---

### Task 1: Affichage de la vidéo sur la page Nouveautés

**Files:**
- Modify: `app/views/active_storage/blobs/_blob.html.erb`
- Modify: `app/helpers/release_notes_helper.rb` (`sanitizer_allowed_tags`, `sanitizer_allowed_attributes`)
- Modify: `app/assets/stylesheets/actiontext.scss`
- Test: `spec/controllers/release_notes_controller_spec.rb`

**Interfaces:**
- Produces: un blob `video/mp4` inséré dans une annonce rend `figure.attachment.attachment--video > video[controls][preload="metadata"][playsinline][aria-label][src]`.

- [ ] **Step 1: Écrire les tests**, dans `describe 'GET index'` :

```ruby
describe 'attachments rendering in release notes' do
  render_views
  let(:user) { admin }
  let(:content_type) { 'video/mp4' }
  let(:filename) { 'demo.mp4' }
  let(:blob) { ActiveStorage::Blob.create_and_upload!(io: StringIO.new('x'), filename:, content_type:, identify: false) }
  let(:body) { ActionText::Content.new('<div>Démo</div>').append_attachables([blob]) }
  let!(:note_admin) { create(:release_note, categories: ['administrateur'], body:) }
  let(:html) { Nokogiri::HTML(response.body) }

  before { get :index }

  it 'renders an mp4 in a player that only preloads its metadata' do
    video = html.at_css('figure.attachment--video video')
    expect(video['src']).to include('demo.mp4')
    expect(video['preload']).to eq('metadata')
    expect(video['aria-label']).to eq('demo.mp4')
    expect(video.attributes.keys).to include('controls', 'playsinline')
    expect(video.attributes.keys).not_to include('autoplay')
  end

  context 'with a file that cannot be displayed' do
    let(:content_type) { 'application/zip' }
    let(:filename) { 'archive.zip' }

    it 'still renders the announce' do
      expect(response).to have_http_status(:ok)
      expect(response.body).to include('Démo')
      expect(html.at_css('video')).to be_nil
    end
  end
end
```

- [ ] **Step 2: Vérifier l’échec.** `bundle exec rspec spec/controllers/release_notes_controller_spec.rb` : le test MP4 échoue (`video` vaut `nil`), le test ZIP passe déjà.

- [ ] **Step 3: Gabarit.** Ajouter une branche `elsif blob.content_type == 'video/mp4'` à la condition existante, sans modifier la branche image. `src` vient de `url_for(blob)`, `aria-label` de `blob.try(:caption).presence || blob.filename`. Afficher un `figcaption.attachment__caption` seulement si une légende existe.

- [ ] **Step 4: Sanitizer.** Ajouter `video` aux balises ; `controls preload playsinline aria-label` aux attributs.

- [ ] **Step 5: Style.** Pour `.attachment--video video` : `width: 100%`, `aspect-ratio: 16 / 9`. C’est ce qui réserve la place du lecteur.

- [ ] **Step 6: Vérifier.** `bundle exec rspec spec/controllers/release_notes_controller_spec.rb spec/helpers/release_notes_helper_spec.rb` : 0 échec.

- [ ] **Step 7: Commit** `feat(annonces): lit les vidéos MP4 sur la page Nouveautés`.

### Task 2: Insertion depuis l’éditeur

**Files:**
- Modify: `app/javascript/controllers/lazy/trix_controller.ts`
- Modify: `app/assets/stylesheets/actiontext.scss`
- Test (create): `spec/system/super_admins/release_notes_spec.rb`

**Interfaces:**
- Consumes: le rendu `figure.attachment--video video` de la tâche 1.
- Produces: dans `#release_notes_fieldset`, filtre sur `trix-file-accept` et garde sur le `submit` du formulaire parent.

Messages exacts :
- type : `Format non accepté. Utilisez une image (PNG, JPEG, GIF, WebP) ou une vidéo MP4.`
- taille : `Fichier trop lourd : 20 Mo maximum.`
- envoi : `Un fichier n’est pas encore envoyé. Attendez la fin de l’envoi, ou retirez-le s’il a échoué.`

- [ ] **Step 1: Écrire la spec système** (`type: :system, js: true`, `login_as create(:super_admin), scope: :super_admin`). Deux aides locales : `drop_file(name, type, size: 12)` et `paste_file(name, type)`, qui émettent sur `trix-editor` un `DragEvent('drop')` ou un `ClipboardEvent('paste')` portant un `DataTransfer` avec un `File`. Tests :

```ruby
it 'publishes an announce with a video' do
  drop_file('demo.mp4', 'video/mp4')
  expect(page).to have_css('trix-editor figure.attachment--mp4')
  expect(page).to have_no_css('trix-editor progress')
  check 'Instructeur'
  click_on 'Valider'
  expect(page).to have_text('L’annonce a été sauvegardée.')
  visit release_notes_path(categories: ['instructeur'])
  expect(page).to have_css('figure.attachment--video video[src*="demo.mp4"]')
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
end

it 'does not save while a file is uploading' do
  # une URL d’envoi sans réponse valable laisse le fichier en attente
  page.execute_script("document.querySelector('trix-editor').dataset.directUploadUrl = '/404'")
  drop_file('demo.mp4', 'video/mp4')
  check 'Instructeur'
  message = accept_alert { click_on 'Valider' }
  expect(message).to include('pas encore envoyé')
  expect(ReleaseNote.count).to eq(0)
end

it 'shows the attach button only in the announce editor' do
  expect(page).to have_css('.trix-button-group--file-tools', visible: :visible)
end
```

Plus un test sur la page d’édition d’un modèle d’e-mail (administrateur connecté) : `expect(page).to have_css('trix-editor')` puis `have_no_css('.trix-button-group--file-tools', visible: :visible)`.

- [ ] **Step 2: Vérifier l’échec.** `NO_HEADLESS= bundle exec rspec spec/system/super_admins/release_notes_spec.rb` : échouent les deux refus, la garde d’envoi et le bouton visible. La vidéo, le collage et l’éditeur d’e-mail passent déjà.

- [ ] **Step 3: CSS.** Garder la règle de masquage globale et ajouter `#release_notes_fieldset .trix-button-group--file-tools { display: flex; }`.

- [ ] **Step 4: `TrixController`.** Dans `connect()` / `disconnect()`, poser et retirer :
  - sur `this.element`, `trix-file-accept` : `preventDefault()` et `window.alert(message)` si le type ou la taille est refusé ;
  - sur `this.element.closest('form')`, `submit` : même traitement si un fichier de `editor.getDocument().getAttachments()` répond vrai à `isPending()`.

  L’éditeur d’e-mail n’est pas concerné : son `trix-editor` est hors de l’élément du contrôleur. Typer localement le strict nécessaire, car `trix` n’a pas de types dans le projet.

- [ ] **Step 5: Vérifier.** La commande du step 2 donne 0 échec ; `npx tsc --noEmit` et `bundle exec rubocop` sur les fichiers modifiés ne signalent rien de nouveau.

- [ ] **Step 6: Essai réel.** Enregistrer un court WebM avec Playwright, le convertir avec la commande de la spec, l’insérer en local et le lire sur la page Nouveautés. Si ffmpeg manque, le signaler au lieu de déclarer l’essai fait.

- [ ] **Step 7: Commit** `feat(annonces): joint images et vidéos depuis l’éditeur`.
