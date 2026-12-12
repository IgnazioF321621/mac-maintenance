# Pulizia Mac

Un'app per macOS che analizza il Mac e mostra cosa occupa spazio: doppioni, file grandi e vecchi, cache, residui di app disinstallate e app poco usate.

**Questa prima versione legge soltanto.** Non cancella, non sposta e non modifica nessun file. Le funzioni di pulizia arriveranno dopo, e saranno sempre reversibili (Cestino o cartella di quarantena, con registro per ripristinare).

Requisiti: Mac con chip Apple (M1 o successivi), macOS 14 o più recente.

---

## Come scaricare e aprire l'app (passo passo)

### 1. Scarica l'app
1. Apri questa pagina del progetto su GitHub (devi aver fatto l'accesso).
2. Sulla destra, sotto **Releases**, clicca **Pulizia Mac – ultima versione**.
3. In fondo, nella sezione **Assets**, clicca **PuliziaMac.zip**.
4. Safari scarica il file e di solito lo estrae da solo: nella cartella **Download** troverai **Pulizia Mac** (con l'icona di un'app). Se trovi solo lo .zip, fai doppio clic per estrarlo.

### 2. Spostala in Applicazioni
Trascina **Pulizia Mac** dalla cartella Download alla cartella **Applicazioni** (nel Finder, barra laterale a sinistra).

### 3. Il primo avvio (una sola volta)
L'app non è firmata con un certificato Apple a pagamento, quindi macOS al primo avvio la blocca per prudenza. È normale. Per aprirla:

1. Fai doppio clic su **Pulizia Mac**. Comparirà un avviso del tipo *"Apple non può verificare…"*. Clicca **Fine** (non "Sposta nel Cestino").
2. Apri **Impostazioni di Sistema** → **Privacy e sicurezza**.
3. Scorri in fondo alla pagina: vedrai una riga su "Pulizia Mac" con il pulsante **Apri comunque**. Cliccalo.
4. Inserisci la password del Mac (o usa Touch ID) e conferma con **Apri**.

Dalle volte successive si apre normalmente con un doppio clic.

### 4. Usarla
1. Clicca **Avvia analisi** (in alto a destra o al centro).
2. macOS potrebbe chiedere il permesso di accedere a Scrivania, Documenti e Download: rispondi **Consenti**.
3. Aspetta la fine (da qualche minuto a una decina, dipende da quanti file hai). Puoi interrompere quando vuoi.
4. Guarda le sezioni a sinistra. Con l'icona 🔍 accanto a ogni elemento lo vedi nel Finder.

**Facoltativo:** per vedere anche Cestino e backup di iPhone, attiva l'"Accesso completo al disco" seguendo la sezione **Sicurezza e permessi** dell'app.

---

## Regole di sicurezza
- Nessuna cancellazione o modifica di file in questa versione.
- Mai cartelle di sistema di macOS, mai il Portachiavi.
- Mai la libreria di Foto: per le foto doppie si usa l'album **Duplicati** dell'app Foto.
- I file di iCloud non scaricati sul Mac vengono saltati: l'analisi non scarica nulla.

## Per chi sviluppa
- Codice SwiftUI in `Sources/MacPulizia`, pacchetto Swift (`Package.swift`), nessun progetto Xcode.
- La compilazione avviene su GitHub Actions (`.github/workflows/build.yml`) tramite `scripts/make-app.sh`. Ogni unione in `main` pubblica la release **ultima-versione**.
