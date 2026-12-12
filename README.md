# WhatsApp Big Sur

WhatsApp Web ako samostatná aplikácia pre Mac, ktorá funguje aj na **macOS 11 Big Sur**.

Aplikácia má **vlastný moderný prehliadač (Chromium)**, takže nezávisí od starého Safari v systéme.
Dnešný WhatsApp Web so Safari 14/15 (aj WebKit `16611…`) nefunguje a ukazuje „Sorry, something went wrong“.

> Neoficiálny klient – nie je od spoločnosti WhatsApp/Meta. Načítava iba `web.whatsapp.com`,
> prihlasuješ sa QR kódom ako vo webovom WhatsAppe.

## Čo vie
- Prihlásenie QR kódom, prihlásenie ostane aj po zatvorení.
- **Notifikácie** o nových správach (klik otvorí okno), počet neprečítaných na ikone v Docku.
- Zatvorením okna (⌘W) aplikácia beží ďalej a stále upozorňuje; úplne ju ukončíš cez ⌘Q.
- Sťahovanie súborov do priečinka **Stiahnuté**, posielanie súborov (spinka / pretiahnutie), mikrofón, kamera.
- Odkazy z chatov sa otvárajú vo vašom bežnom prehliadači.

## Inštalácia
1. Stiahni z **[Releases → latest](https://github.com/s6f8ws6nmf-wq/Big-Sur-apps/releases/tag/latest)**:
   - **WhatsApp-Big-Sur-Intel.dmg** – Mac s procesorom Intel (napr. 12" MacBook),
   - **WhatsApp-Big-Sur-AppleSilicon.dmg** – Mac s čipom M1/M2/M3.
   (Ktorý Mac máš: jablko → O tomto Macu → riadok „Čip“ / „Procesor“.)
2. Otvor .dmg a pretiahni **WhatsApp Big Sur** do **Aplikácií**.
3. Prvýkrát: pravý klik na aplikáciu → **Otvoriť** → v okne znova **Otvoriť**.
   Ak macOS píše, že je „poškodená“, spusti raz v Termináli:
   ```
   xattr -cr "/Applications/WhatsApp Big Sur.app"
   ```
4. V telefóne: WhatsApp → **Prepojené zariadenia** → **Prepojiť zariadenie** a naskenuj QR kód.

Staršie verzie (WhatsSur / Safari) vyhoď do koša.

## Skratky
⌘R obnoviť · ⌘+ / ⌘- / ⌘0 veľkosť · ⌘W skryť okno · ⌘Q ukončiť · **⌥⇧⌘R** vymazať údaje a prihlásiť sa nanovo (pri problémoch).

## Zostavenie
Každý push zostaví aplikáciu v GitHub Actions a zverejní ju v Releases → latest.
Lokálne: `npm install && npm start` (vývoj), `node scripts/pack.js x64` (balík do `dist/`).
Pôvodná verzia v Swifte/Safari je v `legacy-swift/` (nebuduje sa).
