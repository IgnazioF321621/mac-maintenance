# Organizza: scambio di file con Claude in chat

Pulizia Mac può farsi proporre il riordino da Claude **in chat** (con l'abbonamento, senza chiave API).
Lo scambio avviene con due file JSON nella cartella `~/PuliziaMac/organizza/` del Mac.

Ci sono due modalità:

- **Archivio unico** (consigliata, versione 2): `inventario-tutte.json` → `proposta-tutte.json`.
  Download e Scrivania sono "caselle di arrivo"; tutto finisce in `Documenti/<macro>/<mini>`.
- **Una sola cartella** (versione 1): `inventario-download.json` → `proposta-download.json` (e così per scrivania, documenti).

# Archivio unico (versione 2)

## Inventario (scritto dall'app)

```json
{
  "versione": 2,
  "modalita": "archivio-unico",
  "cartella": "Tutte",
  "percorso": "/Users/nome/Documents",
  "destinazione": "/Users/nome/Documents",
  "creato": "2026-12-12T17:40:00Z",
  "istruzioni": "…",
  "argomentiEsistenti": { "Casa": ["Bollette", "Mutuo"], "Lavoro": [] },
  "file": [
    {
      "percorso": "Download/Casa/Bollette/Fattura_Enel_marzo.pdf",
      "nome": "Fattura_Enel_marzo.pdf",
      "tipo": "Documenti",
      "dimensione": 120344,
      "modificato": "2026-03",
      "estratto": "prime ~300 lettere del testo (facoltativo)",
      "propostaLocale": "Casa / Bollette"
    }
  ],
  "similiLocali": [
    { "file": ["Download/CV_v2.pdf", "Scrivania/CV_finale.pdf"], "tieni": "Scrivania/CV_finale.pdf", "motivo": "…" }
  ]
}
```

- `percorso` inizia sempre con `Download/`, `Scrivania/` o `Documenti/` ed è la chiave del file.
- Contiene i file sparsi al primo livello delle tre cartelle **e** i file che i riordini precedenti
  hanno messo nelle cartelle per argomento dentro Download e Scrivania (presi dal registro dell'app).
- `argomentiEsistenti`: le sottocartelle (due livelli) già presenti in Documenti. Riusale quando sono adatte.
- `similiLocali`: gruppi trovati dall'app confrontando i nomi (" (1)", "copia", "_v2", "finale"…).
- I file solo in iCloud (non scaricati) non compaiono: l'app non li scarica e non li tocca.

## Proposta (scritta da Claude)

```json
{
  "versione": 2,
  "cartella": "Tutte",
  "assegnazioni": [
    { "percorso": "Download/Casa/Bollette/Fattura_Enel_marzo.pdf", "macro": "Casa", "mini": "Bollette" }
  ],
  "simili": [
    { "file": ["Download/CV_v2.pdf", "Scrivania/CV_finale.pdf"], "tieni": "Scrivania/CV_finale.pdf", "motivo": "Due versioni del CV" }
  ]
}
```

- `percorso` deve essere **identico** a un `percorso` dell'inventario (l'app confronta in Unicode NFC).
- `simili` è facoltativo. Solo copie o versioni dello stesso documento, non file "dello stesso argomento".
  `tieni` = il file da conservare (di solito il più recente o completo); `null` = tienili tutti.
  I gruppi di Claude sostituiscono quelli locali con gli stessi file.
- Nell'anteprima la persona sceglie quale tenere; gli altri vanno nel **Cestino** (si ripristinano).
- L'app sposta in `Documenti/<macro>/<mini>`: se la cartella esiste la unisce, se c'è già un file
  con lo stesso nome rinomina il nuovo con ` (2)`. Mai sovrascritture. Le cartelle rimaste vuote in
  Download e Scrivania vanno nel Cestino.

# Una sola cartella (versione 1)

## Inventario (scritto dall'app)

`inventario-<cartella>.json`, dove `<cartella>` è `download`, `scrivania` o `documenti`.

```json
{
  "versione": 1,
  "cartella": "Download",
  "percorso": "/Users/nome/Downloads",
  "creato": "2026-12-12T17:40:00Z",
  "istruzioni": "…",
  "file": [
    {
      "nome": "Fattura_Enel_marzo.pdf",
      "tipo": "Documenti",
      "dimensione": 120344,
      "modificato": "2026-03",
      "estratto": "prime ~300 lettere del testo (facoltativo)",
      "propostaLocale": "Amministrazione / Fatture"
    }
  ]
}
```

Contiene solo i file sparsi al primo livello della cartella (non le sottocartelle).

## Proposta (scritta da Claude)

`proposta-<cartella>.json`, nella stessa cartella:

```json
{
  "versione": 1,
  "cartella": "Download",
  "assegnazioni": [
    { "nome": "Fattura_Enel_marzo.pdf", "macro": "Casa", "mini": "Bollette" }
  ]
}
```

# Regole per chi scrive la proposta (entrambe le versioni)

- Versione 1: `nome` deve essere **identico** a un `nome` dell'inventario; nomi sconosciuti vengono ignorati.
- `cartella` deve coincidere con quella dell'inventario.
- `macro` e `mini`: brevi, in italiano, al massimo 3 parole; niente `/`, `:` o `..` (l'app li ripulisce comunque).
- Al massimo ~10 macro-argomenti in tutto; file poco chiari in `Da smistare` / `Vari`.
- I file non citati restano con la proposta locale.
- **Non spostare né modificare i file**: li sposta l'app, dopo che la persona ha approvato l'anteprima.
  Ogni spostamento è registrato e si annulla da «Cronologia e ripristino».
