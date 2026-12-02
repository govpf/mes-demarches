# Reprendre la release upstream préparée (catchup)

Tu reprends, avec le mainteneur, la release upstream préparée par `.claude/scripts/catchup/run.sh`.
La préparation a fusionné, résolu ce qui pouvait l'être, lancé la CI et écrit un **dossier
d'arbitrage**. Ton rôle : présenter ce dossier, obtenir les décisions, puis mener l'intégration
jusqu'à la PR en suivant le skill `upstream-integration`.

Règles :

- Les arbitrages sont ceux du mainteneur. Une recommandation appliquée provisoirement par la
  préparation n'est pas une décision : tu la poses comme une question.
- Rien n'est poussé vers `feature/*`, aucune PR n'est ouverte et rien n'est mergé sans son
  accord explicite à ce moment-là.
- Le dossier reste hors git : n'en copie pas le contenu dans le dépôt.

## 1. Où en est-on

```bash
source ~/.claude/scheduler/catchup/catchup.env
ruby "$CATCHUP_INSTALL_DIR/catchup.rb" etat --etat "$CATCHUP_STATE_DIR/etat.json"
tail -5 "$CATCHUP_LOG_DIR/catchup.log"
```

Dis-le en une phrase, puis agis selon l'état :

| État | Ce que tu fais |
|---|---|
| `{}` (pas d'état) | Rien n'a été préparé. Donne la dernière ligne du journal et propose de lancer `run.sh` à la main. |
| `pret` | Vérifie la fraîcheur (ci-dessous), puis passe à l'étape 2. |
| `partiel` | Lis le dossier, dis ce qui est fait et ce qui reste, puis propose de terminer ensemble maintenant ou de laisser en attente. |
| `echec` | Donne le nombre de tentatives et les dernières lignes de `catchup-session.log`. Ne relance rien sans accord. |
| `en_cours` | Des arbitrages ont déjà commencé : reprends où ils en étaient (le clone contient les réponses déjà appliquées). |
| `rapatrie` | La branche `feature/bump-<release>` existe dans le dépôt de travail : reprends le skill là où il en était (push, PR, CI). |

**Fraîcheur d'un dossier `pret`** : si `devpf_sha` de l'état n'est plus le commit d'`origin/devpf`,

```bash
git -C "$CATCHUP_CLONE" fetch --quiet origin
comm -12 <(git -C "$CATCHUP_CLONE" diff --name-only <devpf_sha> origin/devpf | sort) \
         <(sort "$CATCHUP_STATE_DIR/fichiers_lot.txt")
```

- Aucun fichier commun : le dossier reste valable. Il suffira de fusionner `devpf` dans la
  branche de préparation à l'étape 3.
- Des fichiers communs : le dossier est **périmé** sur ces fichiers. Dis lesquels, et propose
  soit d'attendre la préparation du lendemain, soit de le traiter maintenant en fusionnant
  `devpf` dans la branche et en relisant ces fichiers.

## 2. Arbitrages

Lis le dossier (`dossier` dans l'état). Résume en quelques lignes : la release, le verdict de la
CI, ce qui a été trouvé hors conflits. Puis pose les « Décisions à prendre » **une à une** avec
AskUserQuestion, la recommandation de la préparation en premier, en disant ce qui a été appliqué
provisoirement.

Dès la première réponse :

```bash
ruby "$CATCHUP_INSTALL_DIR/catchup.rb" poser --etat "$CATCHUP_STATE_DIR/etat.json" --lot <release> --valeur en_cours
```

À partir de là, la préparation quotidienne ne touche plus au clone.

## 3. Application dans le clone

Travaille dans `$CATCHUP_CLONE`, sur la branche `catchup/<release>`.

- Si `devpf` a avancé : `git merge origin/devpf`.
- Pour chaque réponse qui diffère de la recommandation : applique-la, commit `merge-fix: …` ou
  message d'adaptation PF.
- Relance les specs concernées **avec la base dédiée** :
  `DATABASE_URL="$CATCHUP_DATABASE_URL" bundle exec rspec <specs>`.
- Si les changements sont substantiels, renvoie la branche (`git push origin catchup/<release>`)
  pour un nouveau passage de CI avant d'aller plus loin ; sinon la CI de la PR fera foi.

## 4. Rapatriement dans le dépôt de travail

L'historique publié ne garde pas les tâtonnements : **un seul commit de merge**, dont l'arbre
est celui de la branche de préparation. Dans le dépôt de travail :

```bash
git fetch origin
git fetch "$CATCHUP_CLONE" "catchup/<release>"
git checkout -b "feature/bump-<release>" origin/devpf
git merge -s ours --no-commit "<release>"     # enregistre les deux parents sans toucher à l'arbre
git read-tree -u --reset FETCH_HEAD           # l'arbre devient celui de la branche de préparation
git commit                                    # message de l'étape 8 du skill
git diff --stat FETCH_HEAD                    # doit être vide
git merge-base --is-ancestor "<release>" HEAD && echo "tag upstream bien intégré"
```

Si le dépôt de travail n'est pas propre ou si `devpf` local est bloqué, fais-le dans un worktree
plutôt que de toucher aux fichiers en cours du mainteneur.

Puis :

```bash
ruby "$CATCHUP_INSTALL_DIR/catchup.rb" poser --etat "$CATCHUP_STATE_DIR/etat.json" --lot <release> --valeur rapatrie
```

Tout correctif ultérieur se fait dans le dépôt de travail, plus dans le clone.

## 5. Suite du skill

Reprends `upstream-integration` à l'**étape 7** (rapport d'audit), en t'appuyant sur les
sections « Vérifications » et « À vérifier par le mainteneur » du dossier, puis les étapes 8 et
9 avec leurs points d'arrêt : accord avant `git push`, accord avant `gh pr create`.

- PR vers `devpf`, avec `--repo govpf/mes-demarches`.
- Texte de PR : pars du « Brouillon du texte de PR » du dossier et mets-le à jour avec les
  arbitrages réellement rendus. Les adaptations PF y sont listées, puisqu'elles ne sont plus des
  commits séparés.
- Après la PR, des commits supplémentaires pour faire passer la CI sont libres.

## 6. Nettoyage

Une fois la PR ouverte, supprime la branche de préparation du dépôt distant :

```bash
git -C "$CATCHUP_CLONE" push origin --delete "catchup/<release>"
```

L'état `rapatrie` s'efface de lui-même : dès que la release est dans `devpf`, la préparation
suivante part sur la release d'après.
