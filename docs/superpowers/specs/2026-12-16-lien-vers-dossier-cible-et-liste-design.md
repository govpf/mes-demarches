# Champ « Lien vers un autre dossier » : démarches cibles, liste de choix et auto-référence

**Date :** 2026-12-16
**Statut :** conception validée le 2026-12-16, en trois PR
**Upstream :** #12732 (release 2026-04-07-01), #12932 (2026-04-23-01), #13298 (2026-09-08-01)

## 1. Pourquoi

L'usager ne sait pas quel numéro donner : il saisit souvent celui du dossier en cours, ou celui
d'un dossier d'une autre démarche que celle attendue.

Mesure en production (2 530 valeurs, dossiers déposés) :

| Constat | Valeur |
|---|---|
| Auto-références | 275 (11 %), jusqu'à 30 % sur un champ facultatif |
| Auto-références où l'usager avait un dossier déposé dans la démarche la plus citée | 60 % |
| Champs dont une seule démarche reçoit au moins 95 % des citations | 11 sur 15 |
| Dossiers d'un autre compte | 707 (28 %), concentrés sur quelques démarches ; environ 4,5 % ailleurs |

Le dossier d'un autre compte est un usage légitime : un agent établit un procès-verbal ou un
contrôle à partir du dossier d'un usager ; un employé remplit un laissez-passer à partir du permis
d'importation déposé par son responsable.

## 2. Objectifs

- Rendre l'auto-référence impossible.
- Permettre à l'administrateur de désigner la ou les démarches attendues.
- Proposer à l'usager ses propres dossiers, tout en gardant la saisie d'un autre numéro.
- Aider l'administrateur à placer un lien prérempli dans les e-mails de la démarche cible.

**Hors périmètre :** dossiers supprimés ou expirés (#12932, lot 18), enrichissement de l'affichage
et liste filtrable de #13298 (lot 42), correction des valeurs déjà enregistrées.

**Ce qui serait un échec :** bloquer un agent ou un employé qui cite le dossier d'un autre, ou
montrer à quelqu'un la liste des dossiers d'une autre personne.

## 3. Approches

| Approche | Compromis | Décision |
|---|---|---|
| A. Upstream strict | Peu de conflits, mais refuse tout dossier d'un autre compte dès qu'une cible est définie | Écartée |
| **B. Upstream assoupli** | Couvre les usages mesurés ; petit écart marqué `# pf:` | **Retenue** |
| C. Contrôles sans liste | Rapide, mais l'usager doit encore retrouver son numéro | Écartée |

## 4. PR 1 : refuser l'auto-référence

- Dans `Champs::DossierLinkChamp`, erreur si la valeur désigne le dossier du champ. Elle s'applique
  aux champs usager, aux annotations privées et aux blocs répétables, sans paramétrage.
- Message : « Ce numéro est celui du dossier que vous êtes en train de remplir. Indiquez le numéro
  d'un autre dossier. »
- Le résumé du dossier ne s'affiche pas sous le champ dans ce cas.
- **Existant :** un dossier déposé qui se cite lui-même n'est pas modifié, et l'usager peut déposer
  d'autres modifications sans corriger ce numéro. L'erreur n'apparaît que s'il modifie le lien.

## 5. PR 2 : cibles, liste et autre numéro

### 5.1 Côté administrateur

- Mêmes options qu'upstream, pour éviter toute migration : `procedures_limit` (« Limiter à certaines
  démarches ») et `dossier_link_procedure_ids` (une ou plusieurs démarches).
- Choix parmi les démarches de l'administrateur. Les démarches déjà choisies restent dans la liste
  même s'il ne les administre pas, pour ne pas les perdre à l'enregistrement.
- Liste à plat (« N° 1234 - libellé ») : notre `MultiComboBox` ne gère pas les sections avant le lot 5.
- Option activée sans démarche choisie : aucune restriction, comme upstream.
- Les changements apparaissent dans le comparatif des révisions (reprise de #12732).
- Le texte d'upstream « Seuls les dossiers déposés par l'usager lui-même seront proposés » est
  complété : « Il pourra aussi saisir le numéro d'un dossier déposé par une autre personne. »

### 5.2 Côté usager

```
Dossier de demande de subvention *
[ N° 412345 - déposé le 12/10/2026 - accepté            v ]
  N° 412345 - déposé le 12/10/2026 - accepté
  N° 398112 - déposé le 03/03/2026 - en instruction
  Autre numéro de dossier...

(si « Autre numéro »)  Numéro du dossier : [__________]
```

- `<select>` natif, groupé par démarche s'il y a plusieurs cibles, du plus récent au plus ancien.
- Contenu : dossiers déposés et visibles **de la personne qui saisit**, sauf le dossier en cours.
- La liste n'apparaît que si cette personne est le titulaire du dossier. Un invité garde la saisie
  libre.
- Aucun dossier à proposer : saisie libre, avec « Vous n'avez pas de dossier déposé dans la démarche
  « X ». Saisissez le numéro communiqué par la personne qui l'a déposé. » et un lien vers la
  démarche si elle est publiée.
- « Autre numéro » reprend le mécanisme `value_other` des listes déroulantes.
- Aucune présélection, même avec un seul dossier.
- Annotations privées : saisie libre, sans liste.

### 5.3 Contrôles quand une cible est définie

| Dossier saisi | Résultat |
|---|---|
| Dossier en cours | Erreur (PR 1) |
| Inexistant | Erreur actuelle |
| D'une autre démarche | Erreur : « Ce dossier ne correspond pas à la démarche attendue : « X ». » |
| Brouillon | Erreur : « Ce dossier n'a pas encore été déposé. » |
| De la cible, même compte | Accepté, résumé affiché |
| De la cible, autre compte | Accepté, résumé affiché, plus une information neutre : « Ce dossier a été déposé depuis un autre compte que le vôtre. » |

- L'information neutre remplace l'avertissement évoqué au départ : pour un agent ou un employé, c'est
  le cas normal. Elle évite aussi une option de plus. Elle n'apparaît pas sur les annotations privées.
- La validation ne dépend jamais du compte. Elle fonctionne donc aussi au préremplissage, quand le
  dossier n'a pas encore de titulaire.
- En cas d'erreur, aucun résumé n'est affiché.
- Sans cible définie : comportement actuel, plus la PR 1.

## 6. PR 3 : lien prérempli pour les e-mails

Bouton spécifique PF, indépendant de la PR 2. Le préremplissage par l'adresse et la balise d'e-mail
viennent d'upstream et ne sont pas modifiés.

- Dans l'éditeur du champ, bouton « Copier le lien prérempli », avec l'aide « À coller dans l'e-mail
  d'acceptation de la démarche cible ».
- Lien : `/commencer/<chemin>?champ_<id>=--numéro du dossier--`. Le remplacement de la balise et le
  préremplissage du champ ont été vérifiés par un essai.
- Affiché seulement si la démarche est publiée avec ce champ, hors annotation et bloc répétable.
- À vérifier pendant la réalisation : le collage dans l'éditeur d'e-mail conserve la balise.

## 7. Limite connue

Une campagne annuelle clonée garde les cibles de l'année précédente. L'administrateur doit les
mettre à jour ; l'erreur nomme la démarche attendue pour que l'écart se voie vite.

## 8. Tests

- **Modèle :** chaque ligne du tableau 5.3, dont « autre compte dans la cible = valide ». Cette spec
  signalera l'arrivée de la règle stricte d'upstream aux lots 13 et 42.
- **Préremplissage :** lien ouvert sans être connecté (dossier sans titulaire), numéro conservé.
- **Composant :** titulaire, invité, annotation, aucun dossier, plusieurs cibles.
- **Système :** choix dans la liste ; « Autre numéro » puis saisie ; auto-référence refusée.
- **Éditeur :** activation, choix des cibles, comparatif des révisions.

## 9. Intégration upstream

Le code est repris d'upstream, modifié en place et marqué `# pf:` aux endroits qui divergent :
auto-référence, absence de contrôle du compte, liste liée à la personne qui saisit, « Autre numéro »,
démarches déjà choisies conservées. Aux lots 13, 18 et 42, ces cinq points sont à préserver, ainsi que
le bouton de la PR 3 dans l'éditeur de champ (vue convertie en ERB par upstream).
