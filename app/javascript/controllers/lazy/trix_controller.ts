import { Controller } from '@hotwired/stimulus';
import 'trix';
import '@rails/actiontext';

// pf: images et vidéos dans les annonces. Les types acceptés sont ceux que
// app/views/active_storage/blobs/_blob.html.erb sait afficher.
const ACCEPTED_TYPES = [
  'image/png',
  'image/jpeg',
  'image/gif',
  'image/webp',
  'video/mp4'
];
const MAX_FILE_SIZE = 20 * 1024 * 1024;

type FileAcceptEvent = Event & { file: File };
type TrixEditorElement = HTMLElement & {
  editor: {
    getDocument(): { getAttachments(): { isPending(): boolean }[] };
  };
};

export class TrixController extends Controller<HTMLElement> {
  #form: HTMLFormElement | null = null;

  connect() {
    this.#form = this.element.closest('form');
    this.element.addEventListener('trix-file-accept', this.#onFileAccept);
    this.#form?.addEventListener('submit', this.#onSubmit);
  }

  disconnect() {
    this.element.removeEventListener('trix-file-accept', this.#onFileAccept);
    this.#form?.removeEventListener('submit', this.#onSubmit);
  }

  #onFileAccept = (event: Event) => {
    const { file } = event as FileAcceptEvent;

    if (!ACCEPTED_TYPES.includes(file.type)) {
      event.preventDefault();
      window.alert(
        'Format non accepté. Utilisez une image (PNG, JPEG, GIF, WebP) ou une vidéo MP4.'
      );
    } else if (file.size > MAX_FILE_SIZE) {
      event.preventDefault();
      window.alert('Fichier trop lourd : 20 Mo maximum.');
    }
  };

  // Trix ne sérialise pas un fichier en attente : il serait perdu sans message.
  #onSubmit = (event: Event) => {
    const editors =
      this.element.querySelectorAll<TrixEditorElement>('trix-editor');
    const pending = [...editors].some(({ editor }) =>
      editor
        .getDocument()
        .getAttachments()
        .some((attachment) => attachment.isPending())
    );

    if (pending) {
      event.preventDefault();
      window.alert(
        'Un fichier n’est pas encore envoyé. Attendez la fin de l’envoi, ou retirez-le s’il a échoué.'
      );
    }
  };
}
