# SwiftUI2

SwiftUI2 è un modulo Swift scritto da zero, appoggiato ad AppKit e
CoreGraphics, per costruire interfacce su macOS 10.13. Non è SwiftUI, non
importa SwiftUI, non contiene codice Apple: ne imita la forma pubblica
(`View`, `Text`, `VStack`, `HStack`, `Button`, `ForEach`, `padding`,
`frame`) con la nostra implementazione.

## Cosa è implementato

- `View`: protocollo a due passaggi. Il padre propone una dimensione
  (`intrinsicSize(that:)`), il figlio risponde con quella che vuole, il padre
  gli assegna un rect e il figlio disegna (`render`). Nessun Auto Layout.
- `Text` con `font(_:)` e `foregroundColor(_:)`, misurato con
  `NSAttributedString.size()` e disegnato in un `NSGraphicsContext` costruito
  sopra il nostro `CGContext`.
- `VStack`, `HStack` (centrati sull'asse trasversale, `spacing` fra i figli)
  e `ForEach` su un `Range<Int>`.
- `Button` disegnato da noi (rettangolo arrotondato + titolo); l'azione è
  conservata e chiamabile con `perform()`.
- Modificatori `padding`, `frame(width:height:)`, `background(_:)`, che
  restituiscono `AnyView`.
- `ViewBuilder` come `@resultBuilder`: è una feature del linguaggio, nessun
  supporto runtime.
- `renderPNG(of:width:height:to:)`: rendering headless, senza window server,
  che restituisce anche quanti pixel sono stati effettivamente dipinti.

## Cosa non è implementato (scelta cosciente)

- Niente animazioni, gesture, environment, `ZStack`, overlay, lista lazy,
  testi multilinea con wrapping controllato, controlli (TextField, Toggle,
  Slider).
- Niente `@State`: la demo tiene lo stato in un oggetto normale passato alla
  closure del bottone. Un sistema di osservazione arriverà dopo, se serve.
- Niente Swift concurrency (`async/await`, `Task`, `actor`, `@MainActor`):
  richiede macOS 10.15, il target è 10.13.
- Niente Combine, AppIntents, SwiftData.

## Runtime Swift su macOS 10.13

Il sistema non fornisce le dylib Swift prima di macOS 10.14.4 e da Xcode 15
le librerie "embedded" per i target più vecchi sono rotte. Due strade:

1. quella usata dalla demo e dalla CI: `-static-stdlib`, cioè libreria
   standard linkata staticamente. Il binario non ha nessuna dipendenza da
   `/usr/lib/swift` e la CI lo verifica.
2. quella per app che non possono permettersi il binario statico:
   `scripts/bundle-runtime.sh` copia le dylib del toolchain accanto
   all'eseguibile o in `Contents/Frameworks`, riscrive gli install name a
   `@rpath/...` e aggiunge l'`@rpath` corrispondente.

## Onestà

Un'app già compilata non può usare questo modulo: i simboli Swift che chiede
sono mangled con il nome del modulo Apple, e i metadati, le witness table e i
layout dei tipi SwiftUI non esistono fuori dal binario di Apple. Serve avere i
sorgenti e ricompilare. La demo qui non è "compatibile con SwiftUI": è una API
che ne imita la forma.
