# SwiftUI2 (demo)

SwiftUI2 è un modello Swift minore, riscritto da zero su AppKit + CoreGraphics,
che dimostra come fornire un SDK di interfaccia a chi ha i sorgenti e vuole
ricompilare per macOS 10.13. Non è SwiftUI e non lo sostituisce: qui si
dimostra solo che un'app può dipendere dalla sua libreria e girare su 10.13
incorporando il runtime Swift nel bundle.

Costruzione e demo:
```bash
cd swiftui2
swift build -c release
swift run -c release SwiftUI2Demo --snapshot demo.png --size 400x300
```

Runtime per macOS 10.13 (librerie Swift embed):
```bash
swiftui2/scripts/bundle-runtime.sh path/to/TheApp.app
```

Layout engine: richiesta di dimensione in avanti, dimensione scelta in
indietro. Niente Auto Layout per le view, niente Swift concurrency, Swift 5
mode, deployment target macOS 10.13. Solo Swift e AppKit.
