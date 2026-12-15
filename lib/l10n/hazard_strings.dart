import 'package:flutter/material.dart';

import '../models/hazard_report.dart';

class HazardStrings {
  HazardStrings(this.lang);

  final String lang;

  factory HazardStrings.of(BuildContext context) {
    return HazardStrings(Localizations.localeOf(context).languageCode);
  }

  bool get _it => lang == 'it';
  bool get _nl => lang == 'nl';
  bool get _de => lang == 'de';
  bool get _fr => lang == 'fr';

  String get report =>
      _it ? 'Segnala' : _nl ? 'Meld' : _de ? 'Melden' : _fr ? 'Signaler' : 'Report';

  String get reportTitle => _it
      ? 'Segnala sulla strada'
      : _nl
          ? 'Melding op de weg'
          : _de
              ? 'Auf der Straße melden'
              : _fr
                  ? 'Signaler sur la route'
                  : 'Report on the road';

  String get noteHint => _it
      ? 'Nota breve (facoltativa)'
      : _nl
          ? 'Korte toelichting (optioneel)'
          : 'Short note (optional)';

  String get send =>
      _it ? 'Invia' : _nl ? 'Verstuur' : _de ? 'Senden' : _fr ? 'Envoyer' : 'Send';

  String get stillThere => _it
      ? 'È ancora lì'
      : _nl
          ? 'Staat er nog'
          : _de
              ? 'Ist noch da'
              : _fr
                  ? 'Toujours là'
                  : 'Still there';

  String get gone => _it
      ? 'Non c\'è più'
      : _nl
          ? 'Is weg'
          : _de
              ? 'Ist weg'
              : _fr
                  ? 'Plus là'
                  : 'Gone';

  String get doesNotExist => _it
      ? 'Non esiste'
      : _nl
          ? 'Bestaat niet'
          : _de
              ? 'Existiert nicht'
              : _fr
                  ? 'N\'existe pas'
                  : 'Does not exist';

  String get nearbyFeed => _it
      ? 'Segnalazioni vicine'
      : _nl
          ? 'Meldingen in de buurt'
          : _de
              ? 'Meldungen in der Nähe'
              : _fr
                  ? 'Signalements à proximité'
                  : 'Nearby reports';

  String get commentHint => _it
      ? 'Un rigo per gli altri conducenti'
      : _nl
          ? 'Eén regel voor andere bestuurders'
          : 'One line for other drivers';

  String get commentSend =>
      _it ? 'Invia' : _nl ? 'Stuur' : _de ? 'Senden' : _fr ? 'Envoyer' : 'Send';

  String get aDriver => _it
      ? 'Un conducente'
      : _nl
          ? 'Een bestuurder'
          : _de
              ? 'Ein Fahrer'
              : _fr
                  ? 'Un conducteur'
                  : 'A driver';

  String get noReports => _it
      ? 'Nessuna segnalazione vicina'
      : _nl
          ? 'Geen meldingen in de buurt'
          : 'No nearby reports';

  String get reported => _it
      ? 'Segnalazione inviata'
      : _nl
          ? 'Melding verstuurd'
          : 'Report sent';

  String get needLocation => _it
      ? 'Serve la posizione per segnalare'
      : _nl
          ? 'Locatie nodig om te melden'
          : 'Location needed to report';

  /// Why a report was not accepted ([status] is the HTTP code, if any).
  String reportFailed(String? status) {
    if (status == '429') {
      return _it
          ? 'Troppe segnalazioni, riprova più tardi'
          : _nl
              ? 'Te veel meldingen, probeer het later opnieuw'
              : 'Too many reports, try again later';
    }
    if (status == '409') {
      return _it
          ? 'Altri conducenti hanno indicato che non esiste'
          : _nl
              ? 'Andere bestuurders gaven aan dat dit niet bestaat'
              : 'Other drivers marked this as not there';
    }
    return _it
        ? 'Segnalazione non inviata, controlla la connessione'
        : _nl
            ? 'Melding niet verstuurd, controleer je verbinding'
            : 'Report not sent, check your connection';
  }

  String get tripNotificationTitle => _it
      ? 'Navigazione in corso'
      : _nl
          ? 'Navigatie actief'
          : _de
              ? 'Navigation läuft'
              : _fr
                  ? 'Navigation en cours'
                  : 'Navigation in progress';

  String get tripNotificationText => _it
      ? 'MilieuAlert usa la posizione per guidarti. Termina il viaggio per fermarla.'
      : _nl
          ? 'MilieuAlert gebruikt je locatie om je te leiden. Stop de rit om dit te beëindigen.'
          : _de
              ? 'MilieuAlert nutzt deinen Standort zur Führung. Beende die Fahrt, um dies zu stoppen.'
              : _fr
                  ? 'MilieuAlert utilise votre position pour vous guider. Terminez le trajet pour l’arrêter.'
                  : 'MilieuAlert uses your location to guide you. End the trip to stop it.';

  String get tripChannelName => _it
      ? 'Navigazione'
      : _nl
          ? 'Navigatie'
          : 'Navigation';

  String get pushTitle => _it
      ? 'Avvisi ad app chiusa'
      : _nl
          ? 'Meldingen als de app dicht is'
          : 'Alerts when the app is closed';

  String get pushBody => _it
      ? 'Ricevi le segnalazioni entro 10 km dall’ultima zona. Uscendo dall’app salviamo sul server la posizione approssimata (circa 1 km) per 12 ore. Spegnendo, la cancelliamo.'
      : _nl
          ? 'Ontvang meldingen binnen 10 km van je laatste gebied. Bij het verlaten van de app bewaren we je locatie bij benadering (ongeveer 1 km) 12 uur op de server. Uitzetten wist die.'
          : 'Get reports within 10 km of your last area. When you leave the app we keep your approximate location (about 1 km) on our server for 12 hours. Switching off deletes it.';

  String pushProblem(String problem) {
    switch (problem) {
      case 'permission':
        return _it
            ? 'Consenti le notifiche nelle impostazioni del telefono'
            : _nl
                ? 'Sta meldingen toe in de telefooninstellingen'
                : 'Allow notifications in your phone settings';
      case 'location':
        return _it
            ? 'Serve prima la posizione: apri la mappa e riprova'
            : _nl
                ? 'Eerst is je locatie nodig: open de kaart en probeer opnieuw'
                : 'Location needed first: open the map and try again';
      default:
        return _it
            ? 'Servizio non disponibile, riprova più tardi'
            : _nl
                ? 'Dienst niet beschikbaar, probeer het later opnieuw'
                : 'Service unavailable, try again later';
    }
  }

  String get toggle3d => '3D';
  String get toggle2d => '2D';

  String get compassNorthUp => _it
      ? 'Nord in alto'
      : _nl
          ? 'Noorden boven'
          : _de
              ? 'Norden oben'
              : _fr
                  ? 'Nord en haut'
                  : 'North up';

  String get compassHeadingUp => _it
      ? 'Direzione di marcia'
      : _nl
          ? 'Richting omhoog'
          : _de
              ? 'Fahrtrichtung oben'
              : _fr
                  ? 'Cap en haut'
                  : 'Heading up';

  String label(HazardType type) {
    switch (type) {
      case HazardType.cameraFixed:
        return _it
            ? 'Autovelox fisso'
            : _nl
                ? 'Vaste flitser'
                : _de
                    ? 'Blitzer fest'
                    : _fr
                        ? 'Radar fixe'
                        : 'Fixed speed camera';
      case HazardType.cameraMobile:
        return _it
            ? 'Autovelox mobile / non in mappa'
            : _nl
                ? 'Mobiele flitser / niet op de kaart'
                : _de
                    ? 'Mobiler Blitzer / nicht auf der Karte'
                    : _fr
                        ? 'Radar mobile / hors carte'
                        : 'Mobile camera / not on official map';
      case HazardType.accident:
        return _it
            ? 'Incidente'
            : _nl
                ? 'Ongeval'
                : _de
                    ? 'Unfall'
                    : _fr
                        ? 'Accident'
                        : 'Accident';
      case HazardType.jam:
        return _it
            ? 'Coda'
            : _nl
                ? 'File'
                : _de
                    ? 'Stau'
                    : _fr
                        ? 'Bouchon'
                        : 'Traffic jam';
      case HazardType.police:
        return _it
            ? 'Polizia'
            : _nl
                ? 'Politie'
                : _de
                    ? 'Polizei'
                    : _fr
                        ? 'Police'
                        : 'Police';
      case HazardType.roadClosed:
        return _it
            ? 'Strada chiusa'
            : _nl
                ? 'Weg afgesloten'
                : _de
                    ? 'Straße gesperrt'
                    : _fr
                        ? 'Route fermée'
                        : 'Road closed';
      case HazardType.lezExtra:
        return _it
            ? 'Zona ambientale extra'
            : _nl
                ? 'Extra milieuzone'
                : _de
                    ? 'Extra Umweltzone'
                    : _fr
                        ? 'Zone environnementale extra'
                        : 'Extra environmental zone';
    }
  }

  String bannerTitle(HazardType type, String distance) {
    switch (type) {
      case HazardType.cameraFixed:
      case HazardType.cameraMobile:
        return _it
            ? 'Autovelox tra $distance'
            : _nl
                ? 'Flitser over $distance'
                : _de
                    ? 'Blitzer in $distance'
                    : _fr
                        ? 'Radar dans $distance'
                        : 'Speed camera in $distance';
      case HazardType.accident:
        return _it
            ? 'Incidente tra $distance'
            : _nl
                ? 'Ongeval over $distance'
                : 'Accident in $distance';
      case HazardType.jam:
        return _it
            ? 'Coda tra $distance'
            : _nl
                ? 'File over $distance'
                : 'Jam in $distance';
      case HazardType.police:
        return _it
            ? 'Polizia tra $distance'
            : _nl
                ? 'Politie over $distance'
                : 'Police in $distance';
      case HazardType.roadClosed:
        return _it
            ? 'Strada chiusa tra $distance'
            : _nl
                ? 'Weg afgesloten over $distance'
                : 'Road closed in $distance';
      case HazardType.lezExtra:
        return _it
            ? 'Zona ambientale extra tra $distance'
            : _nl
                ? 'Extra milieuzone over $distance'
                : 'Extra LEZ in $distance';
    }
  }

  String timeAgo(DateTime at) {
    final sec = DateTime.now().difference(at).inSeconds;
    if (sec < 60) {
      return _it ? 'adesso' : _nl ? 'nu' : 'just now';
    }
    final min = (sec / 60).floor();
    if (min < 60) {
      return _it
          ? '$min min fa'
          : _nl
              ? '$min min geleden'
              : '$min min ago';
    }
    final h = (min / 60).floor();
    return _it ? '$h h fa' : _nl ? '$h u geleden' : '$h h ago';
  }

  String unofficialHint(HazardType type) {
    if (type == HazardType.cameraMobile) {
      return _it
          ? 'Segnalato da conducenti, non in mappa ufficiale'
          : _nl
              ? 'Gemeld door bestuurders, niet op de officiële kaart'
              : 'Reported by drivers, not on the official map';
    }
    if (type == HazardType.cameraFixed) {
      return _it
          ? 'Autovelox confermato dalla community'
          : 'Community-confirmed speed camera';
    }
    return '';
  }
}
