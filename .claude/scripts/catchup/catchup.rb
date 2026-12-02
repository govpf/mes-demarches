#!/usr/bin/env ruby
# frozen_string_literal: true

# Préparation quotidienne des releases upstream (« catchup ») : état et décision.
#
# Ce fichier est à la fois une bibliothèque (require) et une ligne de commande, utilisée par
# le lanceur run.sh et par la commande /bump-matin :
#
#   catchup.rb decider (--lot RELEASE | --plan PLAN.json) --etat ETAT.json --devpf-sha SHA
#                      [--fichiers-devpf F] [--fichiers-lot F]      → "action<TAB>raison"
#   catchup.rb etat    --etat ETAT.json                             → l'état en JSON, ou {}
#   catchup.rb poser   --etat ETAT.json --lot LOT --valeur VALEUR
#                      [--devpf-sha SHA] [--dossier CHEMIN] [--journal CHEMIN]
#                      [--session ID] [--tentative] [--annuler-tentative]
#
# Conception : docs/superpowers/specs/2026-11-27-preparation-quotidienne-lot-upstream-design.md

# Script autonome, sans Rails : pas de Time.zone ici.
# rubocop:disable Rails/TimeZone

require 'json'
require 'optparse'
require 'date'
require 'time'
require 'fileutils'

module Catchup
  # preparation : une session tourne (ou a été interrompue) ; pret / partiel / echec : fin de session ;
  # en_cours / rapatrie : le mainteneur a pris le lot en charge.
  VALEURS = ['preparation', 'pret', 'partiel', 'echec', 'en_cours', 'rapatrie'].freeze
  MAX_ECHECS_PAR_COMMIT = 2

  module Etat
    module_function

    # nil si le fichier est absent, vide ou n'est pas un objet JSON : un état abîmé se traite
    # comme une absence d'état. Un fichier qu'on ne peut pas LIRE (droits, répertoire) lève en
    # revanche une erreur : le lanceur doit alors s'arrêter sans toucher au clone.
    def lire(chemin)
      contenu = JSON.parse(File.read(chemin))
      contenu.is_a?(Hash) ? contenu : nil
    rescue Errno::ENOENT, JSON::ParserError
      nil
    end

    # Écriture atomique : un lecteur ne voit jamais un fichier à moitié écrit.
    def ecrire(chemin, etat)
      FileUtils.mkdir_p(File.dirname(chemin))
      temporaire = "#{chemin}.#{Process.pid}.tmp"
      File.write(temporaire, "#{JSON.pretty_generate(etat)}\n")
      File.rename(temporaire, chemin)
    end
  end

  module_function

  # Dit quoi faire ce matin : [:sortir | :preparer | :refaire, raison].
  #   lot            : tag de la prochaine release à intégrer, nil s'il n'y en a pas
  #   etat           : contenu de etat.json, ou nil
  #   devpf_sha      : commit d'origin/devpf figé au début du lancement
  #   fichiers_devpf : fichiers modifiés dans devpf depuis le commit du dossier
  #   fichiers_lot   : fichiers modifiés par la release upstream
  def decider(lot:, etat:, devpf_sha:, fichiers_devpf:, fichiers_lot:, aujourd_hui:)
    return [:sortir, 'aucune release à intégrer'] if lot.nil?
    return [:preparer, 'nouveau lot'] if etat.nil? || etat['lot'] != lot

    valeur = etat['etat']
    return [:sortir, 'lot pris en charge'] if ['en_cours', 'rapatrie'].include?(valeur)

    dossier_present = ['pret', 'partiel'].include?(valeur)
    communs = etat['devpf_sha'] == devpf_sha ? [] : (fichiers_devpf & fichiers_lot)
    return [:sortir, 'dossier en attente'] if dossier_present && communs.empty?

    tentatives = etat['tentatives'] || []
    return [:sortir, "déjà tenté aujourd'hui"] if tentatives.any? { _1['date'] == aujourd_hui.iso8601 }

    if dossier_present
      [:refaire, "devpf a modifié #{communs.size} fichier(s) du lot"]
    elsif tentatives.count { _1['devpf_sha'] == devpf_sha } >= MAX_ECHECS_PAR_COMMIT
      [:sortir, 'deux échecs sur ce lot, en attente du mainteneur']
    else # echec, ou preparation restée en l'état : la session a été interrompue
      [:preparer, 'nouvelle tentative']
    end
  end

  # Met à jour l'état d'un lot. Les champs non fournis sont conservés ; changer de lot repart
  # d'un état vierge. `tentative: true` ajoute une entrée datée à l'historique des tentatives ;
  # `annuler_tentative: true` retire la dernière (session qui n'a rien pu tenter).
  def poser(chemin, lot:, valeur:, devpf_sha: nil, dossier: nil, journal: nil, session: nil, tentative: false, annuler_tentative: false, maintenant: Time.now)
    raise ArgumentError, "valeur inconnue : #{valeur} (attendu : #{VALEURS.join(', ')})" if !VALEURS.include?(valeur)

    etat = Etat.lire(chemin)
    etat = { 'lot' => lot, 'tentatives' => [] } if etat.nil? || etat['lot'] != lot
    etat['etat'] = valeur
    { 'devpf_sha' => devpf_sha, 'dossier' => dossier, 'journal' => journal, 'session_id' => session }
      .each { |cle, v| etat[cle] = v if !v.nil? }
    etat['tentatives'] ||= []
    etat['tentatives'] << { 'date' => maintenant.to_date.iso8601, 'devpf_sha' => etat['devpf_sha'] } if tentative
    etat['tentatives'].pop if annuler_tentative
    etat['maj'] = maintenant.iso8601
    Etat.ecrire(chemin, etat)
    etat
  end

  # --- ligne de commande

  def lire_liste(chemin)
    chemin && File.exist?(chemin) ? File.readlines(chemin, chomp: true).reject(&:empty?) : []
  end

  def prochain_lot(chemin_plan)
    JSON.parse(File.read(chemin_plan)).dig('lots', 0, 'releases', 0, 'tag')
  end

  def cli(argv)
    commande = argv.shift
    o = {}
    OptionParser.new do |p|
      p.on('--plan F') { o[:plan] = _1 }
      p.on('--etat F') { o[:etat] = _1 }
      p.on('--devpf-sha SHA') { o[:devpf_sha] = _1 }
      p.on('--fichiers-devpf F') { o[:fichiers_devpf] = _1 }
      p.on('--fichiers-lot F') { o[:fichiers_lot] = _1 }
      p.on('--lot LOT') { o[:lot] = _1 }
      p.on('--valeur V') { o[:valeur] = _1 }
      p.on('--dossier F') { o[:dossier] = _1 }
      p.on('--journal F') { o[:journal] = _1 }
      p.on('--session ID') { o[:session] = _1 }
      p.on('--tentative') { o[:tentative] = true }
      p.on('--annuler-tentative') { o[:annuler_tentative] = true }
    end.parse!(argv)

    case commande
    when 'decider'
      # --lot vide = aucune release à intégrer ; à défaut de --lot, le lot est lu dans le plan
      lot = o.key?(:lot) ? o[:lot].to_s.strip : prochain_lot(o.fetch(:plan))
      lot = nil if lot.to_s.empty?
      action, raison = decider(lot:, etat: Etat.lire(o.fetch(:etat)),
                               devpf_sha: o.fetch(:devpf_sha), fichiers_devpf: lire_liste(o[:fichiers_devpf]),
                               fichiers_lot: lire_liste(o[:fichiers_lot]), aujourd_hui: Date.today)
      puts "#{action}\t#{raison}"
    when 'etat'
      puts JSON.pretty_generate(Etat.lire(o.fetch(:etat)) || {})
    when 'poser'
      poser(o.fetch(:etat), lot: o.fetch(:lot), valeur: o.fetch(:valeur), devpf_sha: o[:devpf_sha],
            dossier: o[:dossier], journal: o[:journal], session: o[:session], tentative: o[:tentative] || false,
            annuler_tentative: o[:annuler_tentative] || false)
    else
      warn "Commande inconnue : #{commande.inspect}. Attendu : decider, etat ou poser."
      exit 2
    end
  rescue KeyError, ArgumentError, OptionParser::ParseError => e
    warn "catchup.rb #{commande} : #{e.message}"
    exit 2
  rescue SystemCallError => e
    warn "catchup.rb #{commande} : état illisible (#{e.message})"
    exit 3
  end
end

Catchup.cli(ARGV) if $PROGRAM_NAME == __FILE__
# rubocop:enable Rails/TimeZone
