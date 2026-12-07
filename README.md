# Underground TV

**Das ist ein KI-Projekt. Ich habe Entwicklererfahrung und habe diese App mit Codex erstellt.**

Ein tvOS-Prototyp, der [nfsu2.xyz](https://nfsu2.xyz) beim Start direkt im Vollbild lädt. Der Apple TV lädt und rendert die Website selbst. Das Projekt enthält Quellcode, keine Spieldateien und keinen signierten Build.

## Auf dem Apple TV starten

1. Öffne auf deinem Mac `NFSU2TV.xcodeproj` in Xcode. Installiere bei Bedarf die tvOS-Komponenten und melde dich unter **Xcode → Settings → Apple Accounts** an.
2. Mac und Apple TV müssen sich im selben Netzwerk befinden. Öffne am Apple TV **Einstellungen → Fernbedienungen und Geräte → Remote-App und Geräte**. Wähle in Xcode **Manage Devices** im Menü für das Ausführungsziel oder **Xcode → Open Developer Tool → Device Hub**. Bei älteren Xcode-Versionen findest du die Funktion unter **Window → Devices and Simulators**. Wähle dein Gerät und gib den angezeigten Code ein.
3. Wähle im Projekt links das Target **NFSU2TV** und unter **Signing & Capabilities** dein **Personal Team** oder dein Entwicklerteam. Ändere bei Bedarf den Bundle Identifier.
4. Wähle oben den echten Apple TV als Ausführungsziel und drücke **⌘R**. Für den GPU- und Controller-Test zählt das Ergebnis auf dem Gerät. Die Mindestversion des Projekts ist tvOS 17. Ob der WebView und WebGPU verfügbar sind, hängt von der installierten Version und dem Gerät ab.

Mit dem kostenlosen Personal Team muss die App nach Ablauf des Entwicklungsprofils erneut installiert werden. Das Projekt verwendet zur Laufzeit einen auf tvOS nicht öffentlichen WebView. Es ist für die direkte Installation per Xcode ausgelegt.

## Bedienung

| Eingabe | Aktion |
| --- | --- |
| Siri Remote wischen und Mitte drücken | Mauszeiger bewegen und klicken |
| Siri Remote Play/Pause | WebGPU-Diagnose ein- und ausblenden. Bei einem Ladefehler startet die Taste einen neuen Ladeversuch. |
| Xbox linker Stick oder Steuerkreuz | Mauszeiger bewegen |
| Xbox A im Mausmodus | Klicken |
| Xbox rechter Stick im Mausmodus | Scrollen |
| Xbox Y im Mausmodus | WebGPU-Diagnose ein- und ausblenden |
| Xbox Ansicht-Taste (zwei Rechtecke) | Zwischen Maus- und Spielmodus wechseln |

Öffne das Spiel zunächst im Mausmodus. Wenn das Spiel den Controller erwartet, wechsle mit der Ansicht-Taste in den Spielmodus. Die App reicht Stick und Trigger analog an die Seite weiter, falls der WebView selbst kein Gamepad meldet. Die Website entscheidet über die konkrete Tastenbelegung.

## Ergebnisse auf dem Gerät prüfen

- **Adapter, Gerät und GPU-Befehl ausgeführt** sollten in der Diagnose jeweils „ja“ anzeigen. Der Test überträgt einen Wert zwischen zwei GPU-Puffern und liest ihn zurück. Er misst keine FPS. „Fallback-Adapter: unbekannt“ heißt, dass der Browser die Eigenschaft nicht bereitstellt.
- **Isolierter Kontext** und **Gemeinsamer Speicher** zeigen Voraussetzungen für den Spielcode an. Ein erfolgreicher GPU-Test allein bestätigt noch kein spielbares Rennen.
- Starte anschließend ein Rennen und prüfe Sound, Menübedienung sowie analoges Lenken, Gas und Bremse. Die App erzeugt Mausereignisse per JavaScript. Falls die Website für eine Aktion einen echten Browser-Klick voraussetzt oder ihr Gamepad-Verhalten ändert, kann diese Aktion einen Anpassungsbedarf im Prototyp zeigen.

Der JavaScript-Teil und die Projektdateien wurden unabhängig von Xcode geprüft. Signierung, nativer Build, Installation, Live-Website und Controller auf tvOS müssen auf dem Gerät verifiziert werden.
