# SwiftUI2

SwiftUI2 è un modulo Swift dimostrativo, riscritto da zero aderendo a
AppKit e CoreGraphics, che mostra come un'app possa dipendere da una
libreria Swift minima e girare su macOS 10.13 incorporando il runtime
Swift nel bundle.

## Cosa implementato

- Il frame minimo di SwiftUI: Text, VStack, HStack, Button con azione di
  wrapping, @State counter e la view Spacer.
- Modificatori: padding, background, foregroundColor, font, opacity.
- Layout engine: in avanti la proposta di dimensione del padre, indietro la
  dimensione scelta dal figlio. Niente Auto Layout per le view, solo una
  proposta verso il basso.
- Rendering: le foglie disegnano in un CGContext; una NSView host disegna
  l'albero. Il rendering è headless su CI (nessuna finestra, nessun
  window server).
- Demo: SwiftUI2Demo costruisce un albero con Text, VStack, HStack, Button,
  @State counter e Spacer; esegue lo snapshot e scrive un PNG.
- Runtime 10.13: lo script bundle-runtime.sh incorpora le dylib Swift del
  toolchain nel bundle e riposiziona i loro install name a @rpath.
- Job CI: un workflow macOS che builda, produce lo snapshot PNG, controlla
  la dimensione e che i pixel non siano tutti trasparenti, verifica che
  l'eseguibile dichiari minos 10.13 e non dipenda da /usr/lib/swift.

## Cosa non implementato (scelta cosciente)

- Non è SwiftUI e non lo è: niente animazioni, niente controlli, niente
  environment, niente control flow di SwiftUI.
- Non richiede Combine/AppIntents/SwiftData e non li implementa.
- Glieder Swift concurrency (async/await, Task, actor, @MainActor): non
  disponibile su macOS 10.13 e non compatibile con il deployment target.

## Layout engine

Ogni foglia riceve una proposta di dimensione (la stessa del padre); la
foglia risponde con la sua dimensione preferita; il padre assegna la
posizione e la sua dimensione determina il rect di render. Le view non
conoscono le restrizioni di Auto Layout.

## Runtime su macOS 10.13

Su 10.13 la Swift runtime non è disponibile al sistema; l'app deve
incorporare le dylib del toolchain Swift (libswiftCore.dylib,
libswiftDemangle.dylib, libswiftGlibc.dylib, libswiftObjectiveC.dylib)
nel bundle e riposizionare i loro install name a @rpath. Lo script lo fa.

## Onestà

Un'app già compilata non può usare questo modulo finché non ha i sorgenti
e non li ricompila con il toolchain Swift che fornisce le dylib.
