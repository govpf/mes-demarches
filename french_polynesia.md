This journal lists modifications built on top of demarches-simplifiees.

# champs specifiques à la Polynésie française

| Champ                    | Label                                                                                                                                                                 |
|--------------------------|-----------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| Numero DN                | A way to enter a DN number composed of two fields : a number and date of birth                                                                                        |
| commune de Polynésie     | dropdown list of french Polynesia cities with island & archipel                                                                                                       |
| code postal de Polynésie | dropdown list of french postal codes                                                                                                                                  |
| nationalites             | dropdown list of nationalities                                                                                                                                        |
| te_fenua                 | map of polynesia using OpenLayer as a foundation                                                                                                                      |
| Visa                     | Checkbox accessible to predefined list of people. When checked, Visa records who checked the visa and disable all fields above in the current level 1 header section. |
|                          | Admin may set min,max limits                                                                                                                                          |

# Différences fonctionnelles avec démarches simplifiées

| date      | titre                               | description                                                                                                                                                                                   |
|-----------|-------------------------------------|-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| -         | Siret vs Numero TAHITI              | Le numéro TAHITI est l'équivalent français du numéro Siren. Pour l'instant le numéro Tahiti est considéré comme un numéro Siret et tooute l'interface est changées en conséquence.            |
| -         | Lien dans les commentaires          | Les liens envoyés par les instructeurs dans les commentaires sont directement clicables                                                                                                       |
| -         | Integer, Decimal, Date              | L'administrateur a la possibilité de définir des valeurs minimales et maximales pour les champs Integer, Decimal et Date.                                                                     |
| -         | Description des champs              | La description des champ peut contenir des sous-listes à des listes                                                                                                                           |
| -         | Description des champs              | La description d'un champ peut contenir les balises des balises <img>, <a>, <font>, <ol>, <ul>,<b>,<u>,<i> pour insérer des images, liens, listes, et formater le texte                       |
| -         | Connexion usager                    | L'usager peut se connecter via Google, Microsoft ou Tatou. C'est une généralisation de la connexion France Connect.                                                                           |
| -         | Complexité du mot de passe          | Les trois roles ont un niveau de complexite pour le mot de passe: Usager => 2, Instructeur => 3, Administrateur => 4                                                                          |
| -         | Connexion Microsoft                 | Les agents de l'administration de la Polynésie etant sous Office, la connexion via Microsoft est autorisée pour les comptes instructeur et administrateur                                     |
| -         | GraphQL Assigner Instructeur        | Il est possible d'assigner un dossier à un instructeur                                                                                                                                        |
| -         | GraphQL Modifier annotation         | Il est possible de modifier une liste déroulante, l'email ou un téléphone                                                                                                                     |
| -         | GraphQL Ajouter piece justificative | Il est possible d'ajouter une piece justificative à un champ                                                                                                                                  |
| -         | Mails images                        | Il est possible d'insérer des liens <img> et <a> dans les mails officiels d'une démarche                                                                                                      |
| -         | SendInBlue                          | La suppression des mails plus vieux que 6 mois est différente (à creuser)                                                                                                                     |
| -         | Publication d'une démarche          | Un mail est toujours envoyé à l'équipe lors de la publication d'une démarche (supprimé dans DS)                                                                                               |
| -         | Normalisation Nom/Prénom            | Le NOM et le PRENOM demandé au début du formulaire sont normalisés.                                                                                                                           |
| -         | Affichage des blocs répétitifs      | Les blocs s'affichent sous forme de tableau                                                                                                                                                   |
| -         | Attestation : PJ                    | Dans les attestations, les PJ s'affichent comme des liens par défaut et une icone est affiché pour les images                                                                                 |
| 11/4/2024 | Description des champs              | La fonte est légèrement plus grande pour être lisible sur téléphone                                                                                                                           | 
| 11/4/2024 | Télécharger le PDF                  | Le lien en bas du formulaire permettant de télécharger le PDF est moins visible car les usagers ont tendance à l'utiliser même quand ils remplissent le formulaire en ligne                   |
| 23/5/2024 | EQUIPE_EMAIL                        | Mail not removed as it is used to communicate on published procedures                                                                                                                         |
| 23/5/2024 | Connecté via                        | Le mail de l'usager en haut à droite affiche quel fournisseur d'identité a servi à connecter l'usager                                                                                         |
| 24/7/2024 | Navigation contextuelle personas    | Les utilisateurs ayant plusieurs rôles peuvent naviguer entre leurs personas en restant dans le contexte actuel (même dossier/démarche) lorsque c'est possible                                  |

# Commentaires techniques dans le code (# pf)

Cette section documente les modifications techniques spécifiques à la Polynésie française identifiées dans le code par des commentaires `# pf`.

## Modèles et structures de données

### Modèle Champ (`app/models/champ.rb:79`)
- Délégation des méthodes spécifiques PF (accredited_user_list, visa?, table_id) vers type_de_champ

### Modèle GeoArea (`app/models/geo_area.rb`)
- **Ligne 214, 219** : Champs `commune_associee` et `ile` spécifiques à la Polynésie française

### Modèle User (`app/models/user.rb:238`)
- Gestion du France Connect quand l'utilisateur s'est connecté avec un mot de passe régulier

## Contrôleurs

### CommencerController (`app/controllers/users/commencer_controller.rb:40`)
- Gestion de la redirection après connexion sociale (Google, France Connect, etc.)

### ApplicationController (`app/controllers/application_controller.rb:11`)
- **Ligne 10-11** : Include du concern ContextualNavigationConcern pour la navigation contextuelle entre personas

### ContextualNavigationConcern (`app/controllers/concerns/contextual_navigation_concern.rb`)
- **Nouveau fichier** : Logique principale de la navigation contextuelle entre personas
- Méthodes de détection du contexte actuel (dossier/procédure)  
- Vérification des permissions avant redirection contextuelle
- Feature flag utilisateur via Flipper

### PieceJustificativeController (`app/controllers/champs/piece_justificative_controller.rb`)
- **Ligne 5** : Redirection des anciens liens PF (paramètre h) vers les nouvelles routes
- **Ligne 77** : Migration prévue après le 01/09/2025 pour l'accès par dossier_id uniquement

## GraphQL

### MutationType (`app/graphql/types/mutation_type.rb:19`)
- Section dédiée aux mutations spécifiques PF

## Helpers

### ContextualNavigationHelper (`app/helpers/contextual_navigation_helper.rb`)
- **Nouveau fichier** : Helper pour la navigation contextuelle entre personas
- Méthode `contextual_or_default_path_for_profile` avec fallback sur le comportement standard

## Vues

### AccountDropdownComponent (`app/components/account_dropdown_component.rb` + `app/components/account_dropdown_component/account_dropdown_component.html.haml`)
- **Liens de bascule usager / instructeur / administrateur** : modifications minimales pour utiliser la navigation contextuelle
- Utilisation de `contextual_or_default_path_for_profile` au lieu des chemins fixes
- Commentaires `# pf:` pour identifier les modifications spécifiques PF

### Types GeoArea
- **ParcelleCadastraleType** : Champs `commune_associee` et `ile` pour la Polynésie française
- **SelectionUtilisateurType** : Champs géographiques spécifiques PF

## Configuration

### Routes (`config/routes.rb:279`)
- Configuration des routes pour le référentiel configurable (table row selector)

### Application (`config/application.rb:46`)
- Configuration de la sanitisation HTML pour autoriser les balises `<a>`, `<font>` et `<table>`

### Flipper (`config/initializers/flipper.rb:40`)
- **Ligne 39-40** : Ajout du feature flag `:contextual_persona_navigation` pour la navigation contextuelle

## Types de champ

### PieceJustificativeTypeDeChamp (`app/models/types_de_champ/piece_justificative_type_de_champ.rb:10`)
- Autorisation de référencement des PJ dans les templates

### SiretTypeDeChamp (`app/models/types_de_champ/siret_type_de_champ.rb:4`)
- Les champs commune, code postal, département, région ne sont pas remplis pour les Numéros Tahiti

### SiretChamp — numéro Tahiti ou SIRET, value object `IdentifiantEntreprise` (depuis bump 2025-11-03-03, chantier terminologie 2026-08)

Le champ SIRET suit la machine à états générique `ChampExternalDataConcern`
(upstream) avec des adaptations PF pour gérer les numéros Tahiti en plus du
SIRET français.

**Source unique de la règle** (`app/models/identifiant_entreprise.rb`)
`IdentifiantEntreprise` est le value object qui décide « Tahiti ou SIRET ? ».
Avant lui, la règle était réimplémentée dans sept fichiers avec quatorze
comparaisons de longueur divergentes. Tout site qui doit connaître la nature
d'un identifiant (validation, dispatch d'adapter, choix d'annuaire, jobs
d'enrichissement…) passe par `IdentifiantEntreprise.parse(valeur)` :
`tahiti_partiel?`/`tahiti_complet?`/`tahiti?`, `siret?` (avec clé de Luhn),
`valide?`, `erreur`, `source`, `adapter_klass`, `i18n_key`, `format_lisible`,
`annuaire_url`.

**Formats acceptés** :
- 14 chars : SIRET français (API Entreprise, flux upstream standard)
- 9 chars : numéro Tahiti complet (ex. `G33972001`) via API ISPF `i-taiete`
- 6-8 chars : numéro Tahiti partiel → résolution ambiguë (voir état `multiple_found`)

**État AASM `multiple_found`** (`app/models/concerns/champ_external_data_concern.rb`)
Nouveau transition `fetching → multiple_found` spécifique PF, déclenchée quand un
numéro Tahiti 6-8 chars correspond à **plusieurs établissements**. Les candidats sont
stockés dans la colonne `data` (`{ multiple_found: [...] }`) et affichés via
`EditableChamp::EtablissementsListComponent`. Le clic sur un établissement remplit
l'input avec le numéro 9 chars complet, ce qui déclenche un nouveau cycle
`reset_external_data! + fetch_later!` → `fetched`.

**Auto-complétion 6 → 9 chars** (`app/models/champs/siret_champ.rb` +
`app/services/api_entreprise_service.rb#create_etablissement_from_pf_candidate`)
Quand un numéro 6-8 chars matche **un seul** établissement, on construit
l'établissement directement à partir du candidat déjà récupéré par
`list_etablissements` — évite un 2e appel ISPF inutile.

**Validateur** (`app/validators/identifiant_entreprise_validator.rb`,
`IdentifiantEntrepriseValidator`)
Renommé depuis l'ancien `app/validators/siret_validator.rb` : ce dernier
portait le même nom de classe que la gem `siret_validator` d'upstream (qui ne
connaît que le format à 14 chars). Un merge qui réintroduit la gem au Gemfile
redéfinirait la constante au boot ; le fichier applicatif serait alors ignoré
et la validation des numéros Tahiti désactivée en silence. Le nom distinct
supprime définitivement la collision. Délègue à `IdentifiantEntreprise#valide?`
/ `#erreur` — plus de comparaison de longueur ad hoc dans le validateur.

**Fichiers clés** :
- `app/models/identifiant_entreprise.rb` — value object, source unique de la règle « Tahiti ou SIRET ? »
- `app/models/champs/siret_champ.rb` — dispatch via `identifiant.tahiti_partiel?` dans `fetch_external_data`
- `app/lib/api_entreprise/pf_api.rb` + `pf_etablissement_adapter.rb` — client API ISPF
- `app/components/editable_champ/etablissements_list_component/` — UI liste + JS de sélection
- `app/components/dsfr/input_status_message_component.rb` — message de statut `multiple_found`

**Terminologie côté interface** (`config/custom_locales/entreprise.{fr,en}.yml`)
Terme canonique : « numéro Tahiti ou SIRET » (Tahiti en capitale initiale,
SIRET en capitales). Les surcharges de libellé vivent dans
`config/custom_locales/`, chargé après `config/locales/**`
(`config/application.rb`) — I18n fait un deep-merge où le dernier chargé
gagne, donc un merge upstream qui réécrit les fichiers de locales passe sans
conflit et notre terminologie gagne quand même. On ne patche plus les
fichiers de locales upstream en place pour cette terminologie ; seules des
clés strictement neuves (sans équivalent amont) restent dans `config/locales`.

Deux gardes dans `spec/i18n/terminologie_entreprise_spec.rb` :
- **clés sensibles** (`activerecord.attributes.siret` et consorts) : vérifie
  que la valeur résolue mentionne bien Tahiti *et* SIRET — protège contre une
  régression du texte de la surcharge et contre un renversement de l'ordre de
  chargement dans `config/application.rb`.
- **anti-orphelin** : vérifie que toute clé présente dans `custom_locales`
  existe encore (non nil) dans `config/locales` — protège contre un
  renommage ou une suppression de la clé d'origine par upstream qui rendrait
  la surcharge silencieusement inopérante.

Les locales *sidecar* de ViewComponent (`mon_component.fr.yml` /
`mon_component.en.yml` à côté du composant) ne sont pas atteintes par
`config/custom_locales/` (répertoire distinct, pas chargé pour elles) : leur
terminologie s'édite directement en place, comme tout autre libellé de
composant.

### DecimalNumberChamp (`app/models/champs/decimal_number_champ.rb:7`)
- Optimisation des messages d'erreur pour éviter les erreurs "trois chiffres" avec des caractères non numériques

## API Enterprise Token (`app/models/api_entreprise_token.rb`)
- **Lignes 11, 19, 24** : Gestion gracieuse de l'absence de token entreprise

## Spécificités techniques des tests

### Affichage des PJ (`spec/models/champ_spec.rb:240,254`)
- Les pièces justificatives s'affichent sous forme de liens

### RepetitionChamp (`spec/models/champs/repetition_champ_spec.rb:25`)
- Version modifiée retournant un SafeBuffer incompatible avec tiptap_node

### Helpers système (`spec/support/system_helpers.rb:23`)
- Attente nécessaire pour l'envoi des mails

### Tests système
- **BrouillonSpec** : Adaptations pour les fonctionnalités et données géographiques PF
- **DropdownSpec** : Attente pour les contrôleurs Stimulus connectés
- **InstructeurDossiersControllerSpec** : Comportements différents de DS principal
- **ProcedureCloningSpec** : Calcul de chemin par défaut différent
- **EPCIChampSpec** : Modification pour les champs EPCI optionnels
- **ComponentSpecs** : Gestion des feature flags et comportements de formatage spécifiques

### Tests navigation contextuelle
- **ContextualNavigationConcernSpec** (`spec/controllers/concerns/contextual_navigation_concern_spec.rb`) : Tests unitaires du concern
- **ContextualPersonaNavigationSpec** (`spec/system/contextual_persona_navigation_spec.rb`) : Tests d'intégration avec feature flag
- Tests de sécurité, fallback et protection contre les régressions de routes upstream

## Référentiel Baserow (`Referentiels::BaserowReferentiel`)

Le référentiel Baserow est spécifique à la Polynésie française. Il s'intègre à l'API Baserow hébergée sur `api-baserow.mes-demarches.gov.pf`.

### Architecture

- **Stockage** : L'ID de table Baserow est stocké dans la colonne `url` au format `baserow://TABLE_ID`
- **Configuration externe** : la table méta Baserow (`API_BASEROW_CONFIG_TABLE`, jointe avec `API_BASEROW_URL` et `API_BASEROW_TOKEN`, lues dans `ReferentielDePolynesie::BaserowAPI`) fournit par table : `Table`, `Token`, `Champ de recherche` et `Champ propriétaire` (DLNUF). Les colonnes `Champs usager` et `Champs instructeur` **ne sont plus lues depuis le 2026-09-17** : les colonnes affichées à l’usager et à l’instructeur (tags, exports, sous-colonnes dans l’éditeur) viennent exclusivement de `TypeDeChamp#referentiel_mapping` (wizard « Configurer le champ »). La maintenance task `T20260917migrateBaserowMetaColumnsToMappingTask` a figé une dernière fois le contenu de `Champs instructeur` dans le mapping des champs qui en dépendaient encore ; les deux colonnes peuvent être supprimées de Baserow.
- **Recherche autocomplete** : Gérée par le contrôleur PF spécifique `data_sources/referentiel_de_polynesie_controller` via `data_sources_rdp_search_path`, **pas** par le flow upstream `DataSources::ReferentielController`

### Divergence avec le flow upstream `AutocompleteConfigurationComponent`

Depuis la release upstream 2025-09-19-01, le flow de configuration d'un référentiel inclut une étape `autocomplete_configuration` qui demande à l'admin de choisir quelle "source de données" (array) utiliser dans la réponse API, et de définir un template d'affichage (`datasource` + `json_template`).

**Problème** : Baserow ne renvoie pas un array mais un objet plat (une seule ligne) lors de la validation. `filter_selectable_datasources` ne trouve aucun array → message d'erreur "Votre source de données ne contient pas de tableau".

**Solution** : Méthode `needs_autocomplete_configuration_step?` (retourne `false` pour Baserow), distincte de `autocomplete?` (qui reste `true`).

- `autocomplete?` → **`true`** : utilisé au runtime (permit `:data` dans `dossiers_controller`, prefill via `turbo_champs_concern`)
- `needs_autocomplete_configuration_step?` → **`false`** : utilisé dans le flow admin uniquement, saute l'étape pour aller directement au mapping

**Fichiers concernés** :
- `app/models/referentiels/api_referentiel.rb` : `needs_autocomplete_configuration_step?` → délègue à `autocomplete?`
- `app/models/referentiels/baserow_referentiel.rb` : `needs_autocomplete_configuration_step?` → `false`
- `app/controllers/administrateurs/referentiels_controller.rb` : utilise `needs_autocomplete_configuration_step?` à la place de `autocomplete?` pour la redirection post-save
- `app/components/referentiels/mapping_form_component.rb` : utilise `needs_autocomplete_configuration_step?` pour l'URL "Étape précédente"

### Cibles de préremplissage

Une colonne à préremplir doit viser un champ présent dans la démarche. Supprimer ce champ (éditeur,
API GraphQL) le retire du mapping du brouillon, sans toucher la révision publiée ; la colonne reste
cochée, avec « Aucun champ » comme cible (option proposée dès qu’une cible a été choisie ;
une colonne jamais configurée propose toujours le premier champ compatible, comme upstream). `TypesDeChamp::ReferentielPrefillValidator` bloque la
publication des configurations antérieures qui visent encore un champ supprimé. Côté usager, une
cible absente est ignorée et signalée à Sentry.

### Filtre contextuel (cascade)

Un champ référentiel peut être restreint aux lignes Baserow dont une colonne égale la valeur
d’un autre champ du formulaire (le « pilote », texte ou choix unique, y compris un autre
référentiel) : choisir « Semences » dans « Type de produit » ne propose que des semences dans
« Produit ». Configuration dans le wizard « Configurer le champ », panneau « préremplir et
afficher », section « Restreindre les lignes proposées » (toggle + colonne Baserow + champ
pilote, placé avant, à la racine ou dans la même ligne de bloc) ; la carte du champ n’affiche
plus qu’un rappel en lecture seule, sans appel Baserow (retour de recette du 2026-09-15).

- Colonnes Baserow filtrables : `text`, `long_text`, `email`, `formula`, `single_select` et
  `multiple_select` (pas de `link_row`), leurs métadonnées étant lues via `table_fields`, en
  cache 5 minutes.
- Résolution côté serveur uniquement (`ReferentielDePolynesie::ContextualFilter`, endpoint
  `DataSources::ReferentielDePolynesieController#search` avec `dossier_id`, `stable_id`, `row_id`,
  plus un cache-buster `pilot_version` qui invalide le cache de recherche quand la valeur du
  pilote change). `stable_id` est exigé dès qu’un `dossier_id` est transmis.
- Fail-closed : pilote vide, config invalide ou option Baserow introuvable → liste vide.
- Jamais de masquage du champ ; deux messages d’état vide (« Renseignez d’abord … » /
  « Aucun choix disponible pour … Modifiez … si nécessaire. »), rafraîchis quand le pilote
  change (`TurboChampsConcern`), qui recharge aussi la liste des options côté client pour
  refléter le nouveau filtre.
- Validation locale au dépôt sans appel Baserow (`referentiel_filter_integrity`) ; le changement
  du pilote après sélection ne réinitialise rien mais bloque le dépôt.
- Pilote supprimé / déplacé / changé de type : signalé par `TypesDeChamp::ReferentielFilterValidator`,
  publication bloquée (même régime que les conditions).

Spec : `docs/superpowers/specs/2026-06-17-referentiel-polynesie-filtres-contextuels-design.md`.

## Résumé par catégorie

1. **Données géographiques** : Champs personnalisés pour la Polynésie (ile, commune_associee)
2. **Authentification** : Gestion des connexions sociales et intégration France Connect
3. **Gestion des fichiers** : Traitement des PJ et support des liens legacy
4. **Intégration API** : Validation des tokens entreprise avec gestion d'erreur gracieuse
5. **Interface utilisateur** : Sanitisation HTML, validation de formulaires, personnalisations d'affichage
6. **Configuration** : Configuration des routes pour les données référentielles
7. **Navigation contextuelle** : Navigation intelligente entre personas avec feature flag utilisateur
8. **Référentiel Baserow** : Intégration API Baserow spécifique PF avec flow d'administration adapté
9. **Tests** : Adaptations des tests pour les fonctionnalités spécifiques PF

## Développement : WeasyPrint local
L'attestation v2 utilise **WeasyPrint** pour générer les PDF. Par défaut, le service n'est pas activé dans [`Procfile.dev`](Procfile.dev ) pour éviter de bloquer le démarrage de [`bin/dev`](bin/dev ) si WeasyPrint n'est pas installé.

Pour l'installation, veuillez suivre les étapes dans le fichier [`specs_attestation_v2_pf_complet.md`](specs_attestation_v2_pf_complet.md ) lignes 884-897. 

Une fois l'installation terminée :
1. Décommentez la ligne suivante dans [`Procfile.dev`](Procfile.dev ) :
   ```
   # weasyprint: cd /tmp/weasyprint-server && . venv/bin/activate && python3 app.py
   ```
2. Vérifiez que le chemin `/tmp/weasyprint-server` correspond à votre installation
3. Relancez [`bin/dev`](bin/dev )
