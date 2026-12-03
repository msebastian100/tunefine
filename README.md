# Tunefine

Menüleisten-App für Lautstärke, Geräte und Equalizer. Läuft auf Apple Silicon und Intel-Macs ab macOS 15.

Der Release-Build enthält beide Architekturen, `arm64` und `x86_64`.

## Bauen

```sh
scripts/build-cable.sh
xcodebuild -project Fader.xcodeproj -scheme Fader -configuration Release -derivedDataPath .build/derived ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO build
```

Die App liegt danach unter `.build/derived/Build/Products/Release/Fader.app`.

GitHub Actions baut dasselbe Archiv bei jedem Push auf `main` und legt `Fader-macos-universal.zip` als Artefakt ab.
