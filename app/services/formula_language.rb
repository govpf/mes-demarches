# frozen_string_literal: true

# pf: Le langage de formule : calculateur Dentaku, fonctions françaises et
# traduction des erreurs. Sans état, indépendant du dossier et de la locale.
module FormulaLanguage
  # pf: Crée un calculator Dentaku avec les fonctions FR, utilisable pour le calcul
  # comme pour la validation syntaxique. Les noms (SI, ARRONDI, SOMME…) sont des
  # identifiants d'API stables stockés en DB, indépendants de la locale d'affichage.
  def self.calculator
    # pf: Les fonctions FR (SI, ARRONDI, SOMME, AGE, ...) sont enregistrées
    # systématiquement, indépendamment de @locale. Les noms de fonctions sont
    # des identifiants stables stockés en DB ; l'admin a écrit "SI(...)" et
    # ce nom doit être résolu au calcul peu importe la langue d'affichage de
    # l'utilisateur qui consulte le dossier. Sans ça, un instructeur en UI
    # anglaise voyait toutes les formules retourner nil silencieusement.
    calculator = Dentaku::Calculator.new
    add_french_functions(calculator)
    calculator
  end

  # pf: Traduit une exception Dentaku en message utilisateur français.
  # Dentaku ne supporte pas l'i18n (messages hardcodés en anglais), on
  # utilise l'attribut `reason` et `meta` des exceptions pour construire
  # un message traduisible via I18n.
  def self.translate_error(exception)
    case exception
    when Dentaku::ParseError
      I18n.t("formula_errors.parse.#{exception.reason}",
             **sanitize_meta(exception.meta),
             default: exception.message)
    when Dentaku::TokenizerError
      I18n.t("formula_errors.tokenizer.#{exception.reason}",
             **sanitize_meta(exception.meta),
             default: exception.message)
    when Dentaku::UnboundVariableError
      I18n.t('formula_errors.unbound_variable',
             variable: exception.unbound_variables.join(', '),
             default: exception.message)
    else
      I18n.t('formula_errors.generic', message: exception.message)
    end
  end

  # pf: Rend les métadonnées de l'exception Dentaku lisibles par un humain.
  # En particulier, `meta[:operator]` contient la classe AST interne
  # (ex: Dentaku::AST::Addition, ou une classe anonyme pour les fonctions
  # personnalisées). L'interpolation directe donne "#<Class:0x...>" ou
  # "Dentaku::AST::Multiplication" — pas parlant pour l'utilisateur.
  def self.sanitize_meta(meta)
    meta.transform_values do |value|
      if value.is_a?(Class) && value < Dentaku::AST::Node
        format_operator(value)
      else
        value
      end
    end
  end

  # pf: Formate une classe d'opérateur Dentaku en chaîne lisible.
  # Fonctions custom (SI, SOMME, CONCATENER...) → leur nom en majuscules.
  # Opérateurs arithmétiques → symbole correspondant (+, -, *, /, ...).
  # Fallback → nom de la classe sans le préfixe Dentaku::AST::.
  OPERATOR_SYMBOLS = {
    'Addition' => '+',
    'Subtraction' => '-',
    'Multiplication' => '*',
    'Division' => '/',
    'Modulo' => '%',
    'Exponentiation' => '^',
    'Negation' => '-',
    'LessThan' => '<',
    'LessThanOrEqual' => '<=',
    'GreaterThan' => '>',
    'GreaterThanOrEqual' => '>=',
    'Equal' => '==',
    'NotEqual' => '!=',
    'And' => 'ET',
    'Or' => 'OU',
    'Not' => 'NON',
  }.freeze

  # pf: Mapping inverse des classes natives Dentaku vers les noms FR aliasés
  # (cf. config/initializers/dentaku_french_aliases.rb). Permet aux messages
  # d'erreur de référencer le nom que l'admin a tapé (`SI`, `SOMME`, ...) au
  # lieu de la classe interne (If, Sum, ...).
  NATIVE_TO_FR_NAMES = {
    'If' => 'SI',
    'Sum' => 'SOMME',
    'Avg' => 'MOYENNE',
    'Round' => 'ARRONDI',
    'Concat' => 'CONCATENER',
    'StringFunctions::Concat' => 'CONCATENER',
    'Left' => 'GAUCHE',
    'StringFunctions::Left' => 'GAUCHE',
    'Right' => 'DROITE',
    'StringFunctions::Right' => 'DROITE',
    'Mid' => 'STXT',
    'StringFunctions::Mid' => 'STXT',
    'Len' => 'NBCAR',
    'StringFunctions::Len' => 'NBCAR',
  }.freeze

  def self.format_operator(klass)
    # Fonction custom (CHERCHE, SUBSTITUE, MAJUSCULE, AGE, ...) : klass.name
    # est un Symbol — ex: :SI → "SI"
    return klass.name.to_s.upcase if klass.name.is_a?(Symbol)

    name = klass.name.to_s
    # Opérateur built-in (Dentaku::AST::Addition → "+") ou fonction native
    # aliasée (Dentaku::AST::If → "SI")
    short = name.sub('Dentaku::AST::', '')
    NATIVE_TO_FR_NAMES[short] || OPERATOR_SYMBOLS[short] || short
  end

  # pf: Détecte l'usage du signe '=' seul (confusion fréquente avec '==').
  # Retourne un message d'aide ciblé, ou nil si pas ce cas.
  def self.detect_equals_operator_hint(expression)
    return nil if expression.blank?
    # Neutralise d'abord les chaînes littérales (mêmes règles que le tokenizer
    # Dentaku : pas d'échappement) et les références {…}, dont le contenu peut
    # légitimement contenir un '=' (URL avec query string, libellé de champ).
    # Balayage unique de gauche à droite : une apostrophe dans un libellé
    # ({Nom de l'usager}) n'ouvre pas de chaîne.
    code = expression.gsub(/"[^"]*"|'[^']*'|\{[^}]*\}/, '_')
    # Match '=' qui n'est pas précédé ni suivi de '=', '<', '>', '!'
    if code.match?(/(?<![=<>!])=(?!=)/)
      I18n.t('formula_errors.equals_operator_hint')
    end
  end

  # pf: normalise l'argument liste de CONTIENT.
  # - Array : binding :enums (choix multiple) ou agrégat {bloc/sous-champ}
  # - String '["Vélo", "Bus"]' : sérialisation stockée par une formule qui
  #   référence un choix multiple — sans ce reparsing, CONTIENT renverrait
  #   false en cascade sur les formules transitives
  # - String simple : choix simple, texte… traité comme une liste d'un élément
  def self.coerce_to_list(value)
    case value
    when nil
      []
    when Array
      value.flatten.compact
    when String
      parsed = parse_json_array(value)
      parsed || [value]
    else
      [value]
    end
  end

  def self.add_french_functions(calculator)
    # pf: La majorité des fonctions FR sont des **alias purs des classes
    # natives Dentaku** déclarés dans config/initializers/dentaku_french_aliases.rb.
    # L'avantage : l'inférence de type de l'AST suit la classe native (ex: SI
    # infère le type de ses branches dynamiquement), ce qui évite le bug de
    # "0.0" affiché pour une formule SI retournant du texte. Aliases couverts :
    # SI, SOMME, MOYENNE, ABS, ARRONDI, CONCATENER, GAUCHE, DROITE, STXT,
    # NBCAR, CHERCHE, SUBSTITUE. Ne pas les redéclarer ici : ça écraserait
    # l'alias par un add_function avec un type figé.
    #
    # MIN et MAX sont natifs Dentaku sous le même nom — pas besoin d'alias.
    #
    # Restent custom ici uniquement les fonctions qui n'ont pas d'équivalent
    # natif (MAJUSCULE, MINUSCULE, SUPPRESPACE, VALEUR), les opérateurs
    # logiques avec sémantique Ruby pure (ET, OU, NON) car les natifs
    # AND/OR/NOT sont strictement booléens (retournent nil sur 0/""), et les
    # fonctions de date.

    # pf: Sémantique Ruby pure — seuls false/nil sont falsy. L'admin écrit
    # ses comparaisons explicitement (`ET({Age} > 18, {Habitant} == "Yes")`).
    calculator.add_function(:ET, :logical, -> (*args) {
      raise Dentaku::ArgumentError, 'ET() nécessite au moins un argument' if args.empty?
      args.all? { |arg| arg }
    })
    calculator.add_function(:OU, :logical, -> (*args) {
      raise Dentaku::ArgumentError, 'OU() nécessite au moins un argument' if args.empty?
      args.any? { |arg| arg }
    })
    calculator.add_function(:NON, :logical, -> (value) { !value })

    calculator.add_function(:MAJUSCULE, :string, -> (text) { text.to_s.upcase })
    calculator.add_function(:MINUSCULE, :string, -> (text) { text.to_s.downcase })
    calculator.add_function(:SUPPRESPACE, :string, -> (text) { text.to_s.strip.gsub(/\s+/, ' ') })

    # pf: CHERCHE custom (case-insensitive, 3e arg start, retourne 0 si non
    # trouvé) — sémantique Excel utile pour l'admin, divergente de FIND natif.
    calculator.add_function(:CHERCHE, :numeric, -> (search, text, start = 1) {
      pos = text.to_s.downcase.index(search.to_s.downcase, start.to_i - 1)
      pos ? pos + 1 : 0
    })

    # pf: SUBSTITUE custom (gsub — remplace toutes les occurrences). Substitute
    # natif Dentaku fait sub (première occurrence seulement).
    calculator.add_function(:SUBSTITUE, :string, -> (text, old_str, new_str) {
      text.to_s.gsub(old_str.to_s, new_str.to_s)
    })

    # pf: conversion explicite texte → nombre (équivalent VALUE/CNUM d'Excel).
    # Gère le séparateur décimal français (virgule) et retourne 0 si non parsable.
    calculator.add_function(:VALEUR, :numeric, -> (text) {
      str = text.to_s.strip
      return 0 if str.empty?
      match = str.match(/-?\d+(?:[.,]\d+)?/)
      match ? match[0].tr(',', '.').to_f : 0
    })

    # pf: ENTIER tronque vers zéro (to_i Ruby) — différent de ARRONDI_INF (floor).
    # ENTIER(-3.7) = -3 alors que ARRONDI_INF(-3.7) = -4.
    # Utile pour caster un résultat numérique en entier afin d'éviter "xxx.0"
    # en concaténation : CONCATENER("00", ENTIER({tdc750}), "000").
    calculator.add_function(:ENTIER, :numeric, -> (n) {
      next nil if n.nil?
      n.to_f.to_i
    })

    # pf: MEDIANE — pas de fonction native median en Dentaku 3.5.4. Accepte
    # une liste d'arguments OU un array (binding {bloc/sous-champ}). nil/blank
    # ignorés. Médiane = valeur centrale (impair) ou moyenne des deux centrales.
    calculator.add_function(:MEDIANE, :numeric, -> (*args) {
      nums = args.flatten.compact.map(&:to_f).sort
      next nil if nums.empty?
      mid = nums.size / 2
      nums.size.odd? ? nums[mid] : (nums[mid - 1] + nums[mid]) / 2.0
    })

    # pf: JOINDRE(array, séparateur) — concatène les valeurs d'un array en une
    # chaîne (équivalent texte de SOMME). Pensé pour agréger un sous-champ texte
    # d'un bloc : JOINDRE({Partenaires/Raison sociale}, ", "). nil/vide ignorés.
    # Pas de join natif en Dentaku → lambda custom (cf. CHERCHE/SUBSTITUE).
    calculator.add_function(:JOINDRE, :string, -> (arr, separator = ', ') {
      Array(arr).flatten.compact.map(&:to_s).reject(&:empty?).join(separator.to_s)
    })

    # pf: CONTIENT(liste, valeur) — test d'appartenance. Pensé pour les champs
    # à choix multiple (type de colonne :enums, passés à Dentaku comme Array
    # natif, cf. format_value_for_dentaku), fonctionne aussi sur un binding
    # agrégat {bloc/sous-champ} et sur un champ à valeur simple.
    # Comparaison EXACTE élément par élément, insensible à la casse et aux
    # espaces de bord : à préférer à CHERCHE, qui fait une recherche de
    # sous-chaîne et matche donc "Bus" sur l'option "Bus scolaire".
    # L'insensibilité à la casse est délibérée — l'admin recopie à la main le
    # libellé de l'option dans sa formule, une typo de casse donnerait sinon
    # un false silencieux impossible à diagnostiquer.
    calculator.add_function(:CONTIENT, :logical, -> (list, value) {
      wanted = value.to_s.strip.downcase
      next false if wanted.empty?

      coerce_to_list(list).any? { |item| item.to_s.strip.downcase == wanted }
    })

    add_french_date_functions(calculator)
  end

  def self.parse_json_array(string)
    return nil unless string.strip.start_with?('[')

    parsed = JSON.parse(string)
    parsed.is_a?(Array) ? parsed.flatten.compact : nil
  rescue JSON::ParserError
    nil
  end

  # pf: Fonctions de date en français. Les champs date sont passés à Dentaku
  # comme objets Date/DateTime natifs (cf. format_value_for_dentaku), ce qui
  # permet d'utiliser aussi directement les opérateurs natifs +/-/</> et la
  # fonction DURATION(n, years|months|days) exposée par Dentaku.
  def self.add_french_date_functions(calculator)
    calculator.add_function(:AUJOURDHUI, :datetime, -> { Date.current })
    calculator.add_function(:MAINTENANT, :datetime, -> { DateTime.current })

    calculator.add_function(:JOUR, :numeric, -> (d) {
      d.nil? ? nil : to_date(d).day
    })
    calculator.add_function(:MOIS, :numeric, -> (d) {
      d.nil? ? nil : to_date(d).month
    })
    calculator.add_function(:ANNEE, :numeric, -> (d) {
      d.nil? ? nil : to_date(d).year
    })
    # pf: ISO 8601 : lundi = 1 ... dimanche = 7
    calculator.add_function(:JOURSEM, :numeric, -> (d) {
      d.nil? ? nil : to_date(d).cwday
    })

    calculator.add_function(:EST_PASSEE, :logical, -> (d) {
      d.nil? ? false : to_date(d) < Date.current
    })
    calculator.add_function(:EST_FUTURE, :logical, -> (d) {
      d.nil? ? false : to_date(d) > Date.current
    })

    # pf: Calcul d'âge en années révolues, avec gestion du cas où l'anniversaire
    # n'est pas encore passé cette année.
    calculator.add_function(:AGE, :numeric, -> (birth) {
      next nil if birth.nil?
      birth_date = to_date(birth)
      today = Date.current
      age = today.year - birth_date.year
      if today.month < birth_date.month || (today.month == birth_date.month && today.day < birth_date.day)
        age -= 1
      end
      age
    })

    # pf: Alias FR explicites pour DURATION — s'utilisent avec l'arithmétique
    # Date ± Duration. Ex: {DateNaissance} + DUREE_ANNEES(18) → Date 18 ans plus tard.
    calculator.add_function(:DUREE_ANNEES, :duration, -> (n) {
      Dentaku::AST::Duration::Value.new(n.to_i, 'years')
    })
    calculator.add_function(:DUREE_MOIS, :duration, -> (n) {
      Dentaku::AST::Duration::Value.new(n.to_i, 'months')
    })
    calculator.add_function(:DUREE_JOURS, :duration, -> (n) {
      Dentaku::AST::Duration::Value.new(n.to_i, 'days')
    })
    # pf: DUREE_SEMAINES(n) = n * 7 jours — pas de unit 'weeks' dans Dentaku,
    # on retombe sur 'days'.
    calculator.add_function(:DUREE_SEMAINES, :duration, -> (n) {
      Dentaku::AST::Duration::Value.new(n.to_i * 7, 'days')
    })

    # pf: Intervalles entre deux dates. Toutes nil-safe (n'importe quel
    # argument nil → retourne nil pour propager le manque de donnée).
    calculator.add_function(:JOURS_ENTRE, :numeric, -> (d1, d2) {
      next nil if d1.nil? || d2.nil?
      (to_date(d2) - to_date(d1)).to_i
    })
    # pf: Troncature vers zéro (5 jours → 0 semaine, -5 jours → 0 semaine).
    # Pas la division entière Ruby (qui fait floor vers -∞).
    calculator.add_function(:SEMAINES_ENTRE, :numeric, -> (d1, d2) {
      next nil if d1.nil? || d2.nil?
      days = (to_date(d2) - to_date(d1)).to_i
      days.abs.div(7) * (days.negative? ? -1 : 1)
    })
    # pf: Différence en mois calendaires, indépendante du jour du mois
    # (31 jan → 28 fév = 1, comme attendu par les usagers).
    calculator.add_function(:MOIS_ENTRE, :numeric, -> (d1, d2) {
      next nil if d1.nil? || d2.nil?
      a = to_date(d1)
      b = to_date(d2)
      (b.year - a.year) * 12 + (b.month - a.month)
    })
    # pf: Années révolues (même logique que AGE, généralisée à deux dates).
    # Symétrique : ANNEES_ENTRE(a, b) == -ANNEES_ENTRE(b, a).
    # On calcule toujours sur (min, max) puis on rétablit le signe.
    calculator.add_function(:ANNEES_ENTRE, :numeric, -> (d1, d2) {
      next nil if d1.nil? || d2.nil?
      a = to_date(d1)
      b = to_date(d2)
      sign = b >= a ? 1 : -1
      from, to = sign == 1 ? [a, b] : [b, a]
      years = to.year - from.year
      if to.month < from.month || (to.month == from.month && to.day < from.day)
        years -= 1
      end
      years * sign
    })
  end

  # pf: Les fonctions date acceptent indifféremment Date/DateTime/Time.
  # On normalise vers Date quand l'appelant veut un jour calendrier.
  def self.to_date(value)
    value.respond_to?(:to_date) ? value.to_date : value
  end

  private_class_method :add_french_functions, :add_french_date_functions, :parse_json_array, :to_date
end
