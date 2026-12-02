# DuelVault – Yu-Gi-Oh! skener, kolekcija i spilovi (iOS)

SwiftUI + SwiftData aplikacija po uzoru na tvoje screenshotove, bez premium funkcija, reklama i Inbox/notifikacija.

## Pokretanje

1. Treba ti Mac sa **Xcode 16 ili novijim**.
2. Otvori `DuelVault.xcodeproj`.
3. Klikni na projekat → target **DuelVault** → **Signing & Capabilities** → izaberi svoj **Team** (dovoljan je besplatan Apple ID).
   Ako Xcode javi da Bundle Identifier nije dostupan, promeni `com.duelvault.scanner` u nešto svoje (npr. `com.tvojeime.duelvault`).
4. Poveži iPhone (iOS 17+), izaberi ga gore u Xcode-u i pritisni ▶︎ Run.
   Na telefonu: Settings → General → VPN & Device Management → Trust (prvi put).
   Kamera ne radi u simulatoru – skeniranje testiraj na telefonu.
5. Prvo pokretanje skida celu bazu kartica i cena sa YGOPRODeck (oko minut na dobrom internetu). Posle radi i offline; baza i cene se same osvežavaju na 3 dana (ili Settings → Update cards & prices now).

> Sa besplatnim Apple ID-jem aplikacija na telefonu važi 7 dana – posle samo ponovo Run iz Xcode-a (podaci ostaju).

## Prebacivanje iz Sorted-a

Sorted: Collection → ⋯ → Export → **Sorted (CSV)** → sačuvaj u Files.
DuelVault: Home → ⚙︎ → **Import from Sorted (CSV)** (ili Collection → ⋯ → Import) → izaberi fajl → **Keep folders & decks** → Import.

- Folderi i spilovi se prave isto kao u Sorted-u; karte bez foldera idu u kolekciju.
- Redovi spila koje Sorted nema označene kao tvoje (bez jezika/cene kupovine) uvoze se kao lista spila, ne kao karte koje imaš.
- Sa tvojim fajlom: 468 karata, 10 foldera, spil “Spellcaster slop” (60/15/15).
- Export nazad: Settings → **Export to Sorted (CSV)** – isti format kolona, pa može da ide i nazad u Sorted.
- Ne uvozi isti fajl dvaput – karte bi se duplirale.

## Skener

- **Single**: drži jednu kartu u okviru. Sa **Bulk on** svaka nova karta se automatski dodaje (skloni kartu pre sledeće kopije, ili pritisni +1). Bulk off pita pre dodavanja.
- **Multi**: poređaj više karata (npr. **3×3** ili binder stranica), izaberi raspored (Auto / 2×2 / 3×3 / 3×4 / 4×4) i slikaj. Može i slika iz galerije.
- Prepoznavanje radi na telefonu (Apple Vision OCR): set kod (npr. `BETB-EN009`) daje tačan print, passcode ili ime daju kartu. Kad print ne može da se pročita, karta se čuva kao **Any print**. Ako set kod ima više retkosti, piše “RARITY?” pa možeš da izabereš.
- Karte koje nisu prepoznate ostaju u **Scanned** sa sličicom – dodirni i izaberi pravu kartu.
- **Lock set** sužava prepoznavanje na jedan set (korisno kad otvaraš boostere).
- Scanned → **Add to** → kolekcija, folder (postojeći ili novi) ili spil.

## Spilovi

- Collection → DECKS → **Import deck** (ili Home → Import deck): nalepi YDK, `ydke://` link, tekst listu (“3 Ash Blossom & Joyous Spring”, “3x …”, “… x3”), izaberi .ydk/.txt/.csv fajl ili nalepi link (YGOPRODeck i stranice sa ydke linkom).
- Pre kreiranja vidiš za svaku kartu: imaš li je i **gde je** (koji folder / spil), i koliko fali. Print nije bitan – svaka kopija se računa.
- U spilu: zeleno *In Deck*, plavo *In Collection*, narandžasto *in other deck*, crveno *Not Owned*.
- **Missing → Wishlist** dodaje sve što fali (koliko fali), **Missing list** daje listu za kopiranje (za Cardmarket Wants / TCGplayer Mass Entry), **Pull from collection** fizički prebacuje potrebne kopije iz foldera u spil.
- Export spila: YDK, ydke link, tekst lista, Sorted CSV.

## Cene

Settings → **Prices from: Cardmarket (€) / TCGplayer ($)**.
Podaci su sa YGOPRODeck: Cardmarket cena je po karti (najniža preko svih printova), TCGplayer cena je po printu kad je set kod poznat.

## Struktura koda

- `Services/` – baza kartica (YGOPRODeck), pretraga i fuzzy matching, cene, slike (keš na disku, ograničeno na 10 zahteva/s), Sorted CSV, YDK/ydke/lista/link import, logika kolekcije i spilova.
- `Scanner/` – kamera, Vision OCR, prepoznavanje jedne i više karata, Scanned lista.
- `Views/` – Home, Collection (ALL/FOLDERS/DECKS), Search (+ napredni filteri), detalji karte, spilovi, Wishlist, Settings.
- `Models/` – SwiftData modeli (CollectionItem, Folder, Deck, DeckEntry, WishlistItem).

## Preuzimanje .ipa (bez Mac-a)

Svaki push na GitHub automatski pokreće build (GitHub Actions, macOS runner) i pravi **nepotpisan** `DuelVault.ipa`.

1. Na GitHub-u otvori **Releases** → `build-<ime-grane>` → preuzmi `DuelVault.ipa`.
   (Alternativa: **Actions** → poslednji run → Artifacts → `DuelVault-ipa`.)
2. Instaliraj preko **Sideloadly** ili **AltStore** – oni potpisuju aplikaciju tvojim Apple ID-jem.
   Sa besplatnim Apple ID-jem aplikacija važi 7 dana, posle toga je treba ponovo potpisati (AltStore to radi sam).
3. Na iPhone-u: Settings → General → VPN & Device Management → Trust, i uključi Developer Mode ako ga traži.

Build se može pokrenuti i ručno: Actions → Build IPA → Run workflow.
