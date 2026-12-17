# Images et vidéos dans les annonces « Nouveautés »

Statut : conception approuvée le 2026-12-16.

## Intention

Une courte vidéo montre une nouveauté mieux qu’un texte, et se produit facilement avec Playwright. Un super-admin doit pouvoir en insérer une dans une annonce, comme une image.

## Existant (vérifié par specs jetables)

- Glisser un PNG ou un MP4 dans l’éditeur Trix l’envoie et le stocke.
- À l’affichage, l’image apparaît mais le MP4 ne produit rien : `_blob.html.erb` ne gère que les fichiers « representable », et le sanitizer ActionText retire `<video>`.
- Le bouton « joindre » est masqué par `actiontext.scss`.
- Trix ne sérialise pas un fichier dont l’envoi n’est pas terminé : enregistrer trop tôt le perd sans message.

## Objectifs

- Bouton « joindre » visible dans l’éditeur des annonces seulement (pas dans celui des modèles d’e-mail).
- Fichiers acceptés : PNG, JPEG, GIF, WebP et MP4, 20 Mo maximum (20 × 1024 × 1024 octets). Tout autre fichier est refusé avec un message, que ce soit par bouton, glisser-déposer ou collage.
- Lecteur avec contrôles, sans lecture automatique, seules les métadonnées sont chargées à l’ouverture (`preload="metadata"`), ce qui affiche en général la première image au lieu d’un cadre gris.
- Enregistrement bloqué, avec un message, tant qu’un envoi n’est pas terminé.

## Hors périmètre

- Conversion WebM → MP4 côté serveur (ffmpeg absent de l’image) : elle se fait avant l’envoi, `ffmpeg -i demo.webm -c:v libx264 -pix_fmt yuv420p -movflags +faststart -an demo.mp4`.
- Image d’attente (poster), sous-titres, lien « Nouveautés » pour les usagers.
- Correction du lien mal formé (upstream #14253) : PR séparée.

## Contraintes

- Aucune migration, aucune dépendance.
- Ne pas toucher à `form_component.html.haml` (conversion ERB prévue upstream, #14905).
- Spécificités marquées `pf:` ; textes d’interface avec l’apostrophe « ’ ».
- Accessibilité : le lecteur porte un `aria-label` (légende, à défaut nom du fichier) ; le texte de l’annonce décrit ce que montre la vidéo (règle de rédaction).

## Approches

1. **Média dans le texte (retenue)** : réutilise Trix et ActionText ; plusieurs médias, placés librement.
2. Champ « fichier joint » séparé : plus de code, un seul média à une place fixe.
3. Hébergement YouTube ou PeerTube : un tiers, des traceurs possibles, une ouverture de la CSP.

## Choix laissés à l’implémentation, tranchés ici

- Le filtre est côté navigateur seulement : les auteurs sont des super-admins, c’est un garde-fou et non une barrière de sécurité.
- Le lien signé du fichier expire après 1 h : une page restée ouverte plus longtemps doit être rechargée pour lancer la vidéo.

## À vérifier après déploiement

Lecture et déplacement dans la vidéo depuis le S3 de production, sur ordinateur et sur iPhone.
