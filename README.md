# WhatsApp Big Sur – WhatsApp pre macOS Big Sur

Natívna aplikácia pre Mac, ktorá spúšťa **WhatsApp Web vo vstavanom Safari (WebKit)** aj na
**macOS 11 Big Sur**. Nepotrebuješ Chrome ani iný prehliadač.

> Neoficiálny klient – nie je od spoločnosti WhatsApp/Meta. Načítava iba oficiálnu stránku
> `web.whatsapp.com`, prihlasuješ sa cez QR kód ako vo webovom WhatsAppe.

## Čo vie

| Funkcia | Ako |
|---|---|
| **Funguje na Big Sur** | WhatsApp Web odmieta staré Safari iba podľa identifikácie prehliadača (User-Agent). Aplikácia sa ohlási ako novšie Safari a doplní chýbajúce JavaScript funkcie (polyfilly). Stránka stále beží vo **vstavanom WebKite Safari** tvojho Macu. |
| **Bočný panel s poslednými konverzáciami** | Natívny panel ako v aplikácii Agenti: avatar, meno, posledná správa, čas, zelený počet neprečítaných. Sekcie *Pripnuté / Neprečítané / Posledné*, hľadanie (⌘F, Enter hľadá priamo vo WhatsAppe), tlačidlo **Nový chat**. Klik otvorí chat. |
| **Notifikácie o nových správach** | Klasické notifikácie systému macOS s menom a textom správy. Klik na notifikáciu otvorí daný chat. Počet neprečítaných na ikone v Docku. Zatvorením okna (⌘W) aplikácia beží ďalej a stále upozorňuje. Úplne ju ukončíš cez ⌘Q. |
| **Sťahovanie súborov** | Fotky, videá, dokumenty a hlasové správy, ktoré vo WhatsAppe stiahneš, sa uložia do priečinka **Stiahnuté** (dá sa zmeniť). Príde notifikácia, klik ukáže súbor vo Finderi. Menu *Súbor → Nedávno stiahnuté*. |
| **Posielanie (naberanie) súborov** | Kancelárska spinka vo WhatsAppe otvorí výber súborov, súbory sa dajú pretiahnuť z Findera do okna alebo použiť tlačidlo 📎 v lište / ⌘O *Poslať súbory…*. |

## Inštalácia (bez programovania)

1. Otvor **[Releases → latest](https://github.com/s6f8ws6nmf-wq/Big-Sur-apps/releases/tag/latest)**
   a stiahni **WhatsApp-Big-Sur.zip**.
2. Dvojklikom rozbaľ a **WhatsApp Big Sur.app** presuň do priečinka **Aplikácie**.
   *Ak máš ešte staršiu verziu s názvom **WhatsSur.app**, vyhoď ju do koša – nastavenia sa prenesú.*
3. Aplikácia nie je podpísaná u Apple, preto ju **prvýkrát otvor takto:**
   pravý klik (alebo Control + klik) na WhatsApp Big Sur → **Otvoriť** → v okne znova **Otvoriť**.
   Ďalej sa už otvára normálne.
   *Ak macOS aj tak hlási, že je „poškodená“, spusti raz v Termináli:*
   ```
   xattr -dr com.apple.quarantine "/Applications/WhatsApp Big Sur.app"
   ```
4. Pri prvom spustení **povoľ notifikácie** (alebo neskôr: Systémové nastavenia → Notifikácie → WhatsApp Big Sur).
   Skúška: menu *WhatsApp Big Sur → Notifikácie → Poslať skúšobnú notifikáciu*.
5. V telefóne: WhatsApp → **Prepojené zariadenia** → **Prepojiť zariadenie** a naskenuj QR kód v okne.

### Potrebné: Safari 16.6 (aktualizácia Big Sur)
Aplikácia používa Safari (WebKit), ktoré je v systéme Macu. **Dnešný WhatsApp Web so Safari 14 / 15
nefunguje** – server odpovedá „Sorry, something went wrong“. Aktualizuj preto Mac na posledný Big Sur
(**11.7.10**) a Safari na **16.6**: Apple menu → Systémové nastavenia → **Aktualizácia softvéru**
(prípadne „Ďalšie aktualizácie“ / „Viac informácií“ a zaškrtni Safari). Je to zadarmo.
Verziu zistíš v Safari → O aplikácii Safari; WebKit „16611…“ = Safari 14.1, „16615…“ = Safari 16.6.

## Ovládanie

| Skratka | Akcia |
|---|---|
| ⌃⌘S | zobraziť/skryť bočný panel |
| ⌘F | hľadať konverzáciu |
| ⌘N | nový chat |
| ⌘O | poslať súbory do otvoreného chatu |
| ⌥⌘L | otvoriť priečinok so stiahnutými súbormi |
| ⌘R | obnoviť WhatsApp |
| ⌘+ / ⌘- / ⌘0 | zväčšiť / zmenšiť / pôvodná veľkosť |
| ⌘W | zavrieť okno (aplikácia beží ďalej kvôli notifikáciám) |
| ⌘Q | ukončiť |

*Zobraziť → Skryť pôvodný zoznam chatov WhatsAppu* – ponechá iba natívny bočný panel
(experimentálne; ak by sa rozloženie stránky rozbilo, voľbu vypni).

Nastavenia notifikácií (zapnuté, text správy, zvuk): menu **WhatsApp Big Sur → Notifikácie**.

## Riešenie problémov

- **Stále sa ukazuje „nepodporovaný prehliadač“** – ⌘R. Ak to nepomôže, dá sa nastaviť iná
  identifikácia, napr.:
  `defaults write sk.bigsurapps.whatssur UserAgent "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Safari/605.1.15"`
  (návrat na predvolené: `defaults delete sk.bigsurapps.whatssur UserAgent`).
- **WhatsApp ukazuje „Sorry, something went wrong“** – aplikácia to rozpozná a sama to skúsi
  opraviť: vymaže dočasné údaje (cookies, vyrovnávaciu pamäť – prihlásenie ostane) a postupne skúsi
  iné identifikácie prehliadača. Počas toho je pod názvom okna „Opravujem pripojenie…“. Funkčnú
  identifikáciu si zapamätá. Ak to nepomôže, použi *Zobraziť → Vymazať údaje WhatsAppu a načítať
  znova…* (⌥⇧⌘R) – potom sa znova prihlásiš QR kódom.
- **Nechodia notifikácie** – skontroluj Systémové nastavenia → Notifikácie → WhatsApp Big Sur a režim
  Nerušiť. Aplikácia musí bežať (zavretie okna nevadí, ⌘Q áno).
- **Bočný panel je prázdny, hoci si prihlásený** – WhatsApp občas mení stránku; skús ⌘R.
  Chaty ostávajú dostupné aj v pôvodnom zozname vo WhatsAppe.
- **Ladenie** – pravý klik na stránku → *Inspect Element* (Web Inspector).

## Zostavenie zo zdrojového kódu

Každý `push` do repozitára automaticky zostaví aplikáciu cez GitHub Actions (macOS) a zverejní ju v
**Releases → latest**. Lokálne na Macu (stačia Command Line Tools: `xcode-select --install`):

```bash
./build.sh            # → "build/WhatsApp Big Sur.app" a build/WhatsApp-Big-Sur.zip
```

Na Big Sur s Xcode 12.5–13.2 to funguje rovnako. Ak starý nástroj nevie arm64, použi `ARCHS=x86_64 ./build.sh`.

### Štruktúra
```
Sources/
  main.swift                  štart aplikácie (AppKit, bez storyboardu)
  AppDelegate.swift           menu, skratky, beh na pozadí
  MainWindowController.swift  okno, lišta, bočný panel + WhatsApp, Dock odznak
  SidebarViewController.swift natívny zoznam konverzácií
  WebViewController.swift     WKWebView (WebKit/Safari), navigácia, výber súborov
  NotificationManager.swift   notifikácie macOS
  DownloadManager.swift       ukladanie súborov
Resources/
  bridge.js                   most stránka ↔ aplikácia (notifikácie, sťahovanie, zoznam chatov)
  polyfills.js                doplnenie JS funkcií chýbajúcich v staršom Safari
  Info.plist, AppIcon.icns
```
Cieľová verzia: **macOS 11.0**, univerzálna binárka (Intel + Apple Silicon). Nové API (WKDownload z
macOS 11.3) sa používajú iba za kontrolou `#available`, takže aplikácia beží na každom Big Sur.
