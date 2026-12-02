# frozen_string_literal: true

# pf: points d'entrée du recalcul des formules d'un dossier.
#
# Chaque point d'entrée construit un périmètre (FormulaPass::Scope : raison,
# formules, ligne) et une passe neuve (FormulaPass), qui calcule les formules
# du périmètre dans l'ordre du graphe de la révision et enregistre chaque
# résultat — formules-ligne des blocs répétables comprises.
#
# Déclencheurs (cascade explicite, cf. CLAUDE.md « Cascade des formules ») :
#   - création / préremplissage : compute_initial_formulas (tout) ;
#   - source modifiée : refresh_formulas_after (aval de la source, limité à
#     sa ligne pour les formules-ligne ; ligne ajoutée ou supprimée : les
#     formules-ligne du bloc et l'aval du bloc) ;
#   - rebase, retour API Entreprise, fusion du tampon :
#     compute_formulas_in_order (tout, ou les formules données) ;
#   - formules à drapeau, avec leur aval :
#       * formule_deps['has_clock'] (AUJOURDHUI/MAINTENANT/AGE/EST_PASSEE/
#         EST_FUTURE) : recalcul quotidien via Cron::RefreshClockDependentFormulasJob,
#         scopé par état (brouillon → public+privé, actif non-brouillon →
#         privé seulement) ;
#       * formule_deps['has_state'] (horodatages d'état {dossier_depose_at},
#         {dossier_en_instruction_at}…) : recalcul synchrone sur changement
#         d'horodatage (after_commit), sans distinction public/privé ;
#       * formule_deps['has_identite'] : recalcul explicite après modification
#         de l'identité du déclarant.
module DossierFormulaRefreshConcern
  extend ActiveSupport::Concern

  # pf: Timestamps d'état du dossier qui, s'ils changent, peuvent faire
  # bouger la valeur d'une formule avec formule_deps['has_state'] = true.
  STATE_TIMESTAMP_COLUMNS = [:depose_at, :en_construction_at, :en_instruction_at, :processed_at].freeze

  included do
    # pf: Hook Rails after_commit (plutôt que AASM after_commit par transition)
    # pour isoler le changement dans ce concern et éviter d'éditer
    # dossier_state_concern à chaque ajout d'un nouveau trigger. Filtré par
    # un changement effectif de timestamp d'état + présence d'au moins une
    # formule avec formule_deps['has_state'] = true.
    #
    # pf: une transition d'état fait plusieurs save! dans la même transaction
    # et saved_change_to_attribute? ne décrit que le dernier : on mémorise donc
    # au fil des enregistrements (after_save) qu'un horodatage d'état a changé,
    # et l'after_commit lit ce drapeau. `on: :update` conservé : le drapeau
    # n'est pas posé à la création (rien à recalculer, la création calcule).
    after_save :remember_state_timestamp_change
    after_commit :refresh_state_dependent_formulas_if_needed, on: :update
    after_rollback :forget_state_timestamp_change
  end

  # pf: Recalcule les formules avec formule_deps['has_state'] = true après une transition d'état.
  # Appelée par l'after_commit de ce concern (refresh_state_dependent_formulas_if_needed).
  def refresh_state_dependent_formulas
    run_formula_pass(:state, revision.formula_graph.flagged_with_downstream('has_state'))
  end

  # pf: Recalcule les formules qui référencent l'identité du déclarant
  # (champs {individual_*} ou {entreprise_*}). Appelé explicitement par les
  # controllers après modification de l'identité — pas de callback AR sur
  # Individual/Etablissement pour respecter la convention "cascade explicite"
  # documentée dans CLAUDE.md. Les formules qui lisent ces formules (aval)
  # sont recalculées avec elles.
  def refresh_formulas_with_identite_dependents
    run_formula_pass(:identite, revision.formula_graph.flagged_with_downstream('has_identite'))
  end

  # pf: Recalcule les formules avec formule_deps['has_clock'] = true selon le scope fourni.
  # scope: :all → publiques + privées (pour dossiers en brouillon)
  # scope: :private_only → annotations privées uniquement (pour dossiers
  # actifs déposés, où les formules publiques sont figées)
  def refresh_clock_dependent_formulas(scope: :all)
    stable_ids = revision.formula_graph.flagged_with_downstream('has_clock', private_only: scope == :private_only)
    run_formula_pass(:clock, stable_ids)
  end

  # pf: Recalcule les formules dépendant d'un champ source qui vient d'être
  # modifié. À appeler explicitement par tout site interactif qui modifie un
  # champ source — controller usager (édition d'un champ public), controller
  # instructeur (édition d'une annotation privée), mutations GraphQL,
  # services external_data (SIRET, référentiels qui peuplent value_json/data).
  #
  # Les flux batch (clone, prefill, rebase, merge user_buffer→main) gèrent
  # leur propre recalcul via compute_formulas_in_order et n'appellent PAS
  # cette méthode — éviter une cascade par champ pendant un autosave de
  # collection (cf. bug PG::UniqueViolation sur clone, MES-DEMARCHES-350).
  #
  # Le caller est responsable de décider qu'un changement effectif a eu lieu
  # (sur value, value_json, data, external_id, etablissement_id). Cette
  # méthode ne contrôle plus saved_change_to_value? — couvrir aussi les
  # changements de data permet aux formules de réagir aux retours de webhook
  # SIRET ou aux mises à jour de colonnes référentielles.
  def refresh_formulas_after(champ)
    return unless champ&.stable_id
    graph = revision.formula_graph
    # pf: Court-circuit rapide — si la révision n'a aucune formule, rien à faire.
    return unless graph.any_formula?
    # pf: Les champs formule eux-mêmes ne déclenchent pas de recalcul (anti-boucle)
    return if champ.type_de_champ.formule?

    if champ.type_de_champ.repetition?
      # pf: ligne ajoutée ou supprimée — les formules-ligne du bloc (toutes ses
      # lignes vivantes, pour créer celles d'une nouvelle ligne), l'aval du
      # bloc et l'aval de ces formules-ligne.
      row_formula_stable_ids = graph.row_formula_stable_ids(champ.stable_id)
      stable_ids = row_formula_stable_ids + graph.downstream_of([champ.stable_id, *row_formula_stable_ids])
      row_id = nil
    else
      # pf: formules transitivement dépendantes ; les formules-ligne limitées
      # à la ligne de la source.
      stable_ids = graph.downstream_of([champ.stable_id])
      row_id = champ.row_id
    end
    return if stable_ids.empty?
    # pf: source sur un tampon et aval entièrement privé : la passe sauterait
    # tout, inutile d'en construire une.
    return if champ.stream != Champ::MAIN_STREAM && stable_ids.all? { graph.node(_1).type_de_champ.private? }

    # pf: with_champ_stream entoure la construction de la passe : elle lit les
    # champs du flux de la source et y écrit. Sur un tampon, la passe saute les
    # formules privées (écrites seulement sur main) : elles sont recalculées à
    # la fusion du tampon (recompute_private_formulas).
    with_champ_stream(champ) do
      run_formula_pass(:source, stable_ids, row_id:, source_private: champ.type_de_champ.private?)
    end
  ensure
    # pf: la source a changé : la passe d'affichage mémorisée est périmée même
    # quand il n'y a rien à écrire (sorties anticipées ci-dessus), par exemple
    # sur un dossier de test où la valeur est calculée à l'affichage.
    reset_formula_pass
  end

  # pf: Recalcul des formules d'un dossier, dans l'ordre du graphe de la
  # révision (FormulaDependencyGraph) : formules publiques dans l'ordre des
  # positions, chaque bloc déplié à sa place, puis annotations privées. La
  # passe (FormulaPass) garde chaque valeur calculée dans son accumulateur,
  # lu au calcul suivant, et enregistre chaque résultat.
  #
  # Paramètres :
  #   only         : nil (toutes les formules de la révision) ou liste de
  #                  stable_ids à recalculer.
  #   system_write : true pour le rebase (raison :rebase du périmètre).
  #
  # Retourne nil.
  def compute_formulas_in_order(only: nil, system_write: false)
    reason = if system_write
      :rebase
    elsif only
      :targeted
    else
      :all
    end
    return if only.nil? && !revision.formula_graph.any_formula?

    run_formula_pass(reason, only&.to_a)
  end

  # pf: Calcul initial des formules d'un dossier — appel explicite depuis
  # les controllers / services qui créent un dossier. Pattern "option 3" :
  # pas de hook after_commit (qui pose problème avec les factories de tests
  # qui ajoutent des champs après la création) ; au contraire, l'appelant
  # contrôle explicitement le moment où on calcule, juste après build_default_values
  # + save! (ou après prefill! pour les flux de préfill).
  #
  # Couvre :
  # - formules constantes ({1 + 1}) / sur fonctions système (AUJOURDHUI())
  # - formules sur champs source préremplis (cas Commencer)
  #
  # Pour les formules dépendant d'un champ que l'usager modifie, c'est l'appel
  # explicite à refresh_formulas_after (par les controllers / mutations /
  # services) qui prend le relais.
  def compute_initial_formulas
    return unless revision&.formula_graph&.any_formula?
    run_formula_pass(:initial, nil)
  rescue StandardError => e
    Rails.logger.error("[InitialFormulas] dossier=#{id} error=#{e.class}: #{e.message}")
  end

  # pf: Champs formule à re-rendre (Turbo) après la modification de `champ`,
  # dans l'ordre de calcul. Dans un bloc répétable, limités à la ligne de
  # `champ` plus les champs hors bloc.
  def formula_champs_downstream_of(champ)
    ordered_formula_sids = revision.formula_graph.downstream_of([champ.stable_id])
    return [] if ordered_formula_sids.empty?

    all_champs = project_champs_public_all + project_champs_private_all

    ordered_formula_sids.flat_map do |sid|
      all_champs.filter do |formula_champ|
        next false unless formula_champ.stable_id == sid

        if champ.row_id.present?
          formula_champ.row_id == champ.row_id || formula_champ.row_id.nil?
        else
          true
        end
      end
    end.uniq(&:public_id)
  end

  # pf: champ formule projeté rattaché à l'instance du dossier qui le projette.
  # Champ#dossier est un belongs_to inverse_of: false : un champ chargé par
  # dossier.champs (Dossier.find, reload, jobs, mails) ne connaît pas cette
  # instance. Champs::FormuleChamp#value s'appuie sur elle : passe mémorisée
  # (une seule par dossier, pas de requête à la lecture) et garde de flux
  # (tampon, « version d'origine »). Surcharge de la méthode upstream pour ne
  # rien ajouter dans DossierChampsConcern#project_champ. Disparition bruyante :
  # specs « #value sur un dossier chargé par Dossier.find » de formule_champ_spec
  # (zéro requête, une seule passe, flux du tampon).
  # Signature (...) : suit toute évolution de la signature upstream.
  def project_champ(...) = super.tap { attach_formula_champ(_1) }

  # pf: même rattachement pour les champs lus par les conditions de visibilité
  # (ChampConditionalConcern#champs_for_condition), qui ne passent pas par
  # project_champ : sans lui, une condition qui lit une formule d'un dossier sur
  # le tampon la calcule avec les sources de main. Le résultat d'origine est un
  # nouveau tableau à chaque appel, construit depuis l'index mémorisé
  # champs_by_public_id : le parcours n'est refait que si l'index a changé.
  # Disparition bruyante : spec « condition de visibilité lisant une formule,
  # dossier de test sur le tampon usager » de formule_champ_spec.
  def champs_by_public_id_for_conditions
    champs = super
    index = champs_by_public_id
    unless index.equal?(@formula_champs_attached_index)
      champs.each { attach_formula_champ(_1) }
      @formula_champs_attached_index = index
    end
    champs
  end

  # pf: passe d'affichage mémorisée par le dossier, lue par
  # Champs::FormuleChamp#value quand la valeur n'est pas figée. Calculée une
  # fois par requête (au premier value_for), reconstruite si le dossier a
  # changé de flux ou vidé son cache de champs (FormulaPass#stale? : une
  # comparaison d'identité, appelée à chaque lecture).
  #
  # La péremption ne voit pas un champ dont seule la valeur a changé en place
  # (même objet, même cache) : la fraîcheur repose sur refresh_formulas_after
  # et les points d'entrée d'écriture, qui appellent reset_formula_pass.
  def formula_pass
    @formula_pass = nil if @formula_pass&.stale?
    @formula_pass ||= FormulaPass.new(self)
  end

  # pf: oubli de la passe d'affichage mémorisée, appelé à la fin de chaque
  # point d'entrée d'écriture : la lecture suivante recalcule avec les valeurs
  # à jour.
  def reset_formula_pass
    @formula_pass = nil
  end

  # pf: recalcul des annotations privées (racines et formules-ligne), appelé :
  #   - en fin de DossierChampsConcern#merge_buffer_champs, une fois les
  #     sources d'un tampon promues sur main (tant que le dossier était sur le
  #     tampon, la passe les a sautées) ;
  #   - en fin de DossierCloneConcern#clone : Champ#clone ne copie pas la
  #     valeur des champs privés, les formules privées arrivent vides.
  def recompute_private_formulas
    stable_ids = revision.formula_graph.private_formula_stable_ids
    compute_formulas_in_order(only: stable_ids) if stable_ids.any?
  end

  private

  def attach_formula_champ(champ)
    return unless champ.is_a?(Champs::FormuleChamp)

    association = champ.association(:dossier)
    association.target = self unless association.target.equal?(self)
  end

  def remember_state_timestamp_change
    return if previously_new_record?

    @state_timestamp_changed ||= STATE_TIMESTAMP_COLUMNS.any? { |col| saved_change_to_attribute?(col) }
  end

  def forget_state_timestamp_change
    @state_timestamp_changed = false
  end

  # pf: filet : une erreur de recalcul ne casse ni la transition (déjà
  # commitée) ni les after_commit suivants (courriels de décision).
  def refresh_state_dependent_formulas_if_needed
    changed = @state_timestamp_changed
    @state_timestamp_changed = false
    return unless changed
    return unless has_state_dependent_formula?
    refresh_state_dependent_formulas
  rescue StandardError => e
    Rails.logger.error("[FormulaRefresh] dossier=#{id} error=#{e.class}: #{e.message}")
    Sentry.capture_exception(e, extra: { dossier_id: id })
  end

  def has_state_dependent_formula?
    revision.present? && revision.formula_graph.flagged('has_state').any?
  end

  # pf: une passe neuve par point d'entrée. stable_ids vide, ou dossier
  # terminé figé pour ce périmètre (FormulaPass.frozen?) : rien à calculer,
  # aucune passe construite.
  def run_formula_pass(reason, stable_ids, row_id: nil, source_private: false)
    return if stable_ids&.empty?

    scope = FormulaPass::Scope.new(reason:, stable_ids:, row_id:, source_private:)
    return if FormulaPass.frozen?(self, scope)

    FormulaPass.new(self).run(scope)
    nil
  ensure
    reset_formula_pass
  end
end
