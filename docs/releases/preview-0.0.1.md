**An early preview, to look at and to try. Not yet for chats that matter to you.** [Deutsch weiter unten](#deutsch)

Nobody outside the project has reviewed its security yet. The encryption comes from established libraries, but how they are used has only been checked by ourselves.

### Which file

| Your system | File |
|---|---|
| macOS 13 or newer, Apple and Intel processors | `melrakki-preview_0.0.1_macos.dmg` |
| Debian 13, Ubuntu 24.04 and 26.04, most computers | `melrakki-preview_0.0.1_amd64.deb` |
| The same on ARM processors | `melrakki-preview_0.0.1_arm64.deb` |
| Android 7 or newer | `melrakki-preview_0.0.1_android.apk` |

There is no file for iPhone, iPad and Windows yet.

### What works

You need an account on a Matrix server. If you have none, the app helps you to make one. With the best known provider, matrix.org, that happens in your browser.

- Encrypted chats, groups and invitations, with answers, threads, edits, reactions, polls, pinned messages and scheduled texts
- Pictures, videos, files and voice messages
- Search in chats and messages, on this device only
- Confirming your devices, comparing keys with other people, and the backup of your message keys
- Everything the app keeps on the device is encrypted. A passphrase locks it, now or later: without one, anybody who holds your unlocked device can read everything. What you save or open elsewhere is not protected
- English and German

### What is unfinished

- **Email.** You can add an account with address and password, and mail stands between your chats. It has not been proven with real providers.
- **Chats from WhatsApp, Signal and other services,** if your Matrix server has bridges for them. Signing in to a real service has hardly been tried. LinkedIn forbids this kind of use, and the app says so before you begin. Discord does not work.

### What does not work

- **No notices while the app is locked or has been quit.** On a phone they come only while it is open. On a Mac and on Linux they also come while its window is closed.
- No calls, and no stickers of your own.
- Drafts and the chats at the top are not shared between your devices.
- Updates do not come by themselves. Look here for a newer version.
- Signing in and making an account have only been tried with test servers. If the way through the browser fails and your server allows it, use the password of your Matrix account.

### Opening it on a Mac

Apple has not checked this app: that needs a paid membership, which the project does not have. So macOS stops it once.

1. Open the `.dmg` file and drag the app into Applications.
2. Open the app. macOS says that Apple could not check it for malicious software. Press "Done", not "Move to Trash".
3. Open System Settings, then Privacy & Security. Scroll down to "Security" and press "Open Anyway". The button is there for about an hour after step 2.
4. macOS warns once more. Confirm that you want to open the app, and enter the password of your Mac. From then on it opens as usual. After an update macOS may ask again.

[Apple advises against this](https://support.apple.com/guide/mac-help/mh40616/mac) for every app that it has not checked, because malware asks for the same steps. So only do it with a file from this page. Touch ID does not work in this version; if you have set a passphrase, that opens the app.

### Linux

`sudo apt install ./melrakki-preview_0.0.1_amd64.deb` in the folder with the file.

### Android

**No person has tried this version on a phone yet.** It was only started on a simulated one. Your phone asks whether your browser may install apps.

A newer version cannot be installed over this one, because each has a key of its own for now. You have to remove the old one first. **That deletes what the app has stored on the phone,** so have the recovery key of your Matrix account at hand.

### Your data later

The preview is an app of its own, beside the real one. **Its data does not move there by itself.** In the real app you sign in again and enter the recovery key of your Matrix account; then your messages come back from your server. That works only if the backup of your message keys is on, so make sure that you have written that key down. It has 12 groups. The one with 13 groups, which you get when you protect the app, only opens it on this device. What only this device has, such as drafts, stays behind.

### Checking a file

`SHA256SUMS` holds the checksums: `sha256sum --check --ignore-missing SHA256SUMS`, on a Mac `shasum -a 256 --check --ignore-missing SHA256SUMS`. With [GitHub's own tool](https://cli.github.com) you can see that a file was built here, from the public source: `gh attestation verify <file> --repo nurkert/Melrakki-Messenger`.

`melrakki-preview_0.0.1_source.tar.gz` is the matching source, and `melrakki-preview_0.0.1_sbom.cdx.json` lists what the app is made of. The licence is [AGPL-3.0-or-later](https://github.com/nurkert/Melrakki-Messenger/blob/preview-v0.0.1/LICENSE).

Something is wrong? [Write an issue](https://github.com/nurkert/Melrakki-Messenger/issues). For a weakness in security, please use the [private way](https://github.com/nurkert/Melrakki-Messenger/blob/preview-v0.0.1/SECURITY.md).

---

## Deutsch

**Eine frühe Vorschau zum Ansehen und Ausprobieren. Noch nicht für Unterhaltungen, auf die es dir ankommt.**

Bisher hat niemand außerhalb des Projekts die Sicherheit geprüft. Die Verschlüsselung kommt aus bewährten Bibliotheken, aber wie sie benutzt werden, haben nur wir selbst geprüft.

### Welche Datei

| Dein System | Datei |
|---|---|
| macOS 13 oder neuer, Prozessoren von Apple und Intel | `melrakki-preview_0.0.1_macos.dmg` |
| Debian 13, Ubuntu 24.04 und 26.04, die meisten Computer | `melrakki-preview_0.0.1_amd64.deb` |
| Dasselbe mit ARM-Prozessor | `melrakki-preview_0.0.1_arm64.deb` |
| Android 7 oder neuer | `melrakki-preview_0.0.1_android.apk` |

Für iPhone, iPad und Windows gibt es noch keine Datei.

### Was geht

Du brauchst ein Konto auf einem Matrix-Server. Hast du keins, hilft dir die App, eins anzulegen. Beim bekanntesten Anbieter, matrix.org, geht das in deinem Browser.

- Verschlüsselte Unterhaltungen, Gruppen und Einladungen, mit Antworten, Threads, Bearbeiten, Reaktionen, Umfragen, angehefteten Nachrichten und geplanten Texten
- Bilder, Videos, Dateien und Sprachnachrichten
- Suche in Unterhaltungen und Nachrichten, nur auf diesem Gerät
- Eigene Geräte bestätigen, Schlüssel mit anderen vergleichen und die Sicherung deiner Nachrichtenschlüssel
- Alles, was die App auf dem Gerät aufhebt, ist verschlüsselt. Ein Passwort sperrt es, gleich oder später: Ohne eins kann jeder alles lesen, der dein entsperrtes Gerät in der Hand hat. Was du sicherst oder anderswo öffnest, ist nicht geschützt
- Deutsch und Englisch

### Was unfertig ist

- **E-Mail.** Du kannst ein Konto mit Adresse und Passwort hinzufügen, und Mails stehen zwischen deinen Unterhaltungen. Mit echten Anbietern ist das noch nicht erprobt.
- **Unterhaltungen aus WhatsApp, Signal und anderen Diensten,** wenn dein Matrix-Server Bridges dafür hat. Das Anmelden bei einem echten Dienst ist kaum erprobt. LinkedIn verbietet diese Art der Nutzung, und die App sagt das, bevor du anfängst. Discord geht nicht.

### Was nicht geht

- **Keine Benachrichtigungen, solange die App gesperrt oder beendet ist.** Auf dem Telefon kommen sie nur, während sie offen ist. Auf dem Mac und unter Linux kommen sie auch, wenn ihr Fenster geschlossen ist.
- Keine Anrufe und keine eigenen Sticker.
- Entwürfe und die Unterhaltungen ganz oben werden nicht zwischen deinen Geräten geteilt.
- Neue Versionen kommen nicht von selbst. Schau hier nach.
- Anmelden und ein Konto anlegen wurden nur mit Testservern ausprobiert. Klappt der Weg über den Browser nicht und dein Server erlaubt es, nimm das Passwort deines Matrix-Kontos.

### Auf dem Mac öffnen

Apple hat diese App nicht geprüft: Das braucht eine bezahlte Mitgliedschaft, die das Projekt nicht hat. Deshalb hält macOS sie einmal auf.

1. Öffne die `.dmg`-Datei und zieh die App nach Programme.
2. Öffne die App. macOS sagt, dass Apple sie nicht auf schädliche Software prüfen konnte. Drück auf „Fertig“, nicht auf „In den Papierkorb bewegen“.
3. Öffne die Systemeinstellungen, dann „Datenschutz & Sicherheit“. Scroll nach unten zu „Sicherheit“ und drück auf „Dennoch öffnen“. Der Knopf bleibt nach Schritt 2 etwa eine Stunde da.
4. macOS warnt noch einmal. Bestätige, dass du die App öffnen willst, und gib das Passwort deines Mac ein. Von da an öffnet sie sich wie jede andere. Nach einem Update fragt macOS vielleicht noch einmal.

[Apple rät davon ab](https://support.apple.com/de-de/guide/mac-help/mh40616/mac), bei jeder App, die es nicht geprüft hat, denn Schadsoftware bittet um dieselben Schritte. Mach es also nur mit einer Datei von dieser Seite. Touch ID geht in dieser Version nicht. Hast du ein Passwort gesetzt, öffnet das die App.

### Linux

`sudo apt install ./melrakki-preview_0.0.1_amd64.deb` im Ordner mit der Datei.

### Android

**Diese Version hat noch kein Mensch auf einem Telefon ausprobiert.** Sie wurde nur auf einem simulierten gestartet. Dein Telefon fragt, ob dein Browser Apps installieren darf.

Eine neuere Version lässt sich nicht über diese installieren, weil vorerst jede einen eigenen Schlüssel hat. Du musst die alte zuerst entfernen. **Damit wird gelöscht, was die App auf dem Telefon gespeichert hat.** Halte also den Wiederherstellungsschlüssel deines Matrix-Kontos bereit.

### Deine Daten später

Die Vorschau ist eine eigene App neben der richtigen. **Ihre Daten ziehen nicht von selbst um.** In der richtigen App meldest du dich neu an und gibst den Wiederherstellungsschlüssel deines Matrix-Kontos ein; dann kommen deine Nachrichten von deinem Server zurück. Das geht nur, wenn die Sicherung deiner Nachrichtenschlüssel an ist. Sorg also dafür, dass du diesen Schlüssel aufgeschrieben hast. Er hat 12 Gruppen. Der mit 13 Gruppen, den du beim Schützen der App bekommst, öffnet sie nur auf diesem Gerät. Was nur dieses Gerät hat, etwa Entwürfe, bleibt zurück.

### Eine Datei prüfen

In `SHA256SUMS` stehen die Prüfsummen: `sha256sum --check --ignore-missing SHA256SUMS`, auf dem Mac `shasum -a 256 --check --ignore-missing SHA256SUMS`. Mit [GitHubs eigenem Programm](https://cli.github.com) siehst du, dass eine Datei hier aus dem öffentlichen Quelltext gebaut wurde: `gh attestation verify <Datei> --repo nurkert/Melrakki-Messenger`.

Etwas stimmt nicht? [Schreib ein Issue](https://github.com/nurkert/Melrakki-Messenger/issues), gern auf Deutsch. Eine Schwachstelle in der Sicherheit melde bitte auf dem [privaten Weg](https://github.com/nurkert/Melrakki-Messenger/blob/preview-v0.0.1/SECURITY.md).
