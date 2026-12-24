# DuelVault – predaja projekta (handoff za Claude Code)

> Ovaj fajl sumira ceo dosadašnji rad, da bi Claude Code mogao da nastavi.
> Stavi ga u root projekta (pored `DuelVault.xcodeproj` i `README.md`), može i kao `CLAUDE.md`.
> Korisnik piše na srpskom; odgovaraj mu na srpskom (latinica).

---

## 1. Cilj (šta je korisnik tražio)

iOS aplikacija za Yu-Gi-Oh! karte, po uzoru na postojeću aplikaciju čije je screenshotove poslao (38 slika, IMG_0627–IMG_0665; opis je u sekciji 3), uz ove zahteve:

1. **Skeniranje karata** kamerom i dodavanje u kolekciju.
2. **Skeniranje više karata odjednom** (npr. 3×3 na stolu ili binder stranica): sve da prepozna i doda. **Ako ne zna print, neka stavi „Any print“.**
3. **Spilovi** (ručno pravljeni ili importovani sa neta): neka povuku karte iz kolekcije ako ih korisnik ima, **print nije bitan**. Neka pokažu iz kog foldera/kolekcije je karta, označe one koje fale i omoguće da se stave na **wishlist**.
4. **Podešavanje izvora cena:** Cardmarket ili TCGplayer.
5. **Import i export sa aplikacijom Sorted** (korisnik je poslao Sorted CSV export, opis formata je u sekciji 4). Cilj je da prebaci sve što je već skenirao.
6. **Bez premium funkcija i reklama.**
7. **Bez taba za notifikacije (Inbox).**
8. „Par poboljšanja“ u odnosu na referentnu aplikaciju (multi-scan, Any print, ownership iz cele kolekcije, missing → wishlist, pull iz kolekcije).

UI je na **engleskom** (kao referentna app). Korisniku je ponuđen prevod na srpski, još nije odgovorio.

---

## 2. Status

- Napravljen je kompletan Xcode projekat: **SwiftUI + SwiftData, iOS 17+, Swift 5 language mode**, oko 7.600 linija Swift koda, 28 fajlova.
- ✅ Projekat se kompajlira u GitHub Actions (`.github/workflows/build-ipa.yml`, macOS runner, Xcode 16). Svaki push pravi nepotpisan `.ipa` u Releases → `build-<grana>`. Logovi jobova se čitaju sa `gh api repos/Vilke00/YGOScanner/actions/jobs/<id>/logs`.
- UI test (`DuelVaultUITests/`, šema `DuelVault`) se pokreće kad commit poruka sadrži `[uitest]`; screenshotovi + `steps.log` idu u Releases → `uitest-<grana>` (asset se skida sa `gh api -H "Accept: application/octet-stream" repos/Vilke00/YGOScanner/releases/assets/<id>`). App u test modu: argument `-uitest` (baza u memoriji, UserDefaults resetovan), `UITEST_SEED_CSV` env = Sorted CSV koji se uveze kad je baza karata spremna (`App/UITestSupport.swift`).
- Korisnik instalira `.ipa` preko Sideloadly/AltStore i testira na telefonu.
- Logika Sorted CSV parsera je testirana Python portom na korisnikovom fajlu i rezultati se poklapaju (sekcija 4).
- Recognition (OCR), kamera, ROI mapiranje i UI **nisu testirani na uređaju**.

### Kako se pokreće

Xcode 16+ → otvori `DuelVault.xcodeproj` → Signing & Capabilities → Team. Bundle ID je `com.duelvault.scanner` i po potrebi se menja. Zatim Run na iPhone (kamera ne radi u simulatoru).

### Napomene o projektu

- `project.pbxproj` je **objectVersion 77** i koristi `PBXFileSystemSynchronizedRootGroup` (Xcode 16+), pa se svi fajlovi u folderu `DuelVault/` automatski uključuju. Nema potrebe ručno dodavati fajlove u projekat.
- Build settings:
  - `IPHONEOS_DEPLOYMENT_TARGET = 17.0`
  - `SWIFT_VERSION = 5.0` (namerno, da se izbegnu Swift 6 strict concurrency greške)
  - `GENERATE_INFOPLIST_FILE = YES`
  - `INFOPLIST_KEY_NSCameraUsageDescription` i `NSPhotoLibraryUsageDescription`
  - `UIUserInterfaceStyle = Dark`, samo portrait, samo iPhone
- Nema eksternih zavisnosti (nema SPM paketa).

---

## 3. Referentna aplikacija (iz screenshotova)

- **Tab bar:** Home, Collection, Scan, Search, Inbox. Mi smo Inbox zamenili sa **Wishlist**.
- **Home:** pill „Yu-Gi-Oh! · 468“, „Current Value“ (oko za skrivanje), velika vrednost u €, promena (npr. -303.02€ (-24%)), brze akcije Scanner/Search/Wishlist, sekcija „Jump back in“ sa karticama spilova i foldera (cropped art kao pozadina, „CURRENT 234€“, „30/90 (33%)“).
- **Collection:** pill segmenti **ALL / FOLDERS / DECKS**, meni „⋯“ (Select, Import ▸ To All / To New Folder / To New Deck / Import from Sorted, Export, Marketplaces), search polje, filter dugme. Grid karata sa količinom dole levo i cenom dole desno. Plutajući bar „Yu-Gi-Oh! · No Group · Current value“ sa „+“ (Add: Scanner / Search / Import).
- **Display opcije:** Hide items in decks & folders, Group (None, Attribute & card type, Level & Rank, Name, Set, Monster type…), Sort (Current value, Date bought, Level & Rank, Name, Price paid, Profit amount, Profit percentage, Set number; Asc/Desc), View (Grid/List, Show location, Simple/Full details, Standard/Large).
- **Advanced Search:** Name, Text, Set (Includes all/any/Excludes), Item type (Cards, Boosters, Decks, Tins…).
- **Deck detail:** naslov sa ukupnom vrednošću i vrednošću onoga što je owned, sekcija „Main Deck 60“, grid karata sa statusom ispod („3 In Collection“, „1 Not Owned“, sive karte koje nisu owned). Meni: Edit, Move, Select, Draw Hand, Placeholders ▸ (Replace from Collection, Add to Wishlist), Marketplaces, Import, Export ▸ (Sorted (CSV), Copy list to clipboard), Disassemble, Delete.
- **Scanner:** okvir za kartu, desno dugmad Scanned (badge), Lock set, Bulk On/Off, Pro Off; meni „⋯“: Scanner Tips, Quick Mode, Camera Zoom (0.5×, 1×, 2×, 5×), Vibration; dole pill „Yu-Gi-Oh! · Non foil · NM · Eng“. Poslednja skenirana karta se prikazuje dole levo.
- **Scanned lista:** „1 Card 4.48€“, Select / Select All / Deselect All, Delete All, „Add to +“.
- **Card detail:** Details / Prices (po printu: LOW / AVG / TREND + Buy) / Collection („Not in your collection“ + Add). Add sheet: izbor printa, edicija, stanje, jezik, Price per card, Quantity, Date bought, „Add to Collection“.
- **Lock Set:** lista setova sa kodom i datumom.

---

## 4. Sorted CSV format (verifikovano na korisnikovom fajlu)

```
"sep=,"
List Type,List Name,Collection,Format,Board,Quantity,Card Name,Set Code,Set Name,Card Number,Condition,Printing,Rarity,Language,Price Bought,Date Bought,Parent List Type,Parent List Name,Current Price (tcgplayer_marketsellprice),List Cover Image,Parent List Cover Image
```

- Prvi red je doslovno `"sep=,"`. Ima 21 kolonu; `Collection` je uvek `ygo`.
- **List Type:**
  - `""` = loose kolekcija
  - `Folder` = folder (`List Name`)
  - `Deck` = spil (`Format = ygo_advanced`, `Board = Main Deck` / `Extra Deck` / `Side Deck`)
- **Ostale vrednosti:**
  - `Set Code` = prefiks (npr. `BETB`), `Card Number` = pun kod (`BETB-EN009`, ima i `L26D-ENX39`, `SGX3-ENB15`, `CYHO-ENSE2`, `LEDDR-ENC32`).
  - `Condition`: `NearMint`; `Printing`: `1st Edition` / `Unlimited` / `Limited`; `Language`: `en`, `de`…
  - Cene imaju 2 decimale, datum je `yyyy-MM-dd`, `List Cover Image` je broj (npr. `334491`).
- **Deck redovi:**
  - Red sa `Language` / `Price Bought` / `Date Bought` je **owned kopija fizički u spilu**.
  - Red bez tih polja je **placeholder** (spil traži kartu, korisnik je nema tu).
  - Ista karta može imati oba reda (npr. Regulus: 1 placeholder + 2 owned).
- Postoji i „any print“ red sa praznim set poljima (`Fairy Tail Ball,,,,NearMint,...`).
- **Quoting:** Sorted stavlja navodnike oko polja sa **zarezom, navodnikom ili apostrofom** (`"Dragon's Mind"`, `"Flying ""C"""`, `"King's Court"`). Naš export radi isto, pa se ponovno sklapanje redova poklapa 1:1 (0 razlika na 322 reda).
- **Statistika fajla:**
  - 322 reda: Folder 243, Deck 64, loose 15.
  - **Owned 468 karata** u 283 stack-a, što se poklapa sa „Yu-Gi-Oh! · 468“ u referentnoj app.
  - 60 placeholder karata.
  - 10 foldera: Amazoness, Angechy, Fiendsmith, GMX, Phantom knights, Rock, Rolad, Sacred Beasts, Spellcaster slop, Staples.
  - 1 spil: „Spellcaster slop“, Main 60 / Extra 15 / Side 15 = 90.
  - Referentna app pokazuje 30/90 (33%), što broji samo karte fizički u spilu. Naš `DeckAnalysis` broji i kolekciju, pa će procenat biti veći.

---

## 5. Arhitektura i fajlovi

```
DuelVault/
  DuelVault.xcodeproj/project.pbxproj
  README.md                        (uputstvo za korisnika, na srpskom)
  DuelVault/
    App/DuelVaultApp.swift         @main; RootView TabView (Home, Collection, Scan, Search, Wishlist);
                                   relink posle učitavanja baze; CardRoute + View.appDestinations()
    Models/Enums.swift             PriceSource, CardCondition (Sorted raw "NearMint"…), Printing,
                                   CardLanguage, DeckBoard ("Main Deck"…)
    Models/CardModels.swift        CardPrint, CardInfo, CardSetInfo, SetCode (key/prefix/languagePart),
                                   tolerantno YGOPRODeck dekodiranje (FailableDecodable, APICard, APISetInfo)
    Models/PersistentModels.swift  SwiftData: CollectionItem, Folder, Deck, DeckEntry, WishlistItem; NameKey
    Services/CardIndex.swift       nepromenljiv indeks: byId (+ alt art id), byNameKey, byCodeKey, fuzzy
                                   ime (Levenshtein), OCR varijante set koda, search + SearchFilter
    Services/CardDatabase.swift    @MainActor @Observable; download cardinfo.php + cardsets.php,
                                   snapshot u Application Support/cards-v1.json, refresh na 3 dana
    Services/Pricing.swift         Pricing (CM po karti / TCG po printu), Money formatiranje
    Services/ImageStore.swift      RequestThrottle (10 req/s), ImageStore actor (disk keš), CardImage, CardArt
    Services/CollectionService.swift  CardHoldings, OwnershipIndex, EntryStatus, DeckAnalysis, ItemDraft,
                                   CollectionActions (add+merge, move, pull, release, wishlist, relink)
    Services/SortedCSV.swift       CSV parser, import (keepStructure / flatten / folder), export
    Services/AutoBackup.swift      backup pri svakom odlasku u pozadinu kad se nešto promenilo (fingerprint bez cena):
                                   folder „yyyy-MM-dd HH-mm-ss (N cards)“ sa kopijom baze + Sorted CSV, u
                                   Documents/Backups i (LiveContainer) u „DuelVault Backups“ pored Data/Applications;
                                   čuva poslednjih N (10/20/30/50, default 20) + uvek najveći; Files app vidi Documents
    Services/DataRecovery.swift    „Find lost collection“: traži default.store u svom i susednim data folderima
                                   (LiveContainer Data/Application/<UUID>) + backup-e, kopira u tmp, broji,
                                   vraća (merge po uid ili replace); StoreHealth (greška otvaranja baze)
    Services/DeckIO.swift          DeckParser (ydke://, YDK, tekst lista, Sorted deck CSV, HTML/link),
                                   DeckExporter (ydk, ydke, text, missing list)
    Scanner/CardRecognizer.swift   ScanCandidate, ScanLayout, OCR (Vision), CardRecognizer (single + multi)
    Scanner/CameraController.swift AVFoundation (.photo preset, rotacija 90°, zoom, torch, foto ~12 MP),
                                   CameraPreview
    Scanner/ScannerModel.swift     LiveScanConfig (lock), ScannerModel (live throttling, stabilnost,
                                   bulk, multi), imageROI
    Scanner/ScannerView.swift      ScannerView → private ScannerContent (posmatra i camera);
                                   ScanDefaultsSheet, LockSetSheet
    Scanner/ScannedTrayView.swift  lista skeniranih, Add to…, CandidateEditorSheet, Array[safe:]
    Views/Common/Theme.swift       Theme boje, readGlobalFrame, PillPicker, EmptyStateView, Badge,
                                   DatabaseStatusBanner, ExportFile, ActivityView
    Views/Common/CardTiles.swift   CardTile, ListCoverCard, CardRow
    Views/Home/HomeView.swift
    Views/Collection/CollectionView.swift   ALL/FOLDERS/DECKS, ItemSorter, ItemCollectionGrid,
                                            DisplayOptionsSheet
    Views/Collection/FolderDetailView.swift FolderDetailView, ItemEditorSheet, PrintPicker,
                                            DestinationPickerSheet
    Views/Decks/DeckDetailView.swift  DeckDetailView, DeckEntryTile, DeckEntrySheet, AddCardToThisDeck,
                                      MissingCardsSheet
    Views/Decks/DeckImportView.swift  paste / link / fajl → preview owned/missing → create
    Views/Search/SearchView.swift     SearchView, SearchFilterSheet, SetPickerSheet,
                                      CardPickerSheet<Destination>, CardSearchPicker
    Views/Card/CardDetailView.swift   CardDetailView (Details/Prints/Collection), AddToCollectionSheet,
                                      AddToDeckSheet, DeckEditing
    Views/Wishlist/WishlistView.swift
    Views/Settings/SettingsView.swift SettingsView, SortedImportView
    Views/Settings/RecoveryView.swift  lista pronađenih kopija baze i Restore
    Assets.xcassets                   AppIcon (generisan 1024 PNG), AccentColor (bela)
```

### Ključne odluke u modelu podataka

- **Identitet karte „bilo koji print“ = `NameKey.make(cardName)`:** lowercase, bez dijakritika, samo a-z0-9. Imena su jedinstvena u TCG-u. Ownership za spilove i wishlist se računa po imenu, ne po ID-ju. Tako alt-art passcode-ovi i različiti printovi rade.
- `CollectionItem` je stack identičnih kopija. `setCode == ""` znači **Any print**. `rarity == ""` znači nepoznata retkost.
- Lokacija stack-a je tačno jedno od: loose (`folder == nil && deck == nil`), `folder`, ili `deck` (fizički u kutiji spila).
- `CollectionItem.cardId` je YGOPRODeck passcode (0 = nerazrešen; `relink` ga popunjava kad se baza učita).
- `Deck.entries: [DeckEntry]` je lista koju spil traži (kartica, board, količina, preferred set code iz importa).
- `Deck.storedItems: [CollectionItem]` su fizičke karte u spilu.
- Brisanje spila radi `nullify`, pa se `storedItems` vraćaju u loose kolekciju.
- **`DeckAnalysis`:** grupiše entries po NameKey, pa za svaku kartu raspoređuje pokrivenost redom: prvo kopije u ovom spilu, zatim slobodne (loose + folderi), pa druge spilove, a ostatak je missing.
  - Status pločice: In Deck (zeleno), N In Collection (plavo), N in other deck (narandžasto), N Not Owned (crveno, karta zatamnjena).
- **`CollectionActions.pull`:** premešta potrebne kopije u spil (loose → folderi → opciono drugi spilovi). Stack se deli kad treba (`duplicate(quantity:)`).
- **`addToWishlist`:** mod `.atLeast` (za missing iz spila) i `.increment` (ručno).
- **Brisanje modela dok je ekran otvoren:** prvo `dismiss()`, pa `Task.sleep` ~0.4 s, pa `context.delete`. Tako se izbegava crash kad SwiftUI renderuje obrisan SwiftData objekat.

### Cene

- **Cardmarket (€) = Price Trend po printu** iz Cardmarket-ovog javnog cenovnika (`Services/CardmarketPrices.swift`):
  - `downloads.s3.cardmarket.com/productCatalog/priceGuide/price_guide_3.json` (~18 MB, dnevno; `trend`, `avg7`, `avg30`, `low` po `idProduct`) i `.../productList/products_singles_3.json` (~15 MB, keš 7 dana u Caches; `idProduct`, `name`, `idExpansion`, bez set koda i retkosti).
  - Ekspanzije se mapiraju na YGOPRODeck setove po preklapanju imena karata (Jaccard ≥ 0.5, ili ≥ 0.2 kad su jedno drugom najbolji par); ~661/1035 setova, ~44k printova.
  - Više retkosti iste karte u istom setu: proizvodi se sortiraju po „steady“ ceni (medijana trend/avg7/avg30), printovi po YGOPRODeck `set_price` ili po rangu retkosti, pa se uparuju redom.
  - Prikazuje se `trend` (fallback avg30/avg7/avg/low). Any print = najjeftiniji print (steady). Ključ: `namekey|SetCode.key|rarity` (jezik nebitan).
  - `CardmarketGuide` se čuva u Application Support (`cardmarket-guide-v1.json`) i kači na `CardIndex.cardmarket` (`CardIndex(copying:cardmarket:)`); `SharedCardIndex.current` služi `Pricing.price(card:…)` pozivima bez indeksa.
  - Osvežava se samo dok je izvor Cardmarket (`CardDatabase.refreshCardmarket`), na ≥ 20 h; mobilni podaci samo ako su cene starije od 3 dana. U UI test modu se ne skida.
  - Dok se ne učita: YGOPRODeck `cardmarket_price` (to je najniža cena najjeftinijeg printa, ne trend).
- **TCGplayer ($):** `card_sets[].set_price` po printu (YGOPRODeck), inače `tcgplayer_price`.
- Izbor se čuva u `@AppStorage("priceSource")`: `cardmarket` / `tcgplayer`.

### YGOPRODeck API (proverena dokumentacija)

- `https://db.ygoprodeck.com/api/v7/cardinfo.php` (cela baza)
- `https://db.ygoprodeck.com/api/v7/cardsets.php` (`set_name`, `set_code`, `num_of_cards`, `tcg_date`)
- Slike:
  - `https://images.ygoprodeck.com/images/cards/{id}.jpg`
  - `https://images.ygoprodeck.com/images/cards_small/{id}.jpg`
  - `https://images.ygoprodeck.com/images/cards_cropped/{id}.jpg`
- **Rate limit:** 20 req/s; prekoračenje donosi blokadu od 1 h. Zato slike idu kroz `RequestThrottle` (10 req/s).
- Slike treba skinuti jednom i čuvati lokalno (Application Support/card-images, isključeno iz backup-a).
- Prazna polja se izostavljaju iz odgovora. `banlist_info.ban_tcg`, `linkval`, `scale` su opcioni.

### Prepoznavanje karata (Scanner)

- **Apple Vision** `VNRecognizeTextRequest`: `.accurate`, `usesLanguageCorrection = false`, `en-US`.
  - `minimumTextHeight` je 0.012 za crop jedne karte i 0.004 za celu sliku u multi modu. Vision default (1/32) bi preskočio sitan set kod.
- **`identify(lines:)` redosled:**
  1. **Set kod** (regex `[A-Z0-9]{2,5}-[A-Z0-9]{3,7}`; OCR zamene 0/O/D, 1/I/L, 5/S, 8/B…; samo prefiksi postojećih setova) daje kartu i print.
  2. **Passcode** (8 cifara) daje kartu.
  3. **Ime** iz gornjih ~20% crop-a (fuzzy ≥ 0.78; ako nema ni koda ni passcode-a, gledaju se 3 najviše linije sa ≥ 0.85).
  - Konflikt: ako je ime ≥ 0.9 a kod pokazuje drugu kartu, veruje se imenu.
  - Bez printa: **Any print**. Ako set kod ima više retkosti, `rarity = ""` i UI prikazuje „RARITY?“.
  - **Lock set** ograničava fuzzy pretragu imena na karte iz tog seta.
  - Jezik se uzima iz set koda (`BETB-DE009` → `de`). `SetCode.key` uklanja jezik, pa `BETB-DE009` == `BETB-EN009`. Sorted čuva EN kod + jezik, pa i mi tako radimo.
- **Single (live):**
  - Video frame se obrađuje svakih ≥ 0.3 s.
  - Guide okvir se mapira u koordinate slike (aspect-fill, `imageROI`, preko globalnih frame-ova preview-a i okvira).
  - Stabilnost: potrebna su 2 uzastopna ista rezultata, osim kad je confidence ≥ 0.95.
  - Ista karta se ne dodaje ponovo dok ne nestane iz kadra (3 prazna frame-a) ili dok korisnik ne pritisne „+1“ / „scan again“.
  - Bulk off pita pre dodavanja.
- **Multi (foto ili galerija):** crop na guide okvir, pa `scanMultiple`:
  - **Auto:** `VNDetectRectanglesRequest` (aspect 0.55–0.85), NMS, uklanjanje outliera, perspective correction.
  - **Grid** (1×2, 2×2, 3×3, 3×4, 4×4): jednaka podela okvira.
  - Svaki region ide na OCR + identify paralelno (`concurrentPerform`, probaju se rotacije up/down).
  - OCR cele slike dopunjava neprepoznate regione. U Auto modu pronalazi i karte van regiona (svaki set kod = jedna karta; ime bez obližnjeg koda iste karte = Any print).
  - Regioni sa < 3 linije teksta se preskaču (prazni džepovi). Region sa tekstom koji nije prepoznat ide u Scanned kao „Not recognized“ sa sličicom.
- **Čitanje printa (`refinePrint`):** `VNDetectRectanglesRequest` nađe ivice karte (aspect 0.58–0.80) → `CIPerspectiveCorrection`; isečci 0.695–0.775 (ispod slike) i 0.86–0.995 (Pendulum) visine karte, uvećani da kod bude ~36 px; OCR bez korekcije, pa sa `customWords` = kodovi te karte (i u jeziku skenera); `thorough` (foto) i pojačan kontrast. `PrintEvidence`: strong = tačan kod, weak = blizu jednog od kodova karte.
- **Live glasanje (`ScannerModel`):** print se prihvata kad je jedan tačan kod ili isti približan kod u 2 frejma; inače čeka do 2 s (UI „Reading set code…“), posle 0.4 s jednom snimi foto u punoj rezoluciji (`capturePhoto(fast:)`, meni „Photo for set code“, `scanStillCheck`). Kasniji tačan kod ispravlja već dodatu kartu (`upgradeLastPrint`).
- **Edicija:** „1st Edition“ / „Limited Edition“ tekst na karti → `ScanCandidate.printing` (inače podrazumevano iz podešavanja).
- **Scanned → Add to…** daje kolekciju, folder (postojeći ili novi) ili spil. Koriste se podrazumevana podešavanja skenera (`scanCondition`, `scanPrinting`, `scanLanguage`), a price paid = trenutna cena.

### Import spila (DeckParser)

- Podržano: `ydke://`, YDK (`#main`, `#extra`, `!side`), tekst lista („3 X“, „3x X“, „X x3“, opciono „(SET-EN001)“, header-i Main/Extra/Side/Monsters/Spells/Traps) i Sorted deck CSV.
- Bez header-a, Extra Deck čudovišta (fusion/synchro/xyz/link) idu automatski u Extra.
- Linija bez broja koja nije prepoznata ide samo u `unresolved` (npr. „Total: 40“).
- **Link (HTML):** traži se, redom:
  1. `ydke://` u stranici;
  2. JS promenljive `maindeckjs` / `extradeckjs` / `sidedeckjs`;
  3. hidden input `main_deck` / `extra_deck` / `side_deck`;
  4. `/card/?search=<id>` linkovi po sekcijama;
  5. YDK u `<pre>`.
  - ⚠️ Pretpostavka o YGOPRODeck HTML strukturi **nije potvrđena** (WebFetch nije video skripte). Proveriti na pravom linku. Fallback poruka kaže korisniku da skine .ydk.

---

## 6. Rizici za kompajliranje (proveriti prve)

1. **Swift 6.x kompajler u Swift 5 modu:** actor isolation.
   - `ScannerModel` je `@MainActor`.
   - `CameraController.onFrame` je `@Sendable` closure koja zove `Task { @MainActor in … }`.
   - `CardDatabase` koristi `nonisolated static var storeURL` i `Task.detached`.
   - `UIGraphicsImageRenderer` se koristi van main thread-a (`CardRecognizer.thumbnail`, `UIImage.uprightCGImage`).
2. **Memberwise init pristup:** view-ovi sa `@State private var` / `@Environment private var` se kreiraju iz drugih fajlova. To je standardno i trebalo bi da radi. `private let columns` je već prebačen u `let columns`.
3. `ForEach(Array(x.enumerated()), id: \.offset) { _, p in … }` (destrukturiranje tuple-a) u `PrintPicker` i `CardDetailView.prints`.
4. `Theme.swift` → `DatabaseStatusBanner`: `if … { } else { }` sa `else` u novom redu.
5. SwiftData: `@Relationship(deleteRule:inverse:)` na `Folder.items`, `Deck.entries`, `Deck.storedItems`. Svojstvo `condition` na `CollectionItem` (verovatno ok).
6. `ScanCandidate` ima enum `Method` sa case `.unknown` (preimenovano iz `.none` zbog konflikta sa Optional).
7. Dugački SwiftUI izrazi (npr. string interpolacija sa closure-om u `ScannerView.bottomBar`) mogu izazvati „unable to type-check in reasonable time“. Rešenje: izvući u pomoćne `let`/funkcije.
8. `CameraController`: `supportedMaxPhotoDimensions`, `maxPhotoQualityPrioritization`, `videoRotationAngle` (iOS 17 API-ji).

---

## 7. Šta nije urađeno / ideje za dalje

- [x] Build + fix kompajlerskih grešaka.
- [x] Empire of Endymion: Sorted ime je bilo ≠ YGOPRODeck ime („Endymion Empire“; od dec. 2026 YGOPRODeck opet koristi „Empire of Endymion“, test prihvata oba) → `CardIndex.resolve` veruje jedinstvenom set kodu; `NameKey.words` za imena sa drugim redosledom reči.
- [x] Dodir na folder/spil karticu otvarao susednu (prelivanje `.fill` slike) → `allowsHitTesting(false)` + `contentShape`.
- [x] UI test (simulator, CI) prošao kroz ceo korisnički tok; ispravljene nađene greške (dugmad spila, čitljivost na svetloj slici, množina, prazna pretraga, mala slika dok se velika učitava).
- [x] Sekcije spila se skupljaju; wishlist: set po kartici, uklanjanje po 1, export porudžbine (tekst/CSV); prodaja + Sales history (`SaleRecord`); pretraga po set kodu.
- [ ] Test skenera na uređaju sa pravim kartama (single, 3×3, binder, foil karte, nemačke karte) i podešavanje pragova.
- [ ] Provera ROI mapiranja (da li crop zaista odgovara okviru na ekranu) i rotacije preview-a.
- [ ] Provera importa spila sa YGOPRODeck linka (HTML struktura).
- [x] Ponovni import istog Sorted fajla: import ekran nudi „Add to what I have“ / „Replace my collection“ (Replace briše karte, foldere i spilove uz potvrdu; wishlist i prodaje ostaju).
- [x] Kolekcija grupiše stack-ove istog printa (ime + set kod bez jezika + retkost + edicija + jezik) u jednu pločicu bez obzira na lokaciju (`ItemGroup` u `CollectionView.swift`); dodir na grupu sa više stack-ova otvara `StackPickerSheet` (lista lokacija, „Merge stacks in the same place“).
- [x] Slike po printu (`Services/PrintImages.swift`): Yugipedia skenovi `{WikiName}-{SET}-{LANG}-{Rarity}-{Ed}.png` preko `api.php?generator=allimages`, skidaju se jednom, smanjuju na 720 px i čuvaju u Application Support/print-images; Settings → Images prekidač. Preuzimanje sa img.yugipedia.com nije provereno iz kontejnera.
- [ ] Display opcija **Group by** iz referentne app (Attribute & card type, Level & Rank, Set…) nije implementirana. Implementirani su samo Sort, Grid/List, Hide items in decks & folders i Show location.
- [ ] Nije implementirano iz reference: Draw Hand, Custom order, Placeholders „Replace from Collection“ po jednoj karti (postoji globalni Pull), Marketplaces / Buy linkovi, istorija cena, sealed proizvodi u pretrazi.
- [ ] Wishlist se ne briše automatski kad se karta skenira. Postoji dugme „Remove N cards you now own“ i „Got it“ (swipe).
- [ ] Lokalizacija UI-ja na srpski (ponuđeno korisniku).
- [x] Price paid ima valutu (`CollectionItem.paidCurrency`, prazno = €). Profit (`Pricing.profitBase`) i prodaja porede samo cene u istoj valuti kao izabrani izvor.
- [x] Cardmarket Price Trend po printu (Cardmarket javni cenovnik); promena retkosti menja cenu.
- [x] Korisniku je nestala kolekcija u LiveContainer-u (verovatno nov, prazan data folder). Dodato: Settings → Backup & recovery (automatski backup, Find lost collection koji čita susedne LiveContainer data foldere). Nije provereno na uređaju da li LiveContainer dozvoljava čitanje susednih foldera.
- [ ] Proveriti na uređaju: Cardmarket preuzimanje (~33 MB prvi put), mapiranje cena za korisnikove setove, foto za set kod (zvuk okidača), prepoznavanje ivica karte.

---

## 8. Ručni test plan (posle build-a)

1. Prvo pokretanje: baza se skida (banner na Home/Search), pretraga radi, slike se učitavaju.
2. Settings → Import from Sorted → korisnikov CSV → „Keep folders & decks“. Očekivano: 468 karata, 10 foldera, spil Spellcaster slop sa 90 entries; Home vrednost; folder kartice.
3. Spellcaster slop: statusi pločica, „Missing → Wishlist“, „Pull from collection“, export YDK / ydke / Sorted CSV (uporediti sa originalom).
4. Import spila: nalepi YDK i tekst listu; proveri owned/missing i lokacije.
5. Scanner Single: Bulk on/off, +1, Lock set, Any print, RARITY?, nemačka karta (jezik de).
6. Scanner Multi: 3×3 grid, Auto, slika iz galerije; neprepoznate karte → identifikacija u Scanned.
7. Settings → promena Cardmarket/TCGplayer menja prikaz cena svuda.
