import 'package:flutter/material.dart';

/// Strings for password confirmation and account deletion (5 languages).
class AccountStrings {
  AccountStrings(this.lang);

  final String lang;

  factory AccountStrings.of(BuildContext context) =>
      AccountStrings(Localizations.localeOf(context).languageCode);

  String _t(String it, String en, String nl, String de, String fr) {
    switch (lang) {
      case 'it':
        return it;
      case 'nl':
        return nl;
      case 'de':
        return de;
      case 'fr':
        return fr;
      default:
        return en;
    }
  }

  String get cancel => _t('Annulla', 'Cancel', 'Annuleren', 'Abbrechen', 'Annuler');
  String get confirm => _t('Conferma', 'Confirm', 'Bevestigen', 'Bestätigen', 'Confirmer');
  String get continueLabel =>
      _t('Continua', 'Continue', 'Doorgaan', 'Weiter', 'Continuer');
  String get passwordLabel =>
      _t('Password', 'Password', 'Wachtwoord', 'Passwort', 'Mot de passe');

  String get currentPasswordTitle => _t(
        'Conferma con la password attuale',
        'Confirm with your current password',
        'Bevestig met je huidige wachtwoord',
        'Mit aktuellem Passwort bestätigen',
        'Confirmez avec votre mot de passe actuel',
      );
  String get currentPasswordBody => _t(
        'Per cambiare email o password inserisci la password attuale.',
        'To change your email or password, enter your current password.',
        'Voer je huidige wachtwoord in om je e-mail of wachtwoord te wijzigen.',
        'Gib dein aktuelles Passwort ein, um E-Mail oder Passwort zu ändern.',
        'Pour changer votre e-mail ou mot de passe, saisissez votre mot de passe actuel.',
      );

  String get deleteTitle => _t(
        'Elimina account',
        'Delete account',
        'Account verwijderen',
        'Konto löschen',
        'Supprimer le compte',
      );
  String get deleteBody => _t(
        'Il tuo account e i dati collegati (profilo, veicoli, conversazioni con l\'assistente, segnalazioni) verranno eliminati definitivamente. L\'operazione non si può annullare. Un eventuale abbonamento su Google Play va annullato separatamente dal Play Store.',
        'Your account and linked data (profile, vehicles, assistant conversations, reports) will be permanently deleted. This cannot be undone. Any Google Play subscription must be cancelled separately in the Play Store.',
        'Je account en gekoppelde gegevens (profiel, voertuigen, assistentgesprekken, meldingen) worden definitief verwijderd. Dit kan niet ongedaan worden gemaakt. Een eventueel Google Play-abonnement moet je apart opzeggen in de Play Store.',
        'Dein Konto und die verknüpften Daten (Profil, Fahrzeuge, Assistenten-Gespräche, Meldungen) werden endgültig gelöscht. Das kann nicht rückgängig gemacht werden. Ein Google-Play-Abo musst du separat im Play Store kündigen.',
        'Votre compte et les données associées (profil, véhicules, conversations avec l\'assistant, signalements) seront supprimés définitivement. Action irréversible. Un éventuel abonnement Google Play doit être résilié séparément dans le Play Store.',
      );
  String get deleteConfirmTitle => _t(
        'Inserisci la password',
        'Enter your password',
        'Voer je wachtwoord in',
        'Passwort eingeben',
        'Saisissez votre mot de passe',
      );
  String get deleteConfirmBody => _t(
        'Ultimo passaggio: conferma con la tua password per eliminare l\'account.',
        'Last step: confirm with your password to delete the account.',
        'Laatste stap: bevestig met je wachtwoord om het account te verwijderen.',
        'Letzter Schritt: Bestätige mit deinem Passwort, um das Konto zu löschen.',
        'Dernière étape : confirmez avec votre mot de passe pour supprimer le compte.',
      );
  String get deleteAction => _t(
        'Elimina definitivamente',
        'Delete permanently',
        'Definitief verwijderen',
        'Endgültig löschen',
        'Supprimer définitivement',
      );
}
