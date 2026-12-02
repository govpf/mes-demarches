# frozen_string_literal: true

# Tests de catchup.rb. Lancement : ruby .claude/scripts/catchup/catchup_test.rb
# Script autonome, sans Rails : pas de Time.zone ici.
# rubocop:disable Rails/TimeZone
require 'minitest/autorun'
require 'tmpdir'
require 'json'
require 'date'
require 'open3'
require_relative 'catchup'

class CatchupTest < Minitest::Test
  AUJOURD_HUI = Date.new(2026, 12, 2)
  SCRIPT = File.expand_path('catchup.rb', __dir__)

  def setup
    @dir = Dir.mktmpdir('catchup')
    @chemin = File.join(@dir, 'etat.json')
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  def decider(etat:, lot: 'L', devpf_sha: 'aaa', fichiers_devpf: [], fichiers_lot: [], aujourd_hui: AUJOURD_HUI)
    Catchup.decider(lot:, etat:, devpf_sha:, fichiers_devpf:, fichiers_lot:, aujourd_hui:)
  end

  def etat(valeur, tentatives: [], devpf_sha: 'aaa', lot: 'L')
    { 'lot' => lot, 'etat' => valeur, 'devpf_sha' => devpf_sha, 'tentatives' => tentatives }
  end

  # --- Etat.lire / Etat.ecrire

  def test_etat_absent_est_lu_comme_nil
    assert_nil Catchup::Etat.lire(@chemin)
  end

  def test_etat_corrompu_est_lu_comme_absent
    File.write(@chemin, '{pas du json')
    assert_nil Catchup::Etat.lire(@chemin)
  end

  def test_etat_vide_est_lu_comme_absent
    File.write(@chemin, '')
    assert_nil Catchup::Etat.lire(@chemin)
  end

  def test_etat_qui_n_est_pas_un_objet_est_lu_comme_absent
    File.write(@chemin, '[1, 2]')
    assert_nil Catchup::Etat.lire(@chemin)
  end

  # Un état qu'on ne peut pas lire (droits, répertoire) n'est PAS une absence d'état : le
  # prendre pour tel ferait écraser un lot en cours d'arbitrage. L'erreur remonte.
  def test_etat_illisible_leve_une_erreur
    assert_raises(SystemCallError) { Catchup::Etat.lire(@dir) } # un répertoire : Errno::EISDIR
  end

  def test_cli_etat_illisible_sort_en_erreur_sans_trace
    sortie, statut = cli('etat', '--etat', @dir)
    refute statut.success?
    assert_match(/état illisible/, sortie)
    refute_match(/catchup\.rb:\d+:in/, sortie)
  end

  def test_ecrire_puis_lire_rend_le_meme_etat
    Catchup::Etat.ecrire(@chemin, etat('pret'))
    assert_equal etat('pret'), Catchup::Etat.lire(@chemin)
  end

  def test_ecrire_est_atomique
    Catchup::Etat.ecrire(@chemin, etat('pret'))
    assert_equal ['etat.json'], Dir.children(@dir)
    assert_kind_of Hash, JSON.parse(File.read(@chemin))
  end

  # --- decider, une règle par test

  def test_regle_1_aucune_release
    assert_equal [:sortir, 'aucune release à intégrer'], decider(lot: nil, etat: nil)
  end

  def test_regle_2_pas_d_etat
    assert_equal [:preparer, 'nouveau lot'], decider(etat: nil)
  end

  def test_regle_2_etat_d_un_autre_lot
    assert_equal [:preparer, 'nouveau lot'], decider(etat: etat('en_cours', lot: 'ancien'))
  end

  def test_regle_3_lot_pris_en_charge
    ['en_cours', 'rapatrie'].each do |valeur|
      assert_equal [:sortir, 'lot pris en charge'], decider(etat: etat(valeur), devpf_sha: 'bbb')
    end
  end

  def test_regle_4_dossier_en_attente_quand_devpf_n_a_pas_bouge
    ['pret', 'partiel'].each do |valeur|
      assert_equal [:sortir, 'dossier en attente'], decider(etat: etat(valeur))
    end
  end

  def test_devpf_avance_sans_toucher_au_lot_ne_perime_pas
    action, = decider(etat: etat('pret'), devpf_sha: 'bbb',
                      fichiers_devpf: ['app/models/a.rb'], fichiers_lot: ['app/models/b.rb'])
    assert_equal :sortir, action
  end

  def test_devpf_touche_un_fichier_du_lot_perime_le_dossier
    action, raison = decider(etat: etat('pret'), devpf_sha: 'bbb',
                             fichiers_devpf: ['app/models/b.rb'], fichiers_lot: ['app/models/b.rb'])
    assert_equal :refaire, action
    assert_match(/1 fichier/, raison)
  end

  def test_regle_5_dossier_perime_mais_deja_tente_aujourd_hui
    tentatives = [{ 'date' => AUJOURD_HUI.iso8601, 'devpf_sha' => 'aaa' }]
    action, raison = decider(etat: etat('partiel', tentatives:), devpf_sha: 'bbb',
                             fichiers_devpf: ['x.rb'], fichiers_lot: ['x.rb'])
    assert_equal [:sortir, "déjà tenté aujourd'hui"], [action, raison]
  end

  def test_regle_5_echec_deja_tente_aujourd_hui
    tentatives = [{ 'date' => AUJOURD_HUI.iso8601, 'devpf_sha' => 'aaa' }]
    assert_equal [:sortir, "déjà tenté aujourd'hui"], decider(etat: etat('echec', tentatives:))
  end

  def test_regle_6_deux_echecs_sur_le_meme_commit
    tentatives = [
      { 'date' => '2026-11-30', 'devpf_sha' => 'aaa' },
      { 'date' => '2026-12-01', 'devpf_sha' => 'aaa' },
    ]
    action, raison = decider(etat: etat('echec', tentatives:))
    assert_equal :sortir, action
    assert_match(/deux échecs/, raison)
  end

  def test_regle_7_echec_d_hier_sur_un_autre_commit_est_retente
    tentatives = [
      { 'date' => '2026-11-30', 'devpf_sha' => 'zzz' },
      { 'date' => '2026-12-01', 'devpf_sha' => 'zzz' },
    ]
    assert_equal [:preparer, 'nouvelle tentative'], decider(etat: etat('echec', tentatives:, devpf_sha: 'zzz'), devpf_sha: 'aaa')
  end

  def test_regle_7_un_seul_echec_est_retente_le_lendemain
    tentatives = [{ 'date' => '2026-12-01', 'devpf_sha' => 'aaa' }]
    assert_equal [:preparer, 'nouvelle tentative'], decider(etat: etat('echec', tentatives:))
  end

  # Une session lancée dont l'état est resté « preparation » a été interrompue (poste éteint,
  # durée dépassée) : elle compte comme une tentative échouée.
  def test_preparation_interrompue_aujourd_hui_n_est_pas_relancee
    tentatives = [{ 'date' => AUJOURD_HUI.iso8601, 'devpf_sha' => 'aaa' }]
    assert_equal [:sortir, "déjà tenté aujourd'hui"], decider(etat: etat('preparation', tentatives:))
  end

  def test_preparation_interrompue_hier_est_retentee
    tentatives = [{ 'date' => '2026-12-01', 'devpf_sha' => 'aaa' }]
    assert_equal [:preparer, 'nouvelle tentative'], decider(etat: etat('preparation', tentatives:))
  end

  def test_deux_preparations_interrompues_sur_le_meme_commit_arretent_les_tentatives
    tentatives = [{ 'date' => '2026-11-30', 'devpf_sha' => 'aaa' }, { 'date' => '2026-12-01', 'devpf_sha' => 'aaa' }]
    action, = decider(etat: etat('preparation', tentatives:))
    assert_equal :sortir, action
  end

  # Un lot « pris en charge » dont la release a depuis été intégrée ne bloque pas la suite.
  def test_lot_en_cours_abandonne_ne_bloque_pas_la_release_suivante
    assert_equal [:preparer, 'nouveau lot'], decider(lot: 'suivant', etat: etat('en_cours', lot: 'L'))
  end

  # --- poser

  def test_poser_cree_l_etat_et_horodate
    Catchup.poser(@chemin, lot: 'L', valeur: 'pret', devpf_sha: 'aaa', dossier: '/d.md', maintenant: Time.new(2026, 12, 2, 7, 41))
    lu = Catchup::Etat.lire(@chemin)
    assert_equal ['L', 'pret', 'aaa', '/d.md'], lu.values_at('lot', 'etat', 'devpf_sha', 'dossier')
    assert_match(/\A2026-12-02T07:41/, lu['maj'])
  end

  def test_poser_tentative_ajoute_une_entree_datee_et_conserve_les_precedentes
    Catchup.poser(@chemin, lot: 'L', valeur: 'echec', devpf_sha: 'aaa', tentative: true, maintenant: Time.new(2026, 12, 1, 7))
    Catchup.poser(@chemin, lot: 'L', valeur: 'echec', devpf_sha: 'bbb', tentative: true, maintenant: Time.new(2026, 12, 2, 7))
    assert_equal [{ 'date' => '2026-12-01', 'devpf_sha' => 'aaa' }, { 'date' => '2026-12-02', 'devpf_sha' => 'bbb' }],
      Catchup::Etat.lire(@chemin)['tentatives']
  end

  def test_poser_sans_tentative_conserve_les_champs_non_fournis
    Catchup.poser(@chemin, lot: 'L', valeur: 'pret', devpf_sha: 'aaa', dossier: '/d.md', session: 'sid', tentative: true)
    Catchup.poser(@chemin, lot: 'L', valeur: 'en_cours')
    lu = Catchup::Etat.lire(@chemin)
    assert_equal ['en_cours', 'aaa', '/d.md', 'sid'], lu.values_at('etat', 'devpf_sha', 'dossier', 'session_id')
    assert_equal 1, lu['tentatives'].size
  end

  def test_poser_sur_un_nouveau_lot_remet_les_tentatives_a_zero
    Catchup.poser(@chemin, lot: 'ancien', valeur: 'echec', devpf_sha: 'aaa', dossier: '/ancien.md', tentative: true)
    Catchup.poser(@chemin, lot: 'L', valeur: 'pret', devpf_sha: 'bbb')
    lu = Catchup::Etat.lire(@chemin)
    assert_equal [], lu['tentatives']
    assert_nil lu['dossier']
  end

  # Une session arrêtée par la limite d'utilisation du compte n'a rien tenté : elle ne doit
  # ni compter dans les deux échecs, ni empêcher un nouvel essai au créneau suivant.
  def test_annuler_tentative_retire_la_derniere_et_permet_de_reessayer_le_jour_meme
    maintenant = Time.new(2026, 12, 2, 7)
    Catchup.poser(@chemin, lot: 'L', valeur: 'preparation', devpf_sha: 'aaa', tentative: true, maintenant: Time.new(2026, 12, 1, 7))
    Catchup.poser(@chemin, lot: 'L', valeur: 'preparation', devpf_sha: 'aaa', tentative: true, maintenant:)
    Catchup.poser(@chemin, lot: 'L', valeur: 'echec', annuler_tentative: true, maintenant:)
    lu = Catchup::Etat.lire(@chemin)
    assert_equal [{ 'date' => '2026-12-01', 'devpf_sha' => 'aaa' }], lu['tentatives']
    assert_equal [:preparer, 'nouvelle tentative'], decider(etat: lu, aujourd_hui: Date.new(2026, 12, 2))
  end

  def test_annuler_tentative_sans_tentative_ne_plante_pas
    Catchup.poser(@chemin, lot: 'L', valeur: 'echec', annuler_tentative: true)
    assert_equal [], Catchup::Etat.lire(@chemin)['tentatives']
  end

  def test_cli_poser_annuler_tentative
    cli('poser', '--etat', @chemin, '--lot', 'L', '--valeur', 'preparation', '--tentative')
    _, statut = cli('poser', '--etat', @chemin, '--lot', 'L', '--valeur', 'echec', '--annuler-tentative')
    assert statut.success?
    assert_equal [], Catchup::Etat.lire(@chemin)['tentatives']
  end

  def test_poser_refuse_une_valeur_inconnue
    assert_raises(ArgumentError) { Catchup.poser(@chemin, lot: 'L', valeur: 'fini') }
  end

  # --- ligne de commande

  def cli(*args)
    Open3.capture2e('ruby', SCRIPT, *args)
  end

  def test_cli_etat_sans_fichier_imprime_un_objet_vide
    sortie, statut = cli('etat', '--etat', @chemin)
    assert statut.success?
    assert_equal({}, JSON.parse(sortie))
  end

  def test_cli_poser_puis_etat
    _, statut = cli('poser', '--etat', @chemin, '--lot', 'L', '--valeur', 'pret', '--devpf-sha', 'aaa', '--tentative')
    assert statut.success?
    sortie, = cli('etat', '--etat', @chemin)
    assert_equal 'pret', JSON.parse(sortie)['etat']
  end

  def test_cli_decider_lit_le_plan_et_les_listes_de_fichiers
    plan = File.join(@dir, 'plan.json')
    File.write(plan, JSON.generate(lots: [{ releases: [{ tag: '2026-01-07-01' }] }]))
    f_devpf = File.join(@dir, 'devpf.txt')
    f_lot = File.join(@dir, 'lot.txt')
    File.write(f_devpf, "app/a.rb\napp/b.rb\n")
    File.write(f_lot, "app/b.rb\n")
    Catchup::Etat.ecrire(@chemin, etat('pret', lot: '2026-01-07-01'))

    sortie, statut = cli('decider', '--plan', plan, '--etat', @chemin, '--devpf-sha', 'bbb',
                         '--fichiers-devpf', f_devpf, '--fichiers-lot', f_lot)
    assert statut.success?
    assert_equal "refaire\tdevpf a modifié 1 fichier(s) du lot", sortie.chomp
  end

  def test_cli_decider_accepte_le_lot_directement
    sortie, statut = cli('decider', '--lot', '2026-01-07-01', '--etat', @chemin, '--devpf-sha', 'aaa')
    assert statut.success?
    assert_equal "preparer\tnouveau lot", sortie.chomp
  end

  def test_cli_decider_lot_vide_signifie_aucune_release
    sortie, statut = cli('decider', '--lot', '', '--etat', @chemin, '--devpf-sha', 'aaa')
    assert statut.success?
    assert_equal "sortir\taucune release à intégrer", sortie.chomp
  end

  def test_cli_poser_accepte_preparation
    _, statut = cli('poser', '--etat', @chemin, '--lot', 'L', '--valeur', 'preparation', '--tentative')
    assert statut.success?
    assert_equal 'preparation', Catchup::Etat.lire(@chemin)['etat']
  end

  def test_cli_decider_plan_sans_lot
    plan = File.join(@dir, 'plan.json')
    File.write(plan, JSON.generate(lots: []))
    sortie, statut = cli('decider', '--plan', plan, '--etat', @chemin, '--devpf-sha', 'aaa')
    assert statut.success?
    assert_equal "sortir\taucune release à intégrer", sortie.chomp
  end

  def test_cli_commande_inconnue_sort_en_erreur
    _, statut = cli('nimporte')
    refute statut.success?
  end
end
# rubocop:enable Rails/TimeZone
