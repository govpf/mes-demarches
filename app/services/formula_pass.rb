# frozen_string_literal: true

# pf: passe de calcul des formules d'un dossier. Chaque résultat entre dans un
# accumulateur keyé [stable_id, row_id] (row_id nil hors bloc répétable), au
# format enregistré, avant le calcul suivant. La passe répond aux lectures de
# l'évaluateur (FormulaCalculationService#evaluate) : références, lignes d'un
# bloc, valeurs d'un sous-champ sur toutes les lignes.
#
# Elle capture à sa construction la révision, le graphe, un résolveur de
# colonnes et les champs du dossier (tampon prioritaire sur le flux principal) :
# si le dossier change de flux ou vide son cache de champs, elle est périmée.
# Elle ne voit pas un champ dont seule la valeur a changé en place : la
# fraîcheur de la passe d'affichage (Dossier#formula_pass) repose sur
# refresh_formulas_after et les points d'entrée d'écriture.
#
# #run(scope) calcule les formules d'un périmètre dans l'ordre du graphe et
# enregistre chaque résultat (seule écriture : #store).
class FormulaPass
  SCOPE_REASONS = [:initial, :all, :targeted, :source, :rebase, :clock, :state, :identite, :backfill].freeze
  # Recalculs de fond : updated_at inchangé, une erreur est journalisée et la
  # passe continue.
  SILENT_REASONS = [:clock, :state].freeze

  # Périmètre d'une passe.
  # - reason : pourquoi on calcule (SCOPE_REASONS) ;
  # - stable_ids : nil (toutes les formules) ou liste de formules ;
  # - row_id : nil (toutes les lignes vivantes) ou la ligne de la source ;
  # - source_private : la source modifiée est une annotation privée ;
  # - written_at : date des champs créés (raison :backfill seulement).
  Scope = Data.define(:reason, :stable_ids, :row_id, :source_private, :written_at) do
    def initialize(reason:, stable_ids: nil, row_id: nil, source_private: false, written_at: nil)
      raise ArgumentError, "raison de recalcul inconnue : #{reason.inspect}" unless SCOPE_REASONS.include?(reason)
      raise ArgumentError, "written_at réservé au rattrapage (raison : #{reason.inspect})" if written_at && reason != :backfill

      super
    end
  end

  # pf: un dossier terminé est figé (§ 6.4 du design doc
  # 2026-11-27-formule-refonte-graphe-et-passe-design.md) : aucune écriture.
  # Exceptions : la transition d'état (dernière écriture avant le gel), le
  # rebase manuel, la tâche de rattrapage, et la modification d'une annotation
  # privée. Seule définition de la règle : #run et les points d'entrée du
  # dossier (DossierFormulaRefreshConcern#run_formula_pass) la consultent. Ne
  # concerne pas l'affichage (#value_for), qui ne fait que calculer.
  FROZEN_EXCEPTIONS = [:state, :rebase, :backfill].freeze

  def self.frozen?(dossier, scope)
    return false unless dossier.termine?
    return false if FROZEN_EXCEPTIONS.include?(scope.reason)

    !(scope.reason == :source && scope.source_private)
  end

  def initialize(dossier)
    @dossier = dossier
    @revision = dossier.revision
    @graph = @revision.formula_graph
    @service = FormulaCalculationService.new(dossier, resolver: FormulaColumnResolver.new(@revision))
    @stream = dossier.stream
    @champs_on_stream = champs_on_stream
    @champs_by_public_id = @champs_on_stream.index_by(&:public_id)
    @values = {}
    @in_progress = Set.new
  end

  # Calcule les formules du périmètre dans l'ordre du graphe (une formule-ligne :
  # une fois par ligne vivante, ou la seule ligne scope.row_id) et enregistre
  # chaque résultat. Rien sur le flux en lecture seule user:history ; une
  # formule privée hors du flux principal est sautée (ni calculée, ni écrite).
  def run(scope)
    return self if @stream == Champ::USER_HISTORY_STREAM
    return self if self.class.frozen?(@dossier, scope)

    wanted = scope.stable_ids&.to_set
    @graph.formula_stable_ids.each do |stable_id|
      next if wanted && !wanted.include?(stable_id)

      node = @graph.node(stable_id)
      next if node.type_de_champ.private? && @stream != Champ::MAIN_STREAM

      row_ids_in_scope(node, scope.row_id).each do |row_id|
        next if scope.reason == :backfill && stored_champs.key?(node.type_de_champ.public_id(row_id))

        compute_and_store(node.type_de_champ, row_id, scope.reason, written_at: scope.written_at)
      end
    end
    self
  end

  # pf: rattrapage. Crée, sur le flux principal, le champ de chaque formule
  # (ou de chaque ligne vivante d'une formule-ligne) sans champ enregistré,
  # daté de written_at (created_at et updated_at), par #run (périmètre
  # :backfill, qui saute les champs existants). Ne modifie aucun champ
  # existant (dont la valeur en base sert d'amont aux formules créées) ;
  # n'altère ni updated_at ni last_champ_updated_at du dossier. Rend le
  # nombre de champs créés.
  def backfill_missing_formulas(written_at:)
    raise ArgumentError, "le rattrapage ne s'exécute que sur le flux principal" unless @stream == Champ::MAIN_STREAM

    @backfilled = 0
    run(Scope.new(reason: :backfill, written_at:))
    @backfilled
  end

  # Valeur au format enregistré de la formule pour formule_champ.row_id.
  def compute(formule_champ)
    evaluate_at(formule_champ.type_de_champ, formule_champ.row_id)
  end

  # Valeur de la formule, après le calcul de toutes les formules du dossier
  # (au premier appel). N'enregistre rien. Un champ enregistré dont la formule
  # n'est plus dans la révision (type de champ retiré) rend sa valeur en base.
  # Filet d'affichage : une erreur hors de l'évaluation (bloc introuvable…)
  # est journalisée et la valeur en base est rendue (nil pour un champ non
  # enregistré). Un calcul d'ensemble qui a échoué n'est pas relancé : la
  # passe rend alors la valeur en base de ce qu'elle n'a pas calculé.
  def value_for(champ)
    compute_all
    key = [champ.stable_id, champ.row_id]
    return @values[key] if @values.key?(key)
    return stored_value_of(champ) if @compute_all_failed
    return stored_value_of(champ) if champ.persisted? && @graph.node(champ.stable_id).nil?

    compute(champ)
  rescue StandardError => e
    Rails.logger.error("[FormulaPass] dossier=#{@dossier.id} champ=#{champ.public_id} error=#{e.class}: #{e.message}")
    Sentry.capture_exception(e, extra: { dossier_id: @dossier.id, champ: champ.public_id })
    stored_value_of(champ)
  end

  def stale?
    @dossier.stream != @stream || !champs_on_stream.equal?(@champs_on_stream)
  end

  # Lecture d'une référence {tdcN}, {tdcN/chemin} ou d'une colonne système,
  # typée pour le langage.
  def read_reference(column, path, row_id:)
    value = if column.dossier_column?
      column.value(@dossier)
    elsif column.champ_column?
      read_champ_column(column, path, row_id)
    end
    FormulaValues.typed(value, column.type)
  end

  # Lignes vivantes du bloc ({tdcBloc}, pour NB).
  def read_rows(bloc_tdc)
    @dossier.repetition_row_ids(bloc_tdc)
  end

  # Valeurs d'un sous-champ sur les lignes vivantes ({tdcBloc/sub_M}, pour les
  # agrégats). Une ligne vide est ignorée (comme SOMME/MAX en SQL).
  def read_sub_values(bloc_tdc, sub_tdc)
    # pf: map + compact et non filter_map — seules les valeurs absentes (nil)
    # sont écartées ; `false` (« non », case décochée) reste dans la liste.
    read_rows(bloc_tdc).map do |row_id|
      if sub_tdc.formule?
        value = formula_value(sub_tdc, row_id)
        FormulaValues.typed_formula_output(value, sub_tdc.formule_output_type) if value.present?
      else
        FormulaValues.typed_row_value(champ_at(sub_tdc.stable_id, row_id), sub_tdc)
      end
    end.compact
  end

  private

  # pf: seule lecture du privé upstream ; rend les champs de la révision
  # courante, tampon prioritaire sur le flux principal.
  def champs_on_stream = @dossier.send(:champs_on_stream)

  # pf: seule écriture du privé upstream ; création d'un champ formule absent
  # du flux courant (écriture système, cf. décision 3 du plan).
  def create_champ(type_de_champ, row_id)
    champ = Dossier.no_touching do
      @dossier.send(:champ_upsert_by!, type_de_champ, row_id, system_write: true)
    end
    # champ_upsert_by! vide le cache de champs du dossier : la passe garde ses
    # propres index à jour pour le champ créé, sans se reconstruire.
    stored_champs[champ.public_id] = champ
    @champs_by_public_id[champ.public_id] = champ
  end

  # Ligne(s) à calculer pour une formule : [nil] hors bloc ; sinon la ligne
  # de la source si elle appartient à ce bloc, toutes les lignes vivantes sinon.
  def row_ids_in_scope(node, row_id)
    return [nil] unless node.level == :row

    rows = read_rows(bloc_type_de_champ(node))
    row_id && rows.include?(row_id) ? [row_id] : rows
  end

  def compute_and_store(type_de_champ, row_id, reason, written_at: nil)
    key = [type_de_champ.stable_id, row_id]
    value = @values.key?(key) ? @values[key] : evaluate_at(type_de_champ, row_id)
    store(type_de_champ, row_id, value, touch: !SILENT_REASONS.include?(reason), written_at:)
  rescue StandardError => e
    raise unless SILENT_REASONS.include?(reason)

    Rails.logger.error("[FormulaRefresh] dossier=#{@dossier.id} champ=#{type_de_champ.public_id(row_id)} error=#{e.class}: #{e.message}")
  end

  # Enregistrement d'une valeur : écrit seulement si elle diffère de la valeur
  # en base ; crée le champ s'il manque sur le flux courant. Avec written_at
  # (raison :backfill), le champ créé porte cette date en created_at et
  # updated_at.
  def store(type_de_champ, row_id, value, touch:, written_at: nil)
    champ = stored_champs[type_de_champ.public_id(row_id)]
    unless champ
      avant = Time.zone.now
      champ = create_champ(type_de_champ, row_id)
      # champ_upsert_by! sauvegarde une seconde fois le champ créé :
      # previously_new_record? n'y est plus fiable, on compare la date de création.
      cree_ici = champ.created_at >= avant
    end
    if written_at
      # Seulement un champ créé par cet appel (pas une création concurrente).
      return unless cree_ici

      champ.update_columns(value:, created_at: written_at, updated_at: written_at)
      @backfilled += 1
      return
    end
    return if champ.read_attribute(:value) == value

    champ.update_columns(touch ? { value:, updated_at: Time.zone.now } : { value: })
  end

  # Champs enregistrés sur le flux courant seulement (pas de repli sur le
  # flux principal depuis un tampon, contrairement à l'index de lecture).
  def stored_champs
    @stored_champs ||= @dossier.champs.filter { _1.stream == @stream }.index_by(&:public_id)
  end

  def compute_all
    return if @all_computed || @compute_all_failed

    @graph.formula_stable_ids.each do |stable_id|
      node = @graph.node(stable_id)
      row_ids = node.level == :row ? read_rows(bloc_type_de_champ(node)) : [nil]
      row_ids.each do |row_id|
        evaluate_at(node.type_de_champ, row_id) unless @values.key?([stable_id, row_id])
      end
    end
    @all_computed = true
  rescue StandardError
    @compute_all_failed = true
    raise
  end

  # Réentrance : une clé en cours de calcul rend la valeur en base, sans recalcul.
  def evaluate_at(type_de_champ, row_id)
    key = [type_de_champ.stable_id, row_id]
    return stored_value(key) if @in_progress.include?(key)

    @in_progress << key
    begin
      expression = type_de_champ.formule_expression
      @values[key] = expression.blank? ? '' : @service.evaluate(expression, row_id:, reader: self)
    ensure
      @in_progress.delete(key)
    end
  end

  # Garantie « amont toujours disponible » : accumulateur, sinon valeur en
  # base non vide, sinon calcul immédiat mémorisé (formule constante jamais
  # calculée, formule-ligne jamais enregistrée).
  def formula_value(type_de_champ, row_id)
    key = [type_de_champ.stable_id, row_id]
    return @values[key] if @values.key?(key)

    stored_value(key).presence || evaluate_at(type_de_champ, row_id)
  end

  def read_champ_column(column, path, row_id)
    node = @graph.node(column.stable_id)
    if node && path == :value
      # Une formule-ligne se lit sur la ligne courante, toute autre formule hors ligne.
      formula_row_id = node.level == :row ? row_id : nil
      return column.value(computed_value_holder(node.type_de_champ, formula_row_id))
    end

    champ = champ_at(column.stable_id, row_id) || champ_at(column.stable_id, nil)
    if champ.nil?
      nil
    elsif path == :value
      column.value(champ)
    elsif column.is_a?(Columns::JSONPathColumn)
      # Sous-propriété (DN/date_de_naissance, référentiel/commune…)
      column.send(:typed_value, champ)
    elsif column.is_a?(Columns::LinkedDropDownColumn)
      column.value(champ)
    end
  end

  # Champ en mémoire portant la valeur de la formule, marqué comme tel pour que
  # sa lecture (column.value → champ.value) ne rappelle pas une passe.
  def computed_value_holder(type_de_champ, row_id)
    champ = type_de_champ.build_champ(dossier: @dossier, row_id:, stream: @stream)
    champ.value = formula_value(type_de_champ, row_id)
    champ.mark_value_as_computed!
  end

  def stored_value(key) = champ_at(*key)&.read_attribute(:value)

  # Valeur en base d'un champ lu (jamais une valeur posée à la construction).
  def stored_value_of(champ) = champ.persisted? ? champ.read_attribute(:value) : nil

  def champ_at(stable_id, row_id)
    @champs_by_public_id[TypeDeChamp.public_id(stable_id, row_id)]
  end

  def bloc_type_de_champ(node)
    @bloc_types_de_champ ||= @revision.types_de_champ.filter(&:repetition?).index_by(&:stable_id)
    @bloc_types_de_champ.fetch(node.bloc_stable_id)
  end
end
