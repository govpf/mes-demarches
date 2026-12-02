# Préparation quotidienne du prochain lot upstream — conception

Date : 2026-11-27, révisé le 2026-12-01. Statut : validé le 2026-12-01.

## Intention

Le fork a 116 releases upstream de retard, soit une cinquantaine de lots au rythme du
planificateur (`.claude/scripts/upstream_lots.rb`). Intégrer un lot demande des arbitrages
humains, mais l'essentiel du temps d'une session part dans la lecture : conflits, fusions
sans conflit qui cassent du code PF, maintenance tasks, specs.

On veut que cette lecture soit faite avant l'arrivée du mainteneur. Chaque matin, un
**dossier d'arbitrage** du prochain lot l'attend : il n'a plus qu'à trancher. S'il n'a pas
le temps, le dossier reste en attente, sans conséquence.

Ce n'est pas une intégration automatique. La machine prépare, l'humain décide.

## Buts

1. Chaque matin où un lot est à faire, un dossier d'arbitrage complet existe, avec la
   branche de préparation correspondante, testée par la CI GitHub.
2. Le matin, une commande ouvre une session qui lit ce dossier et enchaîne sur les
   arbitrages, puis sur la suite normale du skill `upstream-integration` (commit, PR).
3. Un dossier non traité reste valable et n'est pas refait tant que `devpf` n'a pas bougé.

## Hors périmètre

- Décider à la place du mainteneur, ouvrir une PR, merger, publier une release, déployer.
- Préparer plusieurs lots d'avance.
- Notifier (mail, Teams, bureau). Le mainteneur lance la commande du matin quand il veut.
- Vérifier l'état de la production (pods, maintenance tasks) : inaccessible sans le mainteneur (VPN, WAF).
- Exécution de la préparation dans le cloud (seule la CI tourne sur GitHub).
- Ouvrir une PR pendant la préparation.

## Ce qui serait un échec, même si « ça marche »

- Un merge dans `devpf`, une release ou un déploiement déclenchés sans le mainteneur.
  (Un envoi de branche ou une PR ouverte par erreur serait un incident à corriger, pas un
  échec : voir les verrous du clone.)
- Le dépôt de travail du mainteneur modifié (branche courante, index, fichiers, config).
- Des dossiers qui s'empilent, ou un dossier refait chaque jour alors que rien n'a changé.
- Des jetons consommés les jours où il n'y a rien à préparer.
- Le dossier d'arbitrage versionné dans le dépôt : il est public, et un dossier décrit des
  fragilités du fork.
- Un dossier qui présente une recommandation comme une décision prise.

## Contraintes

- **Une release upstream à la fois** (décision du mainteneur, 2026-12-01) : chaque
  préparation porte sur la première release non intégrée, et sur elle seule, pour garder
  un périmètre contrôlé. Dans ce document, « lot » désigne donc une seule release. Le
  planificateur ne sert plus à regrouper, seulement à produire la fiche de cette release
  (coût, conflits prévus, migrations, maintenance tasks, alertes).

- Poste du mainteneur, WSL2, cron déjà en service (triage Sentry quotidien dans
  `~/.claude/scheduler/`, modèle à suivre : lanceur shell, fichier de consigne, journaux
  avec rotation, répertoire d'état).
- La configuration git du dépôt de travail porte l'identité « Claude Sentry Triage » :
  la préparation ne doit ni en hériter ni la modifier.
- La base de test `tps_test` est codée en dur dans `config/database.yml`. Deux lancements
  de specs simultanés sur cette base se corrompent (constaté le 2026-11-25).
- Un worktree ou un clone a besoin de `.env` et de `node_modules` pour les specs système.
- Les invariants du skill `upstream-integration` s'appliquent tels quels (base = dernier
  tag PF, aucun `--theirs`/`--ours` global, FranceConnect ⇒ OmniAuth, décision explicite
  par maintenance task).

## Approches envisagées

- **A. Session nocturne reprise le matin.** Le plus proche de « arriver avec une
  session », mais tout repose sur le contexte d'une longue session. Un lot qui attend
  trois jours ou une session mal terminée donne une reprise sur du périmé.
- **B. Dossier écrit + session neuve le matin (retenue).** La préparation produit un dossier
  autonome et une branche de préparation testée par la CI ; le matin, une commande ouvre une session qui lit le
  dossier. Le dossier reste valable tant que `devpf` n'a pas bougé et se relit sans Claude.
  L'identifiant de la session de préparation figure dans le dossier à titre d'information
  (commande pour la rouvrir dans le clone) ; la commande du matin ne s'en sert pas.
- **C. Session laissée ouverte qui se réveille chaque jour.** Rien à installer, mais elle
  meurt avec le terminal et son contexte grossit de jour en jour.

Choix du mainteneur : B. Niveau de préparation choisi : « dossier d'arbitrage » (ni simple
fiche, ni PR en brouillon). Lieu choisi : son poste.

## Conception

### Vue d'ensemble

```
cron (tôt le matin, avec rattrapage)
  └─ lanceur shell ── décide SANS Claude s'il y a quelque chose à faire
       └─ session Claude sans interface, dans le clone de préparation
            ├─ branche catchup/<release>
            └─ dossier d'arbitrage (hors git)

le matin : commande /bump-matin dans le dépôt de travail
  └─ lit le dossier, pose les arbitrages, rapatrie la branche, poursuit le skill
```

### 1. Clone de préparation

Un clone dédié, distinct du dépôt de travail et de ses worktrees
(`~/Rubymine/mes-demarches-catchup`).

- Remotes `origin` (govpf) et `upstream`. L'envoi vers `upstream` est neutralisé. L'envoi
  vers `origin` est limité par un crochet `pre-push` du clone, qui refuse toute référence
  autre que `catchup/*`.
- Identité git propre au clone (« Claude Préparation upstream »), posée dans sa
  configuration locale.
- Base de test dédiée (par exemple `tps_test_catchup`), sans modifier `database.yml`.
- `.env` lié depuis le dépôt de travail ; `node_modules` installés dans le clone, puisque
  `package.json` change d'un lot à l'autre.
- `gh` est authentifié, pour lire les résultats et les journaux de la CI.
- **Verrous renforcés, si c'est simple à poser** (décision du mainteneur) : règles de
  refus sur la création, le merge et le commentaire de PR ou d'issue, et session démarrée
  sans les connecteurs du compte (Sentry, Gmail, etc.).

Ces verrous sont une défense contre l'erreur ordinaire, pas une isolation : la session
tourne sous le compte du mainteneur, dont les identifiants git sont enregistrés sur le
poste. Le mainteneur l'accepte : si un verrou renforcé s'avère compliqué à mettre en
place, on s'en passe, et l'ouverture d'une PR ou l'ajout de commits par la session
de préparation resterait un incident tolérable, pas un échec du projet. Pas d'utilisateur Unix
dédié.

### 2. Lanceur

Script shell dans `~/.claude/scheduler/`, sur le modèle du triage Sentry, appelé par cron
à 7 h (heure du poste), tous les jours, puis toutes les heures jusqu'à 11 h en rattrapage.
Le poste est un portable, éteint la nuit : la préparation tourne donc en début de matinée,
pendant que le mainteneur peut déjà travailler sur autre chose.

Une VM dédiée est prévue plus tard. Rien ne doit donc dépendre du poste au-delà de ce que
la procédure de mise en place du clone installe : chemins paramétrables dans le lanceur,
pas de référence en dur au dépôt de travail en dehors du lien vers `.env`.

Il décide en shell, sans appeler Claude :

0. Vérifier que les outils sont joignables (cron ne fournit que `/usr/bin:/bin` ; les
   dossiers de ruby, bundle, bun, node sont relevés à l'installation dans `CATCHUP_PATH`).
1. Verrou tenu par le noyau (`flock`) : si une préparation tourne déjà, sortir. Il est libéré
   à la mort du processus, donc jamais orphelin.
2. Mettre à jour les références du clone (`fetch` d'`origin` et d'`upstream`, avec les tags),
   **sans toucher à son arbre de travail**. L'arbre n'est remis au propre qu'après la
   décision, et seulement pour préparer : tant que la décision est « sortir », rien n'est
   modifié dans le clone. Si l'état ne peut pas être lu, le lanceur s'arrête.
3. Calculer le prochain lot avec le planificateur (`--pf-ref origin/devpf`, sortie JSON).
   S'il n'y a plus de release à intégrer, sortir.
4. Lire l'état (`~/.claude/scheduler/state/upstream-catchup/etat.json`) :
   - le lot est **pris en charge** (la commande du matin a commencé les arbitrages, ou la
     branche est rapatriée et la PR pas encore mergée) → sortir, sans toucher au clone ;
   - un dossier `pret` ou `partiel` existe pour ce lot et reste valable → **en attente** :
     sortir. Un dossier partiel attend le mainteneur, il n'est pas poursuivi seul ;
   - un dossier existe mais il est **périmé** → le refaire ;
   - pas de dossier pour ce lot (le précédent a été mergé, ou premier lancement) → le
     préparer ;
   - deux tentatives ont déjà échoué pour ce lot sur ce commit de `devpf`, ou une
     tentative a déjà eu lieu aujourd'hui → sortir.

   **Périmé** ne veut pas dire « `devpf` a avancé » : `devpf` bouge plusieurs fois par
   jour. Un dossier n'est périmé que si les commits arrivés dans `devpf` depuis sa
   préparation touchent un fichier que le lot upstream modifie aussi (intersection de deux
   listes de fichiers, calculée en shell). Sinon il reste valable, et la commande du matin
   se contente de fusionner `devpf` dans la branche de préparation.
5. Lancer la session Claude dans le clone, avec un identifiant de session choisi par le
   lanceur et consigné dans l'état, et une durée maximale.
6. Écrire l'état final : `pret`, `partiel` ou `echec`, avec le chemin du dossier et du
   journal.

États d'un lot dans `etat.json` : `preparation` (une session tourne, ou a été interrompue),
`pret`, `partiel`, `echec` (posés par le lanceur), puis `en_cours` et `rapatrie` (posés par la
commande du matin). L'état disparaît de lui-même
quand le planificateur ne propose plus ce lot, c'est-à-dire quand il est dans `devpf`.

Le « lot suivant seulement après merge du précédent » ne demande aucune logique à part :
le planificateur part de ce qui est dans `origin/devpf`.

### 3. Consigne de la session de préparation

Fichier versionné avec le skill (`.claude/skills/upstream-integration/`), pour qu'il
évolue avec lui. La session suit le skill jusqu'à l'audit, sans ses points d'arrêt,
remplacés par une écriture dans le dossier :

1. Fiche du lot (planificateur, notes de release, volumétrie, zones critiques,
   migrations, maintenance tasks).
2. Branche `catchup/<release>` depuis `origin/devpf`, puis `git merge` du tag.
3. Chaque conflit est classé :
   - **mécanique** (lockfiles régénérés par les outils, ajouts des deux côtés) : résolu ;
   - **technique** (une seule bonne réponse, par exemple garder la structure PF et y
     reporter le delta upstream) : résolu, avec la justification ;
   - **arbitrage** (choix produit ou PF) : la recommandation est appliquée
     **provisoirement** pour que l'arbre soit cohérent et testable, et l'item est listé
     comme décision à prendre, avec l'alternative et la façon de l'inverser.
4. Fusions sans conflit : pour chaque fichier modifié des deux côtés, relire le delta
   upstream ; chercher les usages PF de tout symbole, colonne ou méthode qu'upstream
   renomme, supprime ou met en `ignored_columns`.
5. Avant de préférer upstream sur une ligne PF non taguée : vérifier qui l'a écrite et ce
   que porte `upstream/main` (une ligne PF peut être le backport d'un correctif upstream
   postérieur au lot).
6. Maintenance tasks : proposition d'issue A, B ou C pour chacune, et croisement avec les
   migrations.
7. Régénération des lockfiles et du schéma GraphQL, linters sur les fichiers modifiés, et
   un contrôle local court : les specs des fichiers résolus ou adaptés, quelques minutes
   au plus. Le poste est environ quatre fois plus lent que la CI ; ce contrôle sert
   seulement à ne pas envoyer un arbre manifestement cassé.
8. Commit du merge sur la branche de préparation, puis un commit séparé par adaptation PF
   qui dépasse la résolution d'un conflit.
9. **CI GitHub** : envoi de la branche `catchup/<release>`, ce qui déclenche la
   CI complète (voir « Déclenchement de la CI »). La session attend le verdict et analyse
   chaque échec : lié au lot (corrigé si la cause est technique, sinon versé aux décisions
   à prendre), ou instabilité connue (job relancé une fois). Un correctif donne un nouveau
   commit et un nouvel envoi, deux tours au plus.
10. Écriture du dossier.

Interdits rappelés dans la consigne, en plus des verrous : pousser ailleurs que sur
`catchup/*`, ouvrir ou commenter une PR, toucher au dépôt de travail, lancer la suite
complète en local, modifier la mémoire du projet.

### Déclenchement de la CI

`ci.yml` ne se déclenche aujourd'hui que sur une PR vers `devpf` ou sur un push vers les
branches d'intégration et `hotfix/*`. On ajoute `catchup/**` à la liste des branches dont
le push lance la CI. Aucune PR n'est ouverte pendant la préparation.

La CI teste l'arbre avec les recommandations provisoires. Si le mainteneur inverse un
arbitrage le matin, ce verdict ne vaut plus pour la partie concernée : la CI de la vraie
PR fait foi.

La branche `catchup/*` est publique (arbitrages provisoires, identité de préparation).
La commande du matin la supprime du dépôt distant une fois la PR définitive ouverte.

Si le lot est trop lourd pour le temps imparti, la session s'arrête proprement et rend un
dossier **partiel** qui dit ce qui est fait et ce qui reste. Pour qu'une coupure pendant
l'attente de la CI ne fasse pas perdre le travail, le dossier est écrit une première fois,
complet et marqué partiel, juste avant l'envoi en CI, puis réécrit à la fin.

### 4. Dossier d'arbitrage

Un fichier Markdown par lot, hors git, dans `~/.claude/scheduler/state/upstream-catchup/`.
Il doit se lire seul. Contenu, dans cet ordre :

1. En-tête : lot, releases, commit de `devpf`, branche, date, état (prêt / partiel),
   identifiant de la session de préparation.
2. **Décisions à prendre**, la plus engageante d'abord. Pour chacune : la question, la
   recommandation et pourquoi, l'alternative, ce qui a été appliqué provisoirement.
3. Ce qui a été trouvé hors conflits (casses silencieuses) et ce qui a été fait.
4. Conflits résolus, par catégorie, avec la justification des résolutions techniques.
5. Maintenance tasks et migrations.
6. Vérifications : résultat de la CI GitHub (lien, jobs, analyse de chaque échec),
   contrôle local, linters, ce qui n'a pas été lancé.
7. À vérifier par le mainteneur : prérequis en production, points de recette.
8. Brouillon du texte de PR.

### 5. Commande du matin

Commande de projet `/bump-matin`, lancée dans le dépôt de travail.

- Lit l'état et dit en une phrase où on en est : rien à faire, dossier prêt, dossier
  partiel, dossier périmé, échec de la préparation (avec le journal).
- Dossier prêt : présente les décisions à prendre et les pose une à une. Applique les
  réponses dans le clone, relance les specs concernées.
- Passe le lot à `en_cours` avant toute écriture dans le clone et avant la première
  question : le lanceur ne touche plus au clone.
- Si une préparation est en train de tourner (verrou tenu), le dit et s'arrête.
- Dossier périmé : le dit, et propose soit d'attendre la préparation du lendemain, soit de le traiter
  tout de suite en fusionnant `devpf` dans la branche de préparation.
- Rapatrie ensuite le résultat par un `fetch` depuis le clone, sous son nom définitif
  `feature/bump-<release>`, **dans un worktree dédié** : les fichiers en cours du dépôt de
  travail ne sont jamais modifiés. Le rapatriement refuse une branche préparée qui ne contient
  pas le `devpf` du moment (sinon le commit de merge annulerait en silence les commits arrivés
  entre-temps). Le lot passe à `rapatrie` ; tout correctif se fait ensuite dans ce worktree,
  le clone ne sert plus pour ce lot.
- **Historique publié** : la branche définitive ne garde pas les tâtonnements de la préparation.
  Elle porte si possible un seul commit de merge, dont l'arbre est celui obtenu après
  arbitrages ; les adaptations PF sont listées dans le texte de la PR. Des commits
  supplémentaires après le passage de la CI de la PR sont admis, sans contrainte. Le commit
  de merge est refait dans le dépôt de travail, sous son identité git : l'identité de
  préparation n'apparaît pas dans l'historique public.
- Reprend le skill `upstream-integration` à l'étape du rapport d'audit : validation,
  push, PR, toujours avec les accords explicites du mainteneur.

### 6. Erreurs et journaux

- Journaux dans `~/.claude/scheduler/logs/`, avec la même rotation que le triage Sentry.
- Tout échec (fetch, planificateur, session interrompue, durée dépassée) laisse l'état
  `echec` avec le chemin du journal. La commande du matin le signale.
- Une préparation interrompue ne laisse pas le clone inutilisable : le lanceur repart
  toujours d'un arbre propre, remis sur `origin/devpf`.

## Décisions prises par le rédacteur (à vérifier en relisant)

- Clone séparé plutôt que worktree, pour pouvoir limiter l'envoi et isoler l'identité.
- Les recommandations d'arbitrage sont appliquées provisoirement, pour pouvoir lancer les
  specs. Elles restent présentées comme des questions ouvertes.
- La session de préparation tourne sans demande d'autorisation interactive, comme le
  triage Sentry, et sur le modèle le plus capable disponible.
- Rattrapage horaire jusqu'à 11 h après le créneau de 7 h, une session Claude par jour
  au plus.
- Le dossier vit dans `~/.claude/scheduler/state/`, jamais dans le dépôt.
- La branche définitive est rapatriée par `fetch` depuis le clone, et c'est le dépôt de
  travail qui la pousse et ouvre la PR.
- Préfixe `catchup/` pour les branches de préparation (confirmé par le mainteneur).
- Pas de notification.

## Laissé au constructeur

- Le détail du lanceur (verrou, durée maximale, format exact de `etat.json`).
- La façon de pointer Rails sur la base de test dédiée sans toucher `database.yml`.
- Le crochet `pre-push` et la forme exacte des règles de refus.
- La durée d'attente maximale de la CI, et ce que la session écrit si elle n'a pas de
  verdict à temps (dossier `partiel`, avec le lien du run).
- Le découpage de la consigne de préparation entre fichier propre et renvois au skill existant.
- Les tests du lanceur (cas : rien à faire, en attente, périmé, échec déjà survenu).
- La mise en place initiale du clone, à documenter comme une procédure rejouable.
