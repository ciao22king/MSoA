# MSoA end-to-end test app (macOS 26 gated)

Source for the macOS 26-gated test bundle exercised by
`.github/workflows/e2e-macos.yml`. Built by `build.sh` into a universal
(arm64 + x86_64) `.app` that links a library which is then deleted, so MSoA
can exercise the shim against a genuinely absent dependency on a real Mac.
EOF