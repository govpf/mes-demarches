# frozen_string_literal: true

# pf: upstream (#12434) ajoute sur instructeurs_procedures deux préférences qui recouvrent l'ancienne
# préférence PF deletion_email_notifications_enabled : instant_email_dossier_expiration (e-mail « dossiers
# bientôt expirés ») et instant_email_dossier_expired (e-mail « dossiers supprimés automatiquement »).
# L'ancien flag PF coupait les deux e-mails : un refus explicite est reporté sur les deux préférences
# upstream. Le défaut (true) ne change rien pour les autres instructeurs.
class BackfillExpirationEmailPreferencesFromDeletionEmailNotifications < ActiveRecord::Migration[7.2]
  def up
    safety_assured do
      execute <<~SQL.squish
        UPDATE instructeurs_procedures
        SET instant_email_dossier_expiration = FALSE,
            instant_email_dossier_expired = FALSE
        WHERE deletion_email_notifications_enabled = FALSE
      SQL
    end
  end

  def down
    # reprise de données : rien à défaire
  end
end
