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
class FormulaPass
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

  # Valeur au format enregistré de la formule pour formule_champ.row_id.
  def compute(formule_champ)
    evaluate_at(formule_champ.type_de_champ, formule_champ.row_id)
  end

  # Valeur de la formule, après le calcul de toutes les formules du dossier
  # (au premier appel). N'enregistre rien.
  def value_for(champ)
    compute_all
    key = [champ.stable_id, champ.row_id]
    @values.key?(key) ? @values[key] : compute(champ)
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
    read_rows(bloc_tdc).filter_map do |row_id|
      if sub_tdc.formule?
        value = formula_value(sub_tdc, row_id)
        FormulaValues.typed_formula_output(value, sub_tdc.formule_output_type) if value.present?
      else
        champ = champ_at(sub_tdc.stable_id, row_id)
        champ && FormulaValues.typed_row_value(champ, sub_tdc)
      end
    end
  end

  private

  # pf: seule lecture du privé upstream ; rend les champs de la révision
  # courante, tampon prioritaire sur le flux principal.
  def champs_on_stream = @dossier.send(:champs_on_stream)

  def compute_all
    return if @all_computed

    @graph.formula_stable_ids.each do |stable_id|
      node = @graph.node(stable_id)
      row_ids = node.level == :row ? read_rows(bloc_type_de_champ(node)) : [nil]
      row_ids.each do |row_id|
        evaluate_at(node.type_de_champ, row_id) unless @values.key?([stable_id, row_id])
      end
    end
    @all_computed = true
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

  def champ_at(stable_id, row_id)
    @champs_by_public_id[TypeDeChamp.public_id(stable_id, row_id)]
  end

  def bloc_type_de_champ(node)
    @bloc_types_de_champ ||= @revision.types_de_champ.filter(&:repetition?).index_by(&:stable_id)
    @bloc_types_de_champ.fetch(node.bloc_stable_id)
  end
end
