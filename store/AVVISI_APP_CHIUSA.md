# Avvisi delle segnalazioni ad app chiusa (notifiche push)

Stato: **codice pronto (1.0.13), spento**. Scelta l'opzione A (ultima zona nota, 10 km, 12 ore).
Manca il progetto Firebase, che deve creare il titolare; poi server da pubblicare e app da ricompilare.
Senza `google-services.json` l'interruttore nelle impostazioni resta nascosto; senza
`FIREBASE_SERVICE_ACCOUNT` il server non salva né invia nulla.

## Cosa serve da te

1. Su https://console.firebase.google.com creare il progetto `MilieuAlert` (Google Analytics non necessario).
2. Aggiungere un'app Android con nome pacchetto `com.milieuzone.milieu_alert`.
3. Scaricare `google-services.json` e copiarlo in `android/app/`.
4. In *Impostazioni progetto → Account di servizio* generare la chiave privata e inserirla
   **solo** nelle variabili di Railway come `FIREBASE_SERVICE_ACCOUNT` (mai nel repository o in chat).

## Dopo la configurazione

1. Pubblicare il server (Railway) e controllare che `POST /api/push/register` non risponda 503.
2. Ricompilare l'app, installarla su due telefoni, attivare l'opzione sul primo e chiuderlo.
3. Inviare una segnalazione dal secondo, vicino: deve arrivare la notifica.
4. Aggiornare in Play Console il modulo *Sicurezza dei dati* (vedi `play-listing/DATA_SAFETY.md`).
