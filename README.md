# Neatnik (ex Pulizia Mac)

Un'app per macOS che analizza il Mac e mostra cosa occupa spazio: doppioni, file grandi e vecchi, cache, residui di app disinstallate e app poco usate.

**Niente si tocca senza la tua conferma, e tutto è reversibile.** L'analisi legge soltanto. Poi scegli con le caselle cosa togliere, controlli l'elenco in una finestra di revisione, e gli elementi vanno nel **Cestino** (mai eliminati definitivamente). La sezione **Cronologia e ripristino** li rimette al loro posto con un clic, finché non svuoti il Cestino.

Requisiti: Mac Intel o con chip Apple, macOS 14 o più recente.

---

## Come scaricare e aprire l'app (passo passo)

### 1. Scarica l'app
1. Apri questa pagina del progetto su GitHub (devi aver fatto l'accesso).
2. Sulla destra, sotto **Releases**, clicca **Neatnik – ultima versione**.
3. In fondo, nella sezione **Assets**, clicca **Neatnik.zip**.
4. Safari scarica il file e di solito lo estrae da solo: nella cartella **Download** troverai **Neatnik** (con l'icona di un'app). Se trovi solo lo .zip, fai doppio clic per estrarlo.

### 2. Spostala in Applicazioni
Trascina **Neatnik** dalla cartella Download alla cartella **Applicazioni** (nel Finder, barra laterale a sinistra).

### 3. Il primo avvio (una sola volta)
L'app non è firmata con un certificato Apple a pagamento, quindi macOS al primo avvio la blocca per prudenza. È normale. Per aprirla:

1. Fai doppio clic su **Neatnik**. Comparirà un avviso del tipo *"Apple non può verificare…"*. Clicca **Fine** (non "Sposta nel Cestino").
2. Apri **Impostazioni di Sistema** → **Privacy e sicurezza**.
3. Scorri in fondo alla pagina: vedrai una riga su "Neatnik" con il pulsante **Apri comunque**. Cliccalo.
4. Inserisci la password del Mac (o usa Touch ID) e conferma con **Apri**.

Dalle volte successive si apre normalmente con un doppio clic.

### 4. Usarla
1. Clicca **Avvia analisi** (in alto a destra o al centro).
2. macOS potrebbe chiedere il permesso di accedere a Scrivania, Documenti e Download: rispondi **Consenti**.
3. Aspetta la fine (da qualche minuto a una decina, dipende da quanti file hai). Puoi interrompere quando vuoi.
4. Guarda le sezioni a sinistra. Con l'icona 🔍 accanto a ogni elemento lo vedi nel Finder.

### 5. Pulire (quando vuoi)
Ogni sezione mostra **un passo alla volta**: un titolo, un pulsante principale e, se servono, delle righe che si aprono con un clic.
1. Nei Doppioni basta **Controlla e togli le copie**: ne resta sempre una, la migliore. Se preferisci guardarli, c'è **Preferisco scegliere io, uno per uno**. Nelle altre sezioni spunta ciò che vuoi togliere e usa la barra che compare in basso.
2. Leggi l'elenco: per ogni elemento c'è il motivo per cui è segnalato. Togli la spunta a ciò che vuoi tenere.
3. Se l'app ti avvisa che non hai un backup Time Machine recente, fallo prima.
4. Spunta «Ho controllato l'elenco…» e conferma: va tutto nel Cestino.
5. Per tornare indietro: sezione **Cronologia e ripristino** → **Rimetti com'era**.
6. Lo spazio si libera quando svuoti il Cestino: aspetta qualche giorno di uso normale prima di farlo.

### 6. Riordinare per argomenti (sezione «Organizza»)
1. Lascia scelto **Tutte → Documenti** (archivio unico) e clicca **Prepara la proposta**. L'app raccoglie i file sparsi di Download, Scrivania e Documenti, più quelli già messi per argomento nei riordini precedenti, e propone dove metterli dentro Documenti. Tutto resta sul Mac.
2. Se ti fai aiutare da Claude, l'app ti guida: copi la frase pronta, la incolli nella chat e, quando Claude ha finito, carichi la sua proposta. Oppure **Vai avanti senza Claude**.
3. Apri la riga **Cartelle che hai già** e scegli per ogni cartella di Download e Scrivania se **smistarla** (ogni file nel suo argomento) o spostarla **intera** (progetti, corsi, esportazioni).
4. Apri la riga **File simili** e scegli quale file tenere per ogni gruppo (o «Tienili tutti»): gli altri vanno nel Cestino.
5. Apri le cartelle che vuoi controllare e togli la spunta ai file da lasciare dove sono.
6. Clicca **Guarda l'anteprima animata**: vedi i file volare da Download, Scrivania e Documenti nelle cartelle per argomento. È solo una simulazione, non si sposta niente. Se ti convince, clicca **Fallo davvero** (oppure **Sposta** nella pagina): la stessa animazione segue gli spostamenti veri, uno per uno. Con **Vai veloce** si accorcia l'attesa. Gli argomenti uguali si uniscono e nessun file viene sovrascritto.
7. Per annullare: **Cronologia e ripristino** → **Rimetti com'era**.

Puoi anche riordinare una sola cartella (Download, Scrivania o Documenti): in quel caso le sottocartelle si creano dentro la cartella stessa.

### 7. Rinominare i file con un criterio unico (sezione «Rinomina»)
1. Scegli **Download**, **Scrivania**, **Documenti** oppure **Altra cartella o file…** (puoi scegliere anche solo alcuni file). In **Opzioni** c'è **Anche le sottocartelle**.
2. Clicca **Prepara i nomi**. Ogni file prende il nome **[Ente] AAAA-MM Descrizione**, per esempio «[Enel] 2026-03 Bolletta luce.pdf». Senza ente, niente parentesi. La data è quella del documento: dal nome, dalla foto o dal PDF, altrimenti dalla creazione.
3. Per nomi più precisi fatti aiutare da Claude: l'app ti dà la frase da incollare in chat e poi carica i nomi. Oppure **Vai avanti senza Claude**.
4. Con la matita correggi descrizione, ente e la parola dopo la data (es. «saldo»: il pagamento sta subito dopo la sua bolletta); togli la spunta ai file da lasciare come sono. Poi **Rinomina**.
- File senza estensione (es. «Ginevra - CI Fronte»): l'app riconosce dal contenuto foto, PDF, video e audio e aggiunge l'estensione giusta (vedi «+ .jpg» accanto al nome). Se il tipo non si riconosce, il file resta com'è.
- File solo in iCloud: compaiono in un riquadro azzurro; **Scarica da iCloud** li scarica sul Mac e poi l'elenco si aggiorna da solo.
5. Per annullare: **Cronologia e ripristino** → **Rimetti com'era**. File di sistema, app, libreria Foto, codice e cartelle di progetti non vengono mai toccati.

#### Scegliere lo stile dei nomi e le cartelle
- Su un Mac dove Neatnik è nuovo, al primo avvio l'app chiede **come vuoi i nomi** (quattro stili pronti, più ordine, parentesi e data) e **quali cartelle** usare. L'esempio cambia mentre scegli. Chi la usava già tiene il suo stile.
- **Ogni sezione ha il suo formato.** Rinomina, Organizza, Converti e Comprimi lo chiedono la prima volta che le apri, poi lo ricordano. Il formato resta scritto in alto, con **Cambia** accanto; li trovi tutti anche in **Neatnik › Impostazioni** (⌘,).
- In Rinomina e Organizza scegli anche come scrivere le **cartelle** (solo l'iniziale maiuscola, ogni parola, tutto maiuscolo, come sono). In Converti e Comprimi il file nuovo tiene il nome dell'originale, oppure prende il tuo formato: il nome nuovo si vede nell'elenco prima di confermare.
- **Senza Claude**: l'app legge l'inizio dei documenti sul Mac (anche delle scansioni) e riconosce bollette, fatture, referti, buste paga e altri tipi comuni. Le correzioni fatte con la matita valgono anche per i file simili, la volta dopo. I passaggi con Claude si riaccendono con **Mi faccio aiutare da Claude**.

### 8. Salute del Mac, App all'avvio, Icone cartelle
- **Salute del Mac**: spazio libero, ultimo backup di Time Machine, batteria (carica, cicli, capacità rispetto a quella originale), aggiornamenti di macOS in attesa (pulsante **Controlla ora**), giorni dall'ultimo riavvio. Le cose da guardare sono in arancione. Solo lettura.
- **App all'avvio**: i programmi che partono da soli, con quelli sempre attivi o rimasti senza app in cima. **Disattiva** li ferma e mette il loro file di avvio nel Cestino (si rimette da Cronologia). Quelli di sistema si gestiscono da Impostazioni (pulsante **Impostazioni**).
- **Icone cartelle**: prima scegli le cartelle (le tue di Documenti sono già in elenco), poi un colore e un simbolo, un'emoji o una tua immagine, e **Applica**. **Rimetti l'icona normale** la toglie. Le cartelle di sistema e delle app non si toccano. Nelle cartelle sincronizzate con iCloud l'icona resta su questo Mac ma potrebbe non vedersi sugli altri dispositivi.

### 9. Ridurre le dimensioni dei file (sezione «Comprimi»)
1. Clicca **Cerca nel Mac**: l'app cerca video, foto JPEG, immagini TIFF/BMP e audio WAV/AIFF pesanti nella cartella Inizio e in iCloud Drive (solo i file già scaricati). Legge soltanto.
2. Ogni gruppo ha un'etichetta: **Senza perdita** (il file resta identico, l'app lo controlla bit per bit) oppure **Perdita invisibile** (video in HEVC e foto in HEIC: il file cambia ma a occhio non si nota). Accanto a ogni file vedi il peso attuale e quello stimato.
3. Per video e foto clicca **Anteprima** per confrontare originale e versione compressa.
4. Spunta i file e conferma con **Comprimi**. Per ogni file l'app crea la versione nuova, la controlla e solo dopo mette l'originale nel Cestino.
5. Per annullare: **Cronologia e ripristino** → **Rimetti com'era** (torna l'originale, la versione compressa va nel Cestino).

La libreria Foto non viene mai toccata. Per i file già compressi (video MP4 e dell'iPhone, PowerPoint/Keynote/Word con foto e video, PDF scansionati) c'è la «Perdita leggera»: video al massimo in Full HD, foto dentro i documenti al massimo 2560 pixel, immagini dei PDF alla risoluzione per lo schermo. Si sceglie file per file, con l'Anteprima per i video.

### 10. Guardare cosa c'è da ripulire nelle foto (sezione «Foto»)
1. Clicca **Guarda le mie foto**. macOS chiede il permesso per la libreria: rispondi **Consenti**. Apple non offre un permesso di sola lettura, ma Neatnik elimina solo quello che scegli tu.
2. Alla fine trovi cinque elenchi: scatti **quasi uguali** (con la stella su quella consigliata), foto **sfocate**, **screenshot**, **documenti** fotografati e **video** dal più pesante. Un clic su una foto la ingrandisce.
3. Con «Ottimizza spazio» molti originali sono solo su iCloud: l'app usa le miniature già presenti sul Mac e non scarica nulla. Le foto senza miniatura sono contate a parte.
4. Per eliminare: fai prima una copia completa degli originali (con «Ottimizza spazio» Time Machine da solo non basta). Poi spunta le foto con il cerchio in alto a destra, clicca **Rivedi ed elimina…**, controllale e conferma. macOS chiede un'ultima conferma.
5. Le foto eliminate spariscono anche da iPhone, iPad e iCloud. Restano circa 30 giorni in **Eliminati di recente** dell'app Foto: si recuperano da lì, non dalla Cronologia di Neatnik.
6. Le foto doppie identiche si uniscono dall'app Foto, album **Duplicati**.

### 12. Riordinare la posta (sezione «Mail»)
1. Clicca **Guarda la mia posta**. macOS chiede se Neatnik può controllare Mail: rispondi **Consenti**. Serve anche l'«Accesso completo al disco», come per le altre sezioni.
2. Clicca **Metti in ordine**. L'app sposta prima poche mail, controlla che siano arrivate e poi continua da sola. Le mail doppie vanno in «Da eliminare»: Neatnik non elimina nulla.
3. Per tornare indietro: **Rimetti com'era**.

Tutto il resto sta dietro **Opzioni**, una riga alla volta: scegliere le cartelle, cambiare destinazione a un mittente (**Altra cartella…**, **Lascia dov'è**, **È mia**), una cartella per ogni mittente, unire cartelle, farsi aiutare da Claude (vede mittenti e qualche oggetto, mai il testo) e **Metti in ordine da sola la posta nuova**, che lavora mentre Neatnik e Mail sono aperti.

Ciò che hai già archiviato non si sposta, se non lo decidi tu. Le cartelle «Rate in corso» non si toccano mai.

### Lasciare un feedback
Il piccolo insetto in alto a destra c'è in ogni sezione: scegli il motivo, scrivi anche due parole e, se serve, allega uno screenshot. Resta sul Mac, in `PuliziaMac/organizza/feedback`. Quando dici a Claude «controlla i feedback», li legge tutti e prepara un solo aggiornamento.

### Aggiornare l'app
Neatnik controlla da solo se c'è una versione nuova: all'apertura, ogni 15 minuti e quando torni sull'app. Quando c'è, in fondo alla barra laterale compare **Aggiorna alla …**: un clic e si aggiorna e si riapre da solo. Se non ci riesce, segui la strada a mano qui sotto.

Dalla versione 0.8.0 l'app si chiama **Neatnik**: dopo averla installata, metti nel Cestino la vecchia **Pulizia Mac** da Applicazioni (cronologia, ripristino e cartella PuliziaMac/organizza restano uguali) e in «Accesso completo al disco» attiva Neatnik.

Scarica di nuovo **Neatnik.zip** dalla stessa pagina Releases e sostituisci l'app in Applicazioni. Potrebbe servire ripetere «Apri comunque» e riattivare l'«Accesso completo al disco».

**Facoltativo:** per vedere anche Cestino e backup di iPhone, attiva l'"Accesso completo al disco" seguendo la sezione **Sicurezza e permessi** dell'app.

---

### 11. Lavorare su un disco esterno
1. Collega il disco. Nelle sezioni Doppioni, File grandi, Organizza, Rinomina, Comprimi, Converti e Icone cartelle compare il menu **Dischi esterni**: scegli **Tutto il disco** o **Scegli una cartella…** (oppure trascina la cartella dal Finder).
2. I file restano sul disco: Neatnik li riordina lì dentro e non li copia sul Mac. Una copia sul Mac e una sul disco non sono considerate doppioni.
3. Quello che togli va nel Cestino del disco. Lascia il disco collegato fino alla fine, e ricollegalo per annullare da **Cronologia e ripristino**.
- Non si toccano: backup di Time Machine (se il disco contiene anche altri file, quelli sì), dischi di rete, dischi di sola lettura (di solito quelli NTFS di Windows), librerie di Foto e cartelle di sistema.

## Regole di sicurezza
- Mai eliminazioni definitive: solo spostamento nel Cestino, con registro per il ripristino.
- Nei doppioni resta sempre almeno una copia; app Apple, app aperte e dati di macOS non si possono rimuovere.
- Mai cartelle di sistema di macOS, mai il Portachiavi.
- Mai i file dentro la libreria di Foto. La sezione «Foto» la legge con lo strumento ufficiale di Apple (PhotoKit), senza usare la rete, ed elimina solo le foto scelte e confermate, tramite l'app Foto; per le foto doppie si usa l'album **Duplicati** dell'app Foto.
- I file di iCloud non scaricati sul Mac vengono saltati: l'analisi non scarica nulla.

- Mai i file dell'app Mail: la sezione «Mail» legge una copia temporanea del suo indice e chiede a Mail di spostare. Non elimina e non invia.

## Per chi sviluppa
- Animazioni solo da `Motion.swift` (tre curve comuni) e schermate dai componenti di `Steps.swift`. Con «Riduci movimento» attivo resta solo una dissolvenza. Nessuna libreria esterna; licenze in `LICENZE.md`.
- Codice SwiftUI in `Sources/MacPulizia`, pacchetto Swift (`Package.swift`), nessun progetto Xcode.
- La compilazione avviene su GitHub Actions (`.github/workflows/build.yml`) tramite `scripts/make-app.sh`. Ogni unione in `main` pubblica la release **ultima-versione**.
