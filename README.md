# Tunefine

![Fader, Lautstärke, Geräte und Equalizer in der Menüleiste](docs/github-preview.png)

Fader ist eine Menüleisten-App für Lautstärke, Ausgabegeräte und Equalizer. Sie läuft auf Apple Silicon und auf Intel-Macs, ab macOS 15.

Die App hat kein Dock-Symbol. Nach dem Start sitzt sie in der Menüleiste.

## Installation

[![Aktuelles Release](https://img.shields.io/badge/Aktuelles%20Release-%C3%B6ffnen-2F81F7?style=for-the-badge)](https://github.com/msebastian100/tunefine/releases/latest)

Der Button öffnet das Release, das gerade draußen ist. Dort liegen die beiden DMGs.

| Mac | Datei |
| --- | --- |
| Apple Silicon (M1 und neuer) | `Fader-0.1.0-arm64.dmg` |
| Intel | `Fader-0.1.0-intel.dmg` |

1. Die passende DMG öffnen.
2. `Fader` nach rechts in den Ordner **Programme** ziehen.
3. Die DMG auswerfen und Fader aus dem Programme-Ordner starten.

Beim ersten Start fragt macOS nach zwei Berechtigungen:

- **Systemaudio aufnehmen**, damit Lautstärke, Stummschaltung und Equalizer für einzelne Apps gelten.
- **Mikrofon**, nur wenn Mithören oder das Sperren eines Mikrofons an ist.

Die App ist signiert, aber noch nicht notarisiert. Wenn der Mac den Start blockiert, steht in **Systemeinstellungen → Datenschutz & Sicherheit** weiter unten **Dennoch öffnen**. Einmal erlauben, danach startet Fader normal.

Hilft das nicht, nimmt dieser Befehl im Terminal die Blockade nur für diese App weg:

```sh
xattr -dr com.apple.quarantine /Applications/Fader.app
```

Danach Fader erneut aus dem Programme-Ordner öffnen.

## Bedienung

Das Menü zeigt das aktuelle Ausgabegerät, die Lautstärke und die Apps, die gerade Ton abspielen oder ein Mikrofon benutzen.

- Die Lautstärketasten des Macs ändern die Systemlautstärke des Standardgeräts. Fader übernimmt denselben Wert.
- Pro App gibt es Lautstärke, Stumm, Anheben über 100 Prozent, Anheften und Ignorieren.
- Eine App kann auf ein Gerät oder auf mehrere Geräte gleichzeitig, zum Beispiel Lautsprecher und ein virtuelles Kabel.
- Der Equalizer hat zehn Bänder, pro App und pro Gerät. Eigene Presets lassen sich speichern. Kurven von AutoEQ können gesucht und übernommen werden.
- Die Geräteliste merkt sich entweder das zuletzt gewählte Gerät oder hält sich an die Priorität. Die Reihenfolge steht im Menü und lässt sich mit dem Stift sortieren. Neue Geräte landen unten.
- Ist ein Headset angeschlossen, kann das passende Mikrofon mitwechseln. Nach dem Abziehen kommt das zuletzt von Hand gewählte Mikrofon zurück.
- Szenen, Kurzbefehle und eine eigene Lautstärkeanzeige liegen in den Einstellungen.
- Etwa einmal am Tag prüft Fader, ob ein neueres Release vorliegt. Es zeigt die Version und die Änderungsnotizen. Der Download startet erst nach deiner Bestätigung.

### Virtuelle Kabel

Unter Einstellungen, Audio, gibt es **Virtuelle Kabel**. Das ist eine Alpha-Funktion.

Ein Kabel ist ein Paar mit demselben Namen: auf der Lautsprecherseite geht Ton hinein, auf der Mikrofonseite kommt er heraus. Anzahl und Namen lassen sich vor dem Installieren festlegen. **Installieren** legt das Audiotreiber-Plugin an und startet Core Audio neu. Der Ton setzt dabei kurz aus, und macOS fragt nach dem Passwort.

Andere Programme, zum Beispiel Discord oder OBS, wählen das Kabel einmal selbst als Mikrofon. macOS kann diese Auswahl nicht für sie setzen.

## Lizenz

Das Projekt fällt unter eine **Source-Available-Lizenz**, nicht unter Open Source. Die Fassung ist die [PolyForm Internal Use License 1.0.0](https://polyformproject.org/licenses/internal-use/1.0.0). Der maßgebliche Text steht in `LICENSE`. Lizenzgeber ist Sebastian Mallach.

| Modell | Weitergeben unter neuem Namen |
| --- | --- |
| MIT, Apache, BSD | erlaubt |
| GPL, AGPL | erlaubt, wenn der Quelltext mitgeht |
| PolyForm Internal Use | nicht erlaubt |

Du darfst den Quelltext für dich und dein Unternehmen lesen, ändern und bauen. Du darfst die Software nicht weitergeben, auch nicht umbenannt als eigenes Produkt. Eine eigene, unabhängig geschriebene Software darf sich am Verhalten orientieren.

Neue Funktionen und Fehlerkorrekturen sind als Pull Request an dieses Repository willkommen. Wir schauen, was dazu passt.
