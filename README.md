# loeti-way

`lw` verwaltet pro Kunde die Zugänge, die Coding-Agents in [Asylum](https://github.com/inventage-ai/asylum)-Containern bekommen:

- **Tokens** von Anbietern wie GitHub, für den ganzen Kunden oder ein einzelnes Projekt
- weitere Werte aus den Vaults des Kunden (z.B. ein Maven-Passwort)

Gelesen wird alles von einem **Proton-Pass-Agent** des Kunden (ein PAT mit Audit-Log), aus den Vaults des Kunden. Die Tokens der Proton-Agents selbst liegen im **Token-Vault**; lesen darf ihn nur der **Host-Agent**. Den meldet `lw` nur kurz an, wenn sich der Agent eines Kunden anmelden muss, und dafür braucht es Touch ID. Wechselst du in einen Kunden- oder Projektordner, ruft die `.envrc` `lw env` auf: Das setzt die Variablen des Ordners (z.B. `LW_ENV_GH_TOKEN`), Asylum reicht sie in den Container weiter. Im Container gibt es kein `pass-cli` und keinen Proton-Token. Hintergrund: [Asylum-Setup](https://github.com/loeti/agent-skills/blob/main/docs/asylum-setup.md).

Dein eigenes Proton-Konto meldet `lw` nur an, solange ein Befehl es braucht, und meldet es danach wieder ab.

## Modell

```
/Volumes/Code/
├── customers/
│   ├── KundeA/
│   │   ├── .loeti-way.yaml     Vaults, Rollen, tokens, env
│   │   ├── .envrc              eval "$(lw env)"
│   │   ├── projekt-a1/
│   │   └── projekt-a2/
│   │       ├── .loeti-way-project.yaml   optional: eigener Vault, eigene Tokens und env
│   │       └── .envrc                    eval "$(lw env)"
│   └── KundeB/…
├── firma/.loeti-way.yaml
└── loeti/.loeti-way.yaml

Proton Pass
├── agent-kundea                          Tokens des Kunden: "GitHub Token", …
├── agent-kundea-projekt-a2               Tokens nur für projekt-a2 (vault: own), gleiche Titel
├── agent-kundea-infra, …                 weitere Werte für env, je nach Konfiguration
├── lw-tokens                             nur Tokens der Proton-Agents: "<Kunde> Proton Agent";
│                                         dein Konto und der Host-Agent (nur lesen)
└── alle anderen                          privat, lw gibt sie nie frei

~/.config/loeti-way/host-token            Token des Host-Agents, verschlüsselt mit host-key (0600)
~/.config/loeti-way/host-key              Schlüssel in der Secure Enclave, nur mit Touch ID nutzbar (0600)
~/.config/loeti-way/customers.yaml        von lw apply bestätigte Kunden und Projekte: Agent, Vaults, was lw env liest
~/.cache/loeti-way/sessions/              Anmeldungen von pass-cli, verschlüsselt mit einem Schlüssel aus dem Schlüsselbund
~/.cache/loeti-way/agents.yaml            Ablaufdaten der Agents, zuletzt mit deinem Konto gesehen
```

## Anmeldungen

`lw` ruft `pass-cli` immer mit einem eigenen `PROTON_PASS_SESSION_DIR` auf. Die normale Anmeldung von `pass-cli`, die jeder Prozess deines macOS-Benutzers finden würde, bleibt leer.

`pass-cli` verschlüsselt jede Anmeldung. Den Schlüssel dafür legt `lw` in deinem Schlüsselbund ab (`loeti-way`, `pass-cli-session-key`) und gibt ihn `pass-cli` über die Umgebung (`PROTON_PASS_KEY_PROVIDER=env`). Lesen darf ihn nur `lw`, also nützen die Session-Ordner einem anderen Prozess nichts, auch nicht über `pass-cli`. Nach einem neuen Build von `lw` fragt macOS einmal, ob `lw` den Schlüssel lesen darf: «Immer erlauben».

| Anmeldung | Wer | Wie lange | Wofür |
|---|---|---|---|
| `host-…` | Host-Agent, nur Viewer auf `lw-tokens` | einige Sekunden, je `lw`-Prozess ein Ordner | Token eines Kunden-Agents lesen, wenn dieser sich anmelden muss (Touch ID); `lw host` |
| `agent-<kunde>` | Agent des Kunden | bis pass-cli sie beendet (bei Agents laut Doku 2 Stunden) | Tokens und `env` des Kunden und seiner Projekte |
| `account` | dein Konto, Login im Browser | nur während des Befehls | `apply`, `renew`, `token` (zum Ablegen), `audit`, `status --konto`, `host --setup/--renew` |

Eine `.loeti-way.yaml` oder `.loeti-way-project.yaml` kann in einem Ordner liegen, in den ein Agent schreibt, und sie bestimmt, was gelesen wird. Darum gilt ein Kunde erst, wenn du ihn mit `lw apply` bestätigt hast: `lw` trägt Ordner, Kundenname, Agent, Vaults und jede Variable mit ihrer Referenz in `customers.yaml` ein, für den Kunden und für jedes Projekt. `lw env` und alle anderen Befehle lehnen eine Konfiguration ab, die dort fehlt oder davon abweicht; bei einem Projekt gilt das nur für den Projektordner. Ein Vault, aus dem ein Kunde Werte liest, darf keinem anderen Kunden freigegeben sein. Ausnahme sind Vaults in `shared_vaults` (`config.yaml`) mit Werten für alle, etwa Nexus: die bekommt jeder Kunde nur als viewer, und ein Vault mit den Tokens eines Kunden kann nie gemeinsam sein. Nach jedem Anmelden prüft `lw` ausserdem, ob wirklich der erwartete Agent angemeldet ist.

Startest du auf dem Mac aus Versehen einen Agent, findet `pass-cli` keine Anmeldung, und in der Umgebung liegen nur die Werte des Ordners. `host-token` ist mit einem Schlüssel der Secure Enclave verschlüsselt; entschlüsseln geht nur mit Touch ID (bzw. deinem Passwort, wo es kein Touch ID gibt). Ein Prozess, der es darauf anlegt, kann `lw env` in einem bestätigten Ordner aufrufen und bekommt dessen Werte, solange der Agent des Kunden angemeldet ist; die Tokens der Proton-Agents bekommt er nicht ohne deinen Finger. Jeder Zugriff des Host-Agents steht im Audit-Log: `lw audit --host`.

## Vault-Namen

Zwei Vorsilben sind reserviert, `lw` setzt sie durch:

| Vorsilbe | Wer liest | Beispiele |
|---|---|---|
| `agent-` | der Agent des Kunden | `agent-kundea`, `agent-kundea-infra`, `agent-kundea-projekt-a2` |
| `lw-` | dein Konto und der Host-Agent, nie ein Kunden-Agent | `lw-tokens` |
| keine davon | privat | `Persönlich`, `Firma`, … |

- Nach der Vorsilbe folgen Kleinbuchstaben und Ziffern, mit `-` getrennt. So braucht es weder in der Shell noch in `pass://`-Referenzen Anführungszeichen.
- Der Kundenteil entspricht dem Kundennamen in Kleinbuchstaben, `lw init` trägt `agent-<kunde>` ein. Dort liegen die Tokens des Kunden. Der eigene Vault eines Projekts heisst `agent-<kunde>-<projektordner>`; beide Namen sind fest.
- Einen zweiten Vault (`agent-kundea-infra`) nur anlegen, wenn er Einträge anderer Vertraulichkeit enthält: Ein Agent bekommt immer den ganzen Vault.
- `lw` lehnt in `proton.vaults` jeden Vault ohne `agent-` ab und verlangt für den Token-Vault `lw-`.
- Ist einem Agent ein anderer Vault freigegeben (z.B. von Hand in Proton), meldet `lw status` das, und `lw apply` entzieht ihn. Beim Host-Agent macht das `lw host --setup`.
- Vaults legt `lw` nicht an: `pass-cli vault create --name agent-kundea`.

## Kundenkonfiguration

```yaml
# /Volumes/Code/customers/KundeA/.loeti-way.yaml
customer: KundeA

proton:
  # agent: agent-kundea        # Standard: agent-<kunde>
  expiration: 3m                # 1w, 1m, 3m, 6m, 1y
  vaults:
    - name: agent-kundea
      role: viewer              # viewer (Standard), editor, manager
    - name: agent-kundea-infra
      role: viewer

tokens:                         # optional, je Anbieter
  github:
    owner: kundea-org           # Organisation oder Benutzer, dem die Repos gehören
    expires_in_days: 90
    repositories: [web, api]    # Erinnerung, GitHub kann sie nicht vorauswählen
    permissions:                # Standard: contents und pull_requests: write
      contents: write
      pull_requests: write
    # token_name: KundeA_PAT    # Name auf GitHub, Standard: "<Kunde>_PAT"
    # variable: GH_TOKEN        # Name im Container

env:                            # optional: lw env setzt diese Variablen
  MAVEN_PASSWORD: pass://agent-kundea/Maven/password
```

`lw` lehnt eine Konfiguration ab, die dem Agent den Token-Vault oder einen Vault ohne `agent-` freigeben würde.

### tokens

Jeder Anbieter hat einen festen Ablageort und Titel. Ein Token des Kunden liegt in `agent-<kunde>`, als Notiz mit dem Token als Inhalt:

| Anbieter | Titel | Variable (Standard) | Hilfe | Prüfung in `lw status` |
|---|---|---|---|---|
| `github` | `GitHub Token` | `GH_TOKEN` | `lw token github`: Formular vorausgefüllt, Token prüfen und ablegen | Ablaufdatum, welche Repos er abdeckt |

Weitere Anbieter (Bitbucket, LLM-Anbieter, …) kommen als Erweiterung dazu. Einen Token von Hand anzulegen geht immer: richtiger Vault, richtiger Titel. `agent-<kunde>` muss in `proton.vaults` stehen.

### env

`lw env` liest jede Referenz mit dem Agent des Kunden. Auf dem Mac heisst die Variable immer `LW_ENV_<NAME>`, erst Asylum gibt ihr im Container den eigentlichen Namen (`env-from-host`, siehe [Einmalig](#einmalig)). So wirkt eine Variable wie `NODE_OPTIONS` nie auf Programme auf dem Mac.

- Die Referenz hat die Form `pass://<vault>/<eintrag>/<feld>`, der Vault muss in `proton.vaults` stehen.
- Variablennamen bestehen aus `A-Z`, `0-9` und `_`. Einige Namen sind auch für den Container gesperrt: `PATH`, `HOME`, `DYLD_*`, `LD_*`, `PROTON_PASS_*`, `GIT_*`, `ASYLUM_*` und weitere. Eine Variable darf nicht zugleich von einem Token und aus `env` kommen.

## Projekte

Ohne Projektdatei bekommt ein Ordner, was der Kunde exportiert. Das ist der Normalfall, etwa bei Bitbucket, das Tokens nur pro Kunde ausstellt. Ein Fine-grained PAT von GitHub hat aber für alle ausgewählten Repos dieselben Rechte: Ein Agent in Projekt A kann mit dem Token des Kunden auch in Projekt B schreiben. Soll ein Projekt eigene Tokens oder Werte haben, bekommt es eine `.loeti-way-project.yaml`:

```yaml
# /Volumes/Code/customers/KundeA/projekt-a2/.loeti-way-project.yaml
vault: own                      # agent-kundea-projekt-a2, in proton.vaults des Kunden freigeben
tokens:
  github:                       # ersetzt den GitHub-Token des Kunden in diesem Ordner
    owner: kundea-org           # fehlende Werte kommen vom Kunden
    token_name: kundea_projekt-a2_PAT   # Standard: "<Kunde>_<Projekt>_PAT"
    repositories: [projekt-a2]  # Standard: [<projekt>]
env:                            # ergänzt bzw. ersetzt die Werte des Kunden
  DB_PASSWORD: pass://agent-kundea-projekt-a2/DB/password
```

- Eigene Tokens liegen im Vault des Projekts (`vault: own`), mit denselben Titeln wie beim Kunden. Ohne `vault: own` gibt es keine eigenen Tokens.
- Gelesen wird mit dem Agent des Kunden. Den Projekt-Vault gibst du ihm in `proton.vaults` frei, `lw apply` registriert das Projekt.
- Ist die Projektdatei kaputt oder nicht registriert, setzt `lw env` im Projektordner nichts; es gibt keinen Rückfall auf die breiteren Werte des Kunden.
- Das Projekt heisst immer wie sein Ordner, `project` ist nur erlaubt, wenn es den Ordnernamen wiederholt. Ergeben zwei Ordner denselben Vault-Namen (`x y` und `x-y`), lehnt `lw` beide ab.
- `lw init --project` legt die Datei und eine `.envrc` an und trägt beide in `.git/info/exclude` ein, falls der Ordner ein git-Repo ist. `lw` sucht Projekte bis 2 Ebenen unter dem Kundenordner.

`token_name` muss zum Namen des Tokens auf GitHub passen, sonst schickt dich `lw token github` beim Erneuern zum falschen Token.

## Globale Einstellungen

`~/.config/loeti-way/config.yaml`, alles optional:

```yaml
root: /Volumes/Code          # hier sucht lw nach Kunden (bis 3 Ebenen tief)
token_vault: lw-tokens       # muss mit lw- beginnen
host_agent: lw-host          # Name des Host-Agents in Proton Pass
warn_days: 14                # ab hier meldet `lw status` ablaufende Tokens
shared_vaults:               # Firmen-Vaults, die mehrere Kunden lesen dürfen (nur viewer)
  - agent-inventage-infra
```

Umgebungsvariablen: `LW_ROOT`, `LW_TOKEN_VAULT`, `LW_PASS_CLI` (Pfad zu `pass-cli`), `XDG_CONFIG_HOME`, `XDG_CACHE_HOME`.

## Kommandos

`lw` läuft auf dem Mac. Ohne Kundenangabe gilt die `.loeti-way.yaml` im aktuellen Verzeichnis oder darüber.

| Kommando | Konto | Wirkung |
|---|---|---|
| `env [ordner]` | nein | `export`-Zeilen für die `.envrc`. Probleme auf stderr, betroffene Variablen werden entfernt, Status immer 0. Im Terminal ohne Werte |
| `host` | nein | `host-token` älterer Versionen verschlüsseln, Anmeldung des Host-Agents prüfen (Touch ID) |
| `host --setup [-y]` | ja | Host-Agent anlegen, falls er fehlt; nur `lw-tokens` als Viewer freigeben, andere Freigaben entziehen |
| `host --renew [--expiration 3m]` | ja | Token des Host-Agents erneuern und verschlüsselt in `host-token` schreiben |
| `host --set-token` | nein | Einen vorhandenen Token verschlüsselt in `host-token` ablegen und anmelden |
| `status [kunde] [--offline]` | nein | Was zu tun ist, siehe [Status](#status). Status 1, wenn etwas zu tun ist |
| `status --konto` | ja | Zusätzlich die Rechte aller Agents und aktuelle Ablaufdaten |
| `init [ordner] [--github-owner org] [--project]` | nein | `.loeti-way.yaml` (bzw. mit `--project` `.loeti-way-project.yaml`) und `.envrc` anlegen, bestehende Dateien bleiben |
| `apply [kunde] [--dry-run] [-y]` | ja | Kunde und Projekte in `customers.yaml` bestätigen; Agent anlegen, falls er fehlt; Vault-Rechte abgleichen (fehlende freigeben, andere entziehen) |
| `renew [kunde] [--expiration 6m] [-y]` | ja | Agent-Token erneuern und ablegen. Der alte wird sofort ungültig |
| `token github [kunde] [--project name] [--new] [--no-open]` | zum Ablegen | GitHub-Formular öffnen (vorausgefüllt bzw. "Regenerate"), Token einfügen, prüfen, in `agent-<kunde>` bzw. im Projekt-Vault ablegen. Ohne Kundenangabe gilt der Token, den `lw env` im aktuellen Ordner setzt |
| `audit [kunde] [--host] [--limit 50]` | ja | Was der Agent (bzw. der Host-Agent) gelesen hat, mit Begründung (`pass-cli agent monitor`) |

Item- und Ordner-Freigaben, die nicht in der Konfiguration stehen, zeigt `lw` an, ändert sie aber nicht.

## Status

`lw status` braucht dein Konto nicht. Es zeigt pro Kunde, was zu tun ist (`!`), was stimmt (`✓`) und Hinweise (`·`):

- **Host-Agent:** `host-token` verschlüsselt, Ablaufdatum; mit `--konto` die Notizen in `lw-tokens`. Angemeldet wird er nur, wenn sich ein Kunden-Agent anmelden muss (Touch ID), sonst prüft das `lw host`. Ausserdem, ob die normale Anmeldung von `pass-cli` leer ist; ist dort dein Konto angemeldet, kann jeder Prozess es benutzen.
- **Kunde:** in `customers.yaml` bestätigt und unverändert, Ablaufdatum des Agents, mit `--konto` sein Token in `lw-tokens`, `.envrc` lädt `lw env`.
- **Tokens und env** von Kunde und Projekten, mit dem Agent des Kunden: Notiz bzw. Eintrag vorhanden; beim GitHub-Token das Ablaufdatum laut GitHub. Projekte zusätzlich: registriert.
- **Jedes git-Repo** bis 2 Ebenen unter dem Kunden: lädt eine eigene `.envrc` `lw env`, gibt es für ein GitHub-Repo einen GitHub-Token, und deckt er das Repo aus `origin` ab (GitHub antwortet sonst mit 404)?
- **Repos ohne Kunde** unter `root`: Sie bekommen keine Tokens.

Ablaufdaten der Proton-Agents kennt nur dein Konto. `lw` hält sie bei jedem Befehl mit Konto in `~/.cache/loeti-way/agents.yaml` fest; `status` zeigt sie mit "Stand". Die Rechte der Agents prüft nur `lw status --konto`. Ob direnv eine `.envrc` erlaubt hat (`direnv allow`), prüft `lw` nicht.

## Einmalig

```sh
pass-cli vault create --name lw-tokens
lw host --setup                       # Host-Agent anlegen, Token verschlüsselt in host-token, anmelden
```

Hast du den Host-Agent schon in Proton angelegt: `lw host --set-token`, danach `lw host --setup`, um seine Rechte zu prüfen.

Ein unverschlüsselter `host-token` aus einer älteren Version: `lw host` verschlüsselt ihn und räumt die bleibende Host-Anmeldung weg. Bis dahin verweigern `lw env` und `lw status` ihn.

In `~/.asylum/config.yaml` (nicht gesetzte Variablen überspringt Asylum, die Liste darf also alle Kunden abdecken):

```yaml
env-from-host:
  GH_TOKEN: LW_ENV_GH_TOKEN               # je Variable eines Tokens
  MAVEN_PASSWORD: LW_ENV_MAVEN_PASSWORD   # je Name aus env
```

`lw` muss für direnv im `PATH` liegen.

## Neuer Kunde

```sh
pass-cli vault create --name agent-kundea
cd /Volumes/Code/customers/KundeA
lw init --github-owner kundea-org
$EDITOR .loeti-way.yaml
lw apply
lw token github
direnv allow
```

Nach `renew` oder `token`: `direnv reload` in offenen Shells, dann alle Asylum-Sitzungen des Kunden beenden. Der Token gilt ab der Erstellung des Containers.

## Sicherheit

- Tokens gehen nie als Argument an `pass-cli` (sichtbar in `ps`), sondern über stdin oder die Umgebung. Variablen `PROTON_PASS_*` aus deiner Shell gibt `lw` nicht an `pass-cli` weiter.
- Ein neuer Token wird zuerst abgelegt, erst dann wird die alte Notiz gelöscht. Scheitert das Ablegen, zeigt `lw` den Token einmal an, statt ihn zu verlieren.
- `host-token` ist mit einem Schlüssel der Secure Enclave verschlüsselt (ECIES mit P-256, AES-GCM). Der private Schlüssel verlässt den Chip nie; `host-key` ist nur ein Verweis, der auf diesem Mac funktioniert. Verschlüsseln braucht nur den öffentlichen Schlüssel, `lw host --renew` also kein Touch ID, entschlüsseln schon.
- `host-token` und `host-key` werden von Anfang an mit `0600` geschrieben; ist eine Datei für andere lesbar, verweigert `lw` sie.
- Der Host-Agent ist nur angemeldet, solange `lw` den Token eines Kunden-Agents liest, in einem eigenen Ordner pro Prozess, danach meldet `lw` ihn ab und löscht den Ordner. Übrig gebliebene Ordner (z.B. nach einem Absturz) räumt der nächste Aufruf nach 10 Minuten weg.
- Vor `apply` und `renew` prüft `lw`, ob es den Token-Vault gibt, vor dem Ablegen eines Tokens den Vault des Kunden bzw. Projekts.

## Häufige Fragen

### Host-Token und Host-Agent

**Wo liegt der Token des Host-Agents?**
In `~/.config/loeti-way/host-token` auf dem Mac (bzw. unter `$XDG_CONFIG_HOME`), verschlüsselt mit einem Schlüssel der Secure Enclave (`host-key`). Entschlüsseln geht nur auf diesem Mac und nur mit Touch ID bzw. deinem Passwort. Beide Dateien haben `0600`, der Ordner `0700`. Im Asylum-Container gibt es weder diese Dateien noch `pass-cli` noch einen Proton-Token.

**Kann ein Agent mit `host-token` alles?**
Nein, aber viel. Der Host-Agent darf nur `lw-tokens` lesen. Dort liegen aber die Tokens aller Kunden-Agents: Wer den entschlüsselten Token hat, kann sich als jeder Kunden-Agent anmelden und damit alle `agent-…`-Vaults lesen, mit der Rolle des jeweiligen Agents (bei `editor` auch schreiben). Nicht erreichbar sind dein Konto und deine privaten Vaults. Ausserdem kann er keine Agents anlegen oder erneuern und keine Freigaben ändern. Jeder Zugriff steht im Audit-Log (`lw audit --host`, `lw audit <kunde>`). `lw host --renew` bzw. `lw renew <kunde>` machen einen Token sofort ungültig.

Ein Agent im Container kommt nicht an die Datei. Ein Prozess, der auf dem Mac als dein Benutzer läuft, etwa ein Agent, den du aus Versehen ausserhalb von Asylum startest, kommt an die Datei, aber ohne deinen Finger nicht an den Token.

**Und die Anmeldungen in `~/.cache/loeti-way/sessions/`?**
Der Host-Agent bleibt nicht angemeldet. Die Anmeldungen `agent-<kunde>` bleiben, sind aber mit einem Schlüssel verschlüsselt, den nur `lw` aus dem Schlüsselbund bekommt. Ein Prozess deines Benutzers kann sie deshalb nicht direkt mit `pass-cli` benutzen. Er kann aber `lw env` in einem bestätigten Ordner aufrufen und bekommt so die Werte dieses Ordners, wie bei jedem `cd`. Vollständig trennen würde nur ein eigener macOS-Benutzer für `lw`.

**Wozu überhaupt ein Host-Agent?**
Die Tokens der Kunden-Agents müssen irgendwo liegen. Die Alternativen: Dein Konto bleibt angemeldet (Zugriff auf alles, auch auf private Vaults), oder die Tokens liegen als Dateien auf dem Mac (kein Audit-Log, kein zentrales Widerrufen). Der Host-Agent ist der kleinste Zugang, mit dem es geht.

### Container

**Was sieht ein Agent im Container?**
Nur die Variablen seines Ordners, z.B. `GH_TOKEN`. Auf dem Mac heissen sie `LW_ENV_<NAME>`, erst Asylum gibt ihnen den eigentlichen Namen.

**Kann ein Agent `.loeti-way.yaml` ändern und sich so mehr holen?**
Nein. Es gilt nur, was in `customers.yaml` steht, und das schreibt nur `lw apply` nach deiner Bestätigung. Weicht eine Konfiguration davon ab, verweigert `lw env` sie. Ist eine Projektdatei kaputt oder nicht registriert, setzt `lw env` im Projektordner nichts, auch nicht die Werte des Kunden.

**Kann ein Agent den GitHub-Token abziehen?**
Ja, was im Container liegt, kann er lesen. Darum ist der Token begrenzt: Fine-grained PAT, nur die gewählten Repos, standardmässig nur `contents` und `pull_requests`, mit Ablaufdatum. Erneuern geht jederzeit mit `lw token github`.

**Kann ein Agent in Projekt A in die Repos von Projekt B schreiben?**
Mit dem Token des Kunden ja, ein Fine-grained PAT hat für alle gewählten Repos dieselben Rechte. Dagegen hilft ein eigener Token für das Projekt, siehe [Projekte](#projekte).

### Kunden

**Kommt Kunde A an die Werte von Kunde B?**
Nein. Jeder Kunde hat einen eigenen Agent und eigene Vaults, und ein Vault, aus dem ein Kunde liest, darf keinem anderen freigegeben sein. Ausnahme sind `shared_vaults` wie Nexus: nur als viewer, und nie ein Vault mit den Tokens eines Kunden. Nach jedem Anmelden prüft `lw`, ob der erwartete Agent angemeldet ist, und liest sonst nichts.

**Und wenn jemand in Proton von Hand mehr freigibt?**
`lw status --konto` meldet es, `lw apply` (beim Host-Agent `lw host --setup`) entzieht fremde Vault-Freigaben. Freigaben einzelner Einträge oder Ordner zeigt `lw` nur an.

### Betrieb

**Wann fragt `lw` nach Touch ID?**
Wenn sich der Agent eines Kunden neu anmelden muss: beim ersten `cd` in einen Kundenordner und danach, wenn `pass-cli` die Anmeldung beendet hat (bei Agents laut Doku nach 2 Stunden). Ausserdem bei `lw host`. Lehnst du ab, setzt `lw env` die Werte des Ordners nicht.

**Wie lange ist mein Proton-Konto angemeldet?**
Nur während eines Befehls, der es braucht. Die Anmeldung läuft über den Browser in einem eigenen Session-Ordner, danach meldet `lw` ab und löscht den Ordner. `lw status` warnt, wenn in der normalen Anmeldung von `pass-cli` dein Konto steckt.

**Tauchen Tokens in `ps` oder in Fehlermeldungen auf?**
Nein, siehe [Sicherheit](#sicherheit). Bei Fehlern gibt `lw` auch die Antwort von `pass-cli` nicht aus.

**Was passiert, wenn Proton nicht erreichbar ist?**
`lw env` scheitert nie. Was es nicht lesen kann, entfernt es aus der Umgebung, und der Container startet ohne diese Werte.

**Ich habe einen Token erneuert, warum sieht ihn der Container nicht?**
Ein Container bekommt die Werte beim Erstellen. `direnv reload` in offenen Shells, dann die Asylum-Sitzungen des Kunden neu starten.

**Wie merke ich, dass etwas abläuft?**
`lw status` zeigt die Ablaufdaten der Agents und der GitHub-Tokens und warnt ab `warn_days` (Standard 14 Tage).

**Ein Token ist geleakt, was tun?**
GitHub-Token: `lw token github`. Kunden-Agent: `lw renew <kunde>`. Host-Agent: `lw host --renew`. Der alte Proton-Token ist danach sofort ungültig, den alten GitHub-Token löscht oder erneuert das Formular auf GitHub. Was damit gelesen wurde, zeigt `lw audit`.

## Installation

```sh
# /Volumes/Tools/bin oder ein anderer Ordner im PATH
swift build -c release &&
  rm -f /Volumes/Tools/bin/{lw,lb} &&
  cp .build/release/{lw,lb} /Volumes/Tools/bin/
```

Die alten Programme immer zuerst löschen. Überschreibt `cp` sie, passt die von macOS gemerkte Signatur nicht mehr, und das neue Programm wird beim Start sofort beendet (`killed`).

## loeti-bench (`lb`)

Ein eigenes Programm ohne Zugriff auf Secrets, das auf dem Mac Dateien zeigt, Swift-Code formatiert und Mitteilungen anzeigt. Es öffnet und formatiert nur, was im aktuellen Ordner liegt.

```sh
lb open README.md --line 12     # in Zed öffnen
lb notify "Tests sind durch"    # macOS-Mitteilung
lb format Sources/**/*.swift    # mit swift format, braucht eine .swift-format im Projekt
lb mcp                          # MCP-Server für Agents (open_in_editor, notify, format_swift)
lb mcp --folders                # dito, open_in_editor öffnet auch Ordner
lb mcp --tuist                  # eigener Server nur mit tuist_install und tuist_generate
```

Agents können über `lb mcp` nur Dateien öffnen, Ordner erst mit `lb mcp --folders`: Zed liest aus einem Ordner auch `.zed`, und das kann ein Agent geschrieben haben. Davor schützt der Restricted Mode von Zed. Lass darum in den Zed-Einstellungen unter «Security» die Option «Trust All Projects By Default» ausgeschaltet, auch wenn du selbst `lb open .` verwendest, und vertraue nie einem übergeordneten Ordner wie `/Volumes/Code`.

Liegt `zed` nicht im `PATH`, setze `LB_ZED` auf den vollen Pfad, für Tuist `LB_TUIST`.

### In Asylum freigeben

In `~/.asylum/config.yaml` auf dem Mac, wirksam ab der nächsten Session:

```yaml
kits:
  host-mcp:
    servers:
      lb:                                      # ohne projects: für alle Projekte
        command: ["/Volumes/Tools/bin/lb", "mcp"]   # für Ordner zusätzlich "--folders"
        env: {LB_ZED: "/usr/local/bin/zed"}
      lb-tuist:                                # zusätzlich, nur für einzelne Projekte
        command: ["/Volumes/Tools/bin/lb", "mcp", "--tuist"]
        env: {LB_TUIST: "/opt/homebrew/bin/tuist"}
        projects: ["/Volumes/Code/…/meine-app"]
```

`--tuist` hebt die Abschottung des Containers auf: Tuist führt `Project.swift` und die anderen Manifeste auf dem Mac aus, standardmässig ohne Sandbox, und ein Agent kann sie schreiben. Gib es nur für eigene Projekte frei.
