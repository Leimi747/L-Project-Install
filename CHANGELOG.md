# Was ist neu

Alle Änderungen an L'Project, die neueste Version zuerst.

## 1.8.0 (Dezember 2026)

### Anmelden mit Sicherheitsschlüssel oder Passkey

- Auf der Login-Seite gibt es den Knopf **Mit Sicherheitsschlüssel anmelden**. Damit meldest du dich ohne Passwort an: mit einem Hardware-Schlüssel (z. B. YubiKey), mit Windows Hello, Touch ID oder einem Passkey auf dem Smartphone.
- Einen Schlüssel fügst du unter **Profil → Sicherheitsschlüssel und Passkeys** hinzu. Gib ihm einen Namen, klicke **Schlüssel hinzufügen** und berühre den Schlüssel bzw. bestätige mit Fingerabdruck oder PIN. Du kannst mehrere Schlüssel hinzufügen, umbenennen und wieder entfernen.
- Ältere Schlüssel, die keinen Benutzernamen speichern: zuerst die E-Mail-Adresse eintragen, dann auf **Mit Sicherheitsschlüssel anmelden** klicken.
- Passwort, Microsoft- und Firmen-Anmeldung funktionieren weiter wie bisher. Der letzte Anmeldeweg eines Kontos lässt sich nicht entfernen.
- **Administration:** In der Benutzerverwaltung sind die Schlüssel eines Benutzers sichtbar und lassen sich entfernen, z. B. wenn einer verloren ging.

## 1.7.5 (Dezember 2026)

### Roadmap und Gantt: Namensspalte verbreitern

- **Roadmap:** Lange Projektnamen werden jetzt vollständig angezeigt (umbrochen statt abgeschnitten).
- **Roadmap und Gantt:** Die Spalte mit den Projekt- bzw. Task-Namen lässt sich verbreitern oder schmaler machen. Dazu den rechten Rand der Spaltenüberschrift („Projekt“ bzw. „Task“) mit der Maus ziehen. Die Breite bleibt in deinem Browser gespeichert. Doppelklick auf den Rand stellt die Standardbreite wieder her.

### Gantt: Gelöschtes verschwindet sofort

- Wird im Gantt ein Eintrag gelöscht (Task, Meilenstein, Phase, Entscheidung, Risiko oder Issue), verschwindet er sofort aus der Anzeige. Bei Entscheidungen, Risiken und Issues war bisher ein Neuladen der Seite nötig, auch nach Änderungen.

## 1.7.4 (Dezember 2026)

### Atlassian-Konto: Abgleich nicht mehr fälschlich gesperrt

- Einige Zeit nach dem Verbinden meldete L'Project „Dem Atlassian-Konto fehlen Rechte für Jira … Bitte neu verbinden“, obwohl die Rechte erteilt waren. Beim automatischen Erneuern der Anmeldung hat L'Project die Liste der Rechte durch eine unvollständige Antwort von Atlassian ersetzt. Die Liste aus der Anmeldung bleibt jetzt erhalten.
- Fehlen tatsächlich Rechte, sperrt L'Project den Abgleich nicht mehr vorab. Der Hinweis auf die fehlenden Rechte erscheint nur noch, wenn Atlassian einen Zugriff ablehnt.
- Wer die Meldung schon gesehen hat: das Atlassian-Konto im Profil einmal **neu verbinden**.

## 1.7.3 (Dezember 2026)

### Confluence: Ordner als Ablageort

- In den Projekteinstellungen unter **Integrationen → Confluence** kann statt einer Elternseite auch ein **Confluence-Ordner** angegeben werden (die Zahl aus der Adresse …/folder/123456). „Prüfen“ zeigt dann „Ordner: …“. Ordner gibt es nur in Confluence Cloud.
- Wer Confluence mit dem **eigenen Atlassian-Konto** abgleicht: In der Atlassian Developer Console bei der App das Recht `read:folder:confluence` ergänzen und das Konto danach neu verbinden. Ohne dieses Recht läuft der Abgleich weiter, nur Ordner lassen sich nicht prüfen.

## 1.7.2 (Dezember 2026)

### Atlassian-Konto: falscher Hinweis „Rechte für Confluence fehlen noch“

- Nach dem Neu-Verbinden mit den neuen Confluence-Rechten zeigte das Profil weiterhin „Rechte für Confluence fehlen noch. Bitte neu verbinden.“, obwohl alles stimmte. Der Hinweis prüft jetzt dieselben Rechte wie der Abgleich selbst.

## 1.7.1 (Dezember 2026)

### Confluence-Übertragung repariert

- Die Übertragung nach **Confluence Cloud** schlug mit „Fehler 410 … This deprecated endpoint has been removed“ fehl, weil Atlassian alte Schnittstellen abgeschaltet hat. L'Project legt Seiten in der Cloud jetzt über die neue Confluence-Schnittstelle (REST API v2) an und aktualisiert sie dort. Confluence Data Center / Server funktioniert unverändert.
- Wer Confluence mit dem **eigenen Atlassian-Konto** abgleicht: Die Administration muss in der Atlassian Developer Console bei der App drei Rechte ergänzen (`read:space:confluence`, `read:page:confluence`, `write:page:confluence`). Danach das Atlassian-Konto in L'Project einmal neu verbinden.

## 1.7.0 (Dezember 2026)

### Updates aus der Oberfläche

- Unter **Konfiguration → System** sieht die Administration, ob es eine neue Version gibt und was sich darin ändert.
- Mit **Jetzt aktualisieren** startet das Update direkt aus der App. Vorher wird die Datenbank gesichert; schlägt etwas fehl, läuft automatisch wieder die bisherige Version.
- Fortschritt, Protokoll und Ergebnis erscheinen auf derselben Seite. Jedes Update steht im Audit Log.
- Auf dem Server braucht es dafür einmalig einen kleinen Update-Dienst. Neue Installationen richten ihn automatisch ein; bestehende Server mit `sudo ./update-agent.sh --install` (siehe Anleitung).

## 1.6.0 (Dezember 2026)

### Aufwand in Personentagen (neuer Reiter „Aufwand“)

- Im Projekt gibt es den neuen Reiter **Aufwand**. Dort erfassen Sie die Personentage (PT) aus dem Projektantrag, aufgeteilt in **Intern, Fach und Extern**.
- Das **Ist** kommt automatisch aus der Zeiterfassung (Stunden ÷ Stunden pro PT, Standard 8 h). Aufwand ohne Zeiterfassung, z. B. Extern laut Rechnung, lässt sich zusätzlich eintragen.
- Plan, Ist, Restaufwand und Prognose werden **pro Jahr** ausgewiesen. Oben wählen Sie „Alle Jahre“ oder ein einzelnes Jahr.
- Die **Kategorien** lassen sich wie im Budget anpassen: Standardkategorien ausblenden, eigene anlegen und Personen einer Kategorie zuordnen.
- Mit **Rapport speichern** halten Sie den Stand zu einem Stichtag fest, z. B. für den Monatsrapport an den Auftraggeber.
- Änderungen an den Personentagen werden **automatisch gespeichert**, sobald Sie ein Feld verlassen.
- Bei jeder Person legt die Administration fest, ob ihr Aufwand zu Intern, Fach oder Extern zählt.

### Budget pro Jahr

- Das Budget wird jetzt **pro Kostenkategorie und Jahr** erfasst. „Alle Jahre“ zählt die Jahre zusammen.
- Die neue **Übersicht je Jahr** zeigt Ist und Budget pro Kategorie und Jahr.
- Kostenposten und Zeiterfassung zählen im Jahr ihres Datums. Bestehende Budgets wurden dem Startjahr des Projekts zugeordnet.

### Projektampel wird berechnet

- Die Ampel eines Projekts wird jetzt **automatisch berechnet**, aus Terminen, Budget und Risiken. Die Gründe stehen bei der Ampel.
- Die Projektleitung kann die Ampel **mit Begründung übersteuern** und später wieder auf den berechneten Wert zurücksetzen. Übersteuerte Ampeln sind überall mit ✎ markiert.
- Bisher von Hand gesetzte Ampeln wurden zurückgesetzt. Die alten Werte stehen im Verlauf.

### Zeiterfassung

- Neue Seite **Zeiterfassung** in der Seitenleiste: Zeit schnell auf ein Projekt buchen, mit oder ohne Aufgabe.
- Im Dashboard-Widget gibt es dafür einen eigenen Knopf.

### Gantt

- Entscheidungen, Risiken und Issues **ohne Datum** erscheinen jetzt in der linken Leiste unter „Ohne Datum“. Die Liste lässt sich zuklappen.

### Jira und Confluence

- Jede Person kann sich mit dem **eigenen Atlassian-Konto** anmelden. Jira und Confluence zeigen dann genau das, was diese Person dort sehen darf.

### Sicherheit

- Das **Audit Log** sehen nur noch Administratorinnen und Administratoren. Der Verlauf einzelner Projekte, Aufgaben und Dokumente bleibt für die Projektleitung sichtbar.

### Ausserdem

- Diese Seite „Was ist neu“ ist für alle erreichbar, über die Versionsanzeige unten in der Seitenleiste.

## 1.5.0 (Dezember 2026)

- **Erledigte Aufgaben archivieren**: Aufgaben, die seit einer einstellbaren Zeit erledigt sind (Standard 8 Wochen), werden automatisch archiviert. Archivierte Aufgaben lassen sich anzeigen und wiederherstellen.
- **Kanban aufräumen**: Erledigte Karten verschwinden nach einer einstellbaren Zahl von Tagen (Standard 14) aus der Erledigt-Spalte.

## 1.4.1 (Dezember 2026)

- **Sicherere Installation**: Das Update-Skript prüft neue Versionen strenger, bevor es sie installiert, und die Dienste laufen mit weniger Rechten.

## 1.4.0 (Dezember 2026)

- **Öffentliche Installation**: L'Project lässt sich mit einem Installationsskript auf einem eigenen Server einrichten, ohne Zugang zum Quellcode.

## 1.3.0 (November 2026)

- **Update-Skript**: Prüft, ob eine neue Version erschienen ist, erstellt vor dem Update eine Sicherung und kann bei Problemen zurückkehren.

## 1.2.0 (November 2026)

- **Versionsanzeige**: Unter Konfiguration → System sieht die Administration, welche Version läuft.
- **Gantt exportieren** als Bild (PNG), PDF oder Tabelle (CSV).
- **Jira und Confluence** lassen sich optional anbinden: Aufgaben mit Jira-Issues und Confluence-Seiten verknüpfen.

## 1.1.0 (November 2026)

- Die Benachrichtigungsglocke steht oben in der Seitenleiste.
- Daten werden überall als **TT/MM/JJJJ** angezeigt und eingegeben.
- Im Gantt zeigen **Phasenbalken** mit Farbverlauf, in welchem Zeitraum die Aufgaben der Phase liegen.

## 1.0.0 (November 2026)

Die erste Version von L'Project:

- **Anmeldung** mit lokalem Konto, Microsoft (Entra ID) oder LDAP/Active Directory. Die Ersteinrichtung führt ein Assistent im Browser durch.
- **Portfolios und Projekte** mit Vorlagen für klassisches, agiles und hybrides Vorgehen (Scrum, Kanban, SAFe). Projekte lassen sich archivieren.
- **Aufgaben**, Unteraufgaben, Kanban-Board, Backlog, Abhängigkeiten, Meilensteine und Stellvertretungen. „Meine Aufgaben“ zeigt alles, was Ihnen zugewiesen ist.
- **Gantt, Roadmap und Projektstrukturplan** mit Phasen, auch Abhängigkeiten zwischen Meilensteinen verschiedener Projekte.
- **Anforderungen, RAID-Log, Entscheidungen und Änderungsanträge** mit Genehmigung.
- **Dokumentation** pro Projekt mit Freigabe und Versionen.
- **Ressourcen, Zeiterfassung, Auslastung, Budget und Berichte**, mit eigenen Budget-Kategorien.
- **Whiteboards** für Projekte und Portfolios. Notizen lassen sich in Aufgaben umwandeln.
- **Eigene Dashboards** mit Widgets aus allen Bereichen und anklickbaren Kennzahlen.
- **Benachrichtigungen und Automatisierungen**, helles und dunkles Design.
