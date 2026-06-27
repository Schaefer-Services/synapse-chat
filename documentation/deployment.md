# Deployment

## TestFlight (Beta)

Der Beta-Kanal läuft über TestFlight und App Store Connect. Sobald ein
Commit nach `main` gepusht wird, triggert die GitLab-CI-Pipeline
automatisch den `build:ios`-Job, der die App mit `fastlane gym` archiviert,
das resultierende `.ipa` mit `fastlane pilot` hochlädt und die Build-Nummer
automatisch inkrementiert. Die Build-Nummer ergibt sich aus der
Git-Commit-Count plus Offset 100, sodass jeder CI-Build eine eindeutige,
monoton steigende Nummer hat; manuelle Builds (Offset 6) können nicht mit
CI-Builds kollidieren. Nach erfolgreichem Upload erscheint der Build in
App Store Connect unter TestFlight und muss dort für Tester freigegeben
werden.

Vor dem ersten Beta-Upload muss die App in App Store Connect manuell
angelegt werden: <https://appstoreconnect.apple.com> → My Apps → + → New
App, mit Bundle ID `de.schaefer-services.Synapse-Chat` und Primary Language
Deutsch. Solange die App dort nicht existiert, schlägt der `pilot`-Upload
mit „Cannot determine Apple ID from Bundle ID" fehl und der Job bricht mit
einer detaillierten Fehlermeldung ab (Commit `cbc2a8b9` in `ci-templates`).
Nach dem Anlegen der App läuft der Upload automatisch durch; die
Build-Nummer wird vom CI automatisch verwaltet, sodass kein manueller
Eingriff nötig ist.

## App Store (Produktion)

Für einen App-Store-Release wird ein Git-Tag gesetzt
(`git tag v1.0.0 && git push --tags`), was die Pipeline im
`publish`-Stage auslöst. Dieser Stage baut das finale `.ipa` mit der zur
`VERSION`-Datei passenden `MARKETING_VERSION` und lädt es zu App Store
Connect hoch. Im Anschluss wird der Build in ASC manuell für Review
eingereicht; das Review-Verfahren dauert typischerweise 24–48 Stunden.
Nach Approval kann der Release sofort veröffentlicht oder als Phased
Rollout über 7 Tage geplant werden. Vor jedem Release sollten die
Release-Notes (mindestens Deutsch und Englisch) und die Screenshots
aktualisiert werden.

Die App-Store-Metadaten liegen in `documentation/aso/metadata.txt` und
umfassen App-Name, Untertitel, Beschreibung, Keywords, Support-URL,
Privacy-Policy-URL und Marketing-URL. Screenshots werden über das Skript
`documentation/aso/screenshot-automation.sh` automatisch für alle
Device-Größen generiert (iPhone 6.7", 6.1", iPad 13", iPad 12.9"); das
Skript verwendet den iOS-Simulator und `xcrun simctl io` zum
Screenshot-Erstellen. Die Privacy-Policy liegt unter
<https://synapse.schaefer.zone/privacy> und muss vor dem Release
erreichbar sein.

## Signing

Code-Signing läuft über `fastlane match` gegen das `apple-certificates`-
Repo, das die Zertifikate und Provisioning-Profile verschlüsselt mit
OpenSSL (`MATCH_PASSWORD`) vorhält. Der CI-Job klont das Repo, entschlüsselt
die Dateien, installiert Zertifikat und Profil im Keychain des
Mac-Runners und übergibt `gym` die
`PROVISIONING_PROFILE_SPECIFIER`-Parameter, damit `xcodebuild archive`
mit dem korrekten Profil signiert. Für neue App-IDs muss das Profil einmalig
mit `fastlane match appstore --force --app_identifier <bundle-id>`
regeneriert und in das `apple-certificates`-Repo gepusht werden; dieser
Schritt muss auf einem Mac mit Apple-Developer-Zugriff erfolgen und kann
nicht aus der CI heraus angestoßen werden.

Für lokale Builds kann alternativ „Automatically manage signing" in Xcode
verwendet werden, was Xcode ein eigenes Profil generieren lässt. Diese
Methode ist für Entwicklungsaufbauten ausreichend, funktioniert aber nicht
für TestFlight-Uploads, weil App Store Connect ein Verteilungszertifikat
verlangt. Für CI-Builds ist daher zwingend `fastlane match` zu verwenden;
die CI-Variablen `APP_STORE_CONNECT_KEY` (App-Store-Connect-API-Key als
JWT) und `MATCH_PASSWORD` müssen in den GitLab-CI/CD-Settings gesetzt
sein.

## Pre-Release-Checkliste

Vor jedem Release (Beta oder Produktion) sollte folgende Checkliste
abgearbeitet werden:

- [ ] Alle Tests grün auf CI (Pipeline auf `main` erfolgreich durchgelaufen).
- [ ] `MARKETING_VERSION` in `project.pbxproj` stimmt mit `VERSION`-Datei überein.
- [ ] Privacy-Policy-URL erreichbar: <https://synapse.schaefer.zone/privacy>.
- [ ] Screenshots aktualisiert für alle Device-Größen (via `screenshot-automation.sh`).
- [ ] Release-Notes fertig (mindestens de, en).
- [ ] Privacy-Manifest `PrivacyInfo.xcprivacy` auf Aktualität geprüft.
- [ ] App-Store-Connect-Eintrag (Beschreibung, Keywords, Support-URL) aktuell.
- [ ] Push-Zertifikate gültig (APNs-Auth-Key `AuthKey_32W68P84TC.p8`).

## CI/CD-Pipeline

Die Pipeline in `.gitlab-ci.yml` inkludiert die Templates
`schaeferms/ci-templates/templates/lint.yml` und `templates/ios-xcode.yml`
und durchläuft die Stages `lint`, `test`, `build` und `publish`. Im
`lint`-Stage werden 13 Dateitypen geprüft (Markdown, YAML, JSON, XML,
Shell, Python, JS, CSS, HTML, TOML, INI, ENV), der `test`-Stage führt
`xcodebuild test` auf dem neuesten iPhone-Simulator aus (auto-discovery
via `xcrun simctl list`). Der Simulator-Name wird dynamisch ermittelt,
weil harte Namen wie „iPhone 15 Pro" je nach Xcode-Version nicht verfügbar
sind – das Skript greppt nach `iPhone` und nimmt den ersten Treffer,
was die Pipeline robust gegen Xcode-Upgrades macht.

Der `build:ios`-Job überschreibt das Template, um die Build-Nummer
automatisch aus der Git-Commit-Count zu inkrementieren (Offset 100). Der
`publish`-Stage läuft nur bei Tags (`if: $CI_COMMIT_TAG`) und lädt das
`.ipa` final in App Store Connect hoch. Der verwendete Mac-Runner hat den
Tag `macos-arm` (Apple Silicon), was nötig ist, weil Xcode nur nativ auf
macOS läuft. Wöchentliche Pipelines (Montag 09:00 UTC) fangen
Dependency- oder Toolchain-Breakage früh ab und stellen sicher, dass die
App auch ohne Code-Änderungen weiterhin baut.

## Rollback

Ein Rollback zu einer früheren App-Version ist über App Store Connect
möglich, allerdings nur für Builds, die bereits hochgeladen wurden und
den Review-Prozess durchlaufen haben. In der Praxis wird der letzte
grüne Build in ASC als „Live"-Build markiert, während der fehlerhafte
neue Build zurückgezogen wird. Für Notfall-Rollbacks kann ein alter
Git-Tag erneut gepusht werden, was die Pipeline neu triggert; die
Build-Nummer bleibt aber monoton steigend, sodass App Store Connect den
Build akzeptiert. Lokal kann jederzeit ein älterer Commit ausgecheckt
und mit `xcodebuild archive` ein neues `.ipa` gebaut werden, das dann
manuell via `xcrun altool` oder `fastlane pilot` hochgeladen wird.
