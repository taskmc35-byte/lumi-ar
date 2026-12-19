# Lumì AR

Un animaletto virtuale in realtà aumentata per iPhone, ispirato al modo di giocare di EyePet.
L'iPhone si appoggia in verticale, la fotocamera frontale inquadra la stanza come uno specchio
e Lumì vive sullo schermo insieme a chi gioca.

## Cosa fa questa prima versione

- Fotocamera frontale a specchio, a tutto schermo.
- Lumì "segnaposto" fatto di forme semplici (il modello 3D vero arriverà dopo).
- Ti guarda, sbatte le palpebre, respira, ogni tanto va a fare un giro.
- Segue il tuo dito con lo sguardo (il pallino sullo schermo indica dove vede il dito).
- **Solletico:** muovi veloce il dito sopra di lui → ride, si agita, i puntini si illuminano.
- **Carezze:** passa piano la mano aperta sopra di lui → chiude gli occhi contento e scodinzola.
- **Tocca lo schermo** sul pavimento → fa un saltello e corre lì.
- Se nessuno gioca per un minuto si addormenta; una mano o un tocco lo svegliano.

## Come si installa sull'iPhone (da Windows, senza account sviluppatore)

### Una volta sola
1. Sul PC installa **iTunes** e **iCloud** scaricandoli dal sito Apple (non dal Microsoft Store).
2. Installa **Sideloadly** da sideloadly.io.
3. Sull'iPhone attiva **Impostazioni → Privacy e sicurezza → Modalità sviluppatore**
   (l'iPhone si riavvia e chiede conferma).

### A ogni nuova versione
1. Su GitHub apri la scheda **Actions**, entra nell'ultima esecuzione verde di "Compila IPA"
   e scarica **Lumi-ipa** in fondo alla pagina. Dentro lo zip c'è `Lumi.ipa`.
2. Collega l'iPhone al PC con il cavo e sblocca l'iPhone.
3. Apri Sideloadly, trascina `Lumi.ipa` nella finestra, scrivi il tuo Apple ID e premi **Start**.
   La password la inserisci tu nella finestra di Sideloadly.
4. La prima volta, sull'iPhone: **Impostazioni → Generali → VPN e gestione dispositivi**,
   tocca il tuo Apple ID e scegli **Autorizza**.

Con un Apple ID gratuito l'app funziona per **7 giorni**: poi basta ripetere i passi 2-3.

## Struttura

- `project.yml` — descrizione del progetto per XcodeGen (il progetto Xcode viene generato nel cloud).
- `Lumi/` — codice Swift dell'app.
- `.github/workflows/build.yml` — compila l'app su un Mac di GitHub e produce `Lumi.ipa`.
