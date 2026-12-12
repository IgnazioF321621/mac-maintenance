# Organizza: scambio di file con Claude in chat

Pulizia Mac può farsi proporre il riordino da Claude **in chat** (con l'abbonamento, senza chiave API).
Lo scambio avviene con due file JSON nella cartella `~/PuliziaMac/organizza/` del Mac.

## 1. Inventario (scritto dall'app)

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

## 2. Proposta (scritta da Claude)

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

Regole per chi scrive la proposta:

- `nome` deve essere **identico** a un `nome` dell'inventario; nomi sconosciuti vengono ignorati.
- `cartella` deve coincidere con quella dell'inventario.
- `macro` e `mini`: brevi, in italiano, al massimo 3 parole; niente `/`, `:` o `..` (l'app li ripulisce comunque).
- Al massimo ~10 macro-argomenti in tutto; file poco chiari in `Da smistare` / `Vari`.
- I file non citati restano con la proposta locale.
- **Non spostare né modificare i file**: li sposta l'app, dopo che la persona ha approvato l'anteprima.
  Ogni spostamento è registrato e si annulla da «Cronologia e ripristino».
