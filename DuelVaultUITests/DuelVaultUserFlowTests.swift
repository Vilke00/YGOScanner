import XCTest

/// Walks through the app like a user: imported collection, sorting, folders, search, adding cards,
/// building a deck, missing cards, wishlist with sets, order export, selling, deleting, settings.
///
/// Every step writes a screenshot and a PASS/FAIL line to `$SCREENSHOT_DIR` (set by CI through
/// `TEST_RUNNER_SCREENSHOT_DIR`), so a failing run can be reviewed without a Mac.
final class DuelVaultUserFlowTests: XCTestCase {
    private var app: XCUIApplication!
    private var outDir: URL?
    private var logLines: [String] = []
    private var shotCounter = 0

    override func setUpWithError() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-uitest"]
        app.launchEnvironment["UITEST_SEED_CSV"] = Fixture.sortedCSV
        // An older database in a sibling data folder, as LiveContainer leaves behind after a reset.
        app.launchEnvironment["UITEST_RECOVERY"] = "1"
        if let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"], !dir.isEmpty {
            let url = URL(fileURLWithPath: dir, isDirectory: true)
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            outDir = url
        }
    }

    func testUserFlow() throws {
        app.launch()

        step("Launch and import collection") {
            let count = element("home.count")
            let ready = waitUntil(240) { count.exists && label(count).contains("27 cards") }
            check(ready, "Home shows the 27 imported cards (got: \(count.exists ? count.label : "nothing"))")
            let value = element("home.value")
            check(value.exists && label(value) != "0.00€" && label(value) != "–", "Home shows a collection value (\(label(value)))")
            shot("home")
        }

        step("Collection: all cards and sorting") {
            tapTab("Collection")
            let summary = element("collection.summary")
            check(summary.waitForExistence(timeout: 10) && label(summary).hasPrefix("27 cards"), "Collection summary says 27 cards (\(label(summary)))")
            shot("collection-all")

            tap(element("collection.display"), "Display button")
            tapAny("Name")
            tapSegment("Ascending")
            shot("display-sheet")
            tap(element("display.done"), "Display done")
            let first = firstElement(prefix: "item.")
            check(first?.identifier == "item.Accesscode Talker", "Sorted by name A→Z starts with Accesscode Talker (got \(first?.identifier ?? "nil"))")
            shot("sorted-by-name")

            tap(element("collection.display"), "Display button")
            tapAny("Current value")
            tapSegment("Descending")
            tap(element("display.done"), "Display done")
            shot("sorted-by-value")

            let search = element("collection.search")
            if tap(search, "Collection search field") {
                search.typeText("dark\n")
                let dm = element("item.Dark Magician")
                check(dm.waitForExistence(timeout: 5), "Search 'dark' shows Dark Magician")
                check(!element("item.Raigeki").exists, "Search 'dark' hides Raigeki")
                shot("collection-search")
                dismissKeyboard()
                // Same print in a folder (2) and a deck (1): one tile, the stacks listed on tap.
                if tap(element("item.Dark Magician"), "Grouped Dark Magician") {
                    check(element("stack.Spellcasters").waitForExistence(timeout: 5)
                          && element("stack.Dark Magician Deck").exists,
                          "Grouped tile lists the folder and the deck stack")
                    shot("stack-picker")
                    tap(element("stack.done"), "Close stack list")
                    _ = waitUntil(3) { !self.element("stack.Spellcasters").exists }
                }
                if tap(search, "Collection search field") {
                    clear(search)
                    dismissKeyboard()
                }
            }
        }

        step("Folders open the one you tap") {
            tapTab("Collection")
            tap(element("segment.FOLDERS"), "FOLDERS segment")
            for name in ["Spellcasters", "Binder", "Staples"] {
                if tap(element("folder.\(name)"), "folder \(name)") {
                    check(app.navigationBars[name].waitForExistence(timeout: 5), "Tapping \(name) opens \(name)")
                    if name == "Spellcasters" {
                        // YGOPRODeck has used both names for this card.
                        check(waitUntil(5) { self.element("item.Empire of Endymion").exists || self.element("item.Endymion Empire").exists },
                              "Sorted's 'Empire of Endymion' is found in the card database")
                        shot("folder-spellcasters")
                    }
                    goBack()
                }
            }
            shot("folders")
        }

        step("Imported deck shows what is owned and missing") {
            tapTab("Collection")
            tap(element("segment.DECKS"), "DECKS segment")
            if tap(element("deck.Dark Magician Deck"), "Dark Magician Deck") {
                let owned = element("deck.owned")
                check(owned.waitForExistence(timeout: 5) && label(owned) == "7/18 owned", "Dark Magician Deck is 7/18 owned (\(label(owned)))")
                check(element("entry.Ash Blossom & Joyous Spring").exists, "Deck lists Ash Blossom")
                shot("deck-dark-magician")
                tap(element("board.Main Deck"), "Main Deck header")
                check(waitUntil(3) { !self.element("entry.Ash Blossom & Joyous Spring").exists }, "Collapsing Main Deck hides its cards")
                shot("deck-main-collapsed")
                tap(element("board.Main Deck"), "Main Deck header")
                check(element("entry.Ash Blossom & Joyous Spring").waitForExistence(timeout: 3), "Expanding Main Deck shows its cards again")
                goBack()
            }
        }

        step("Search by name and set code, add a card, wishlist heart") {
            tapTab("Search")
            let field = app.searchFields.firstMatch
            if tap(field, "Search field") {
                field.typeText("BLGG-EN043\n")
                check(waitUntil(8) { self.element("search.Empire of Endymion").exists || self.element("search.Endymion Empire").exists },
                      "Searching a set code finds the card")
                shot("search-set-code")
                clear(field)
                field.typeText("Zoroa the Magistus victorious Verethargna\n")
                check(element("search.Zoroa, the Magistus Verethragna").waitForExistence(timeout: 8),
                      "Search forgives typos and extra words (Verethargna → Verethragna)")
                shot("search-typo")
                clear(field)
                field.typeText("Ash Blossom\n")
                if tap(element("search.Ash Blossom & Joyous Spring"), "Ash Blossom result") {
                    shot("card-detail")
                    if tap(element("card.add"), "Add (+) on card") {
                        shot("add-sheet")
                        tap(element("addsheet.save"), "Add to Collection")
                    }
                    let heart = element("card.wishlist")
                    if tap(heart, "Wishlist heart (add)") {
                        _ = waitUntil(2) { false }
                        tap(heart, "Wishlist heart (options)")
                        tapAny("Add 1 more")
                        tap(heart, "Wishlist heart (options)")
                        shot("wishlist-options")
                        tapAny("Remove 1 copy (1 left)")
                    }
                    goBack()
                }
            }
            tapTab("Home")
            check(label(element("home.count")).contains("28 cards"), "Adding Ash Blossom makes 28 cards (\(label(element("home.count"))))")
        }

        step("Create a deck and import a list") {
            tapTab("Collection")
            tap(element("segment.DECKS"), "DECKS segment")
            if tap(element("decks.new"), "New deck") {
                let field = element("nameEditor.field")
                if field.waitForExistence(timeout: 5) {
                    field.typeText("Test Deck")
                    shot("new-deck-name")
                    tap(element("nameEditor.save"), "Create deck")
                }
            }
            if tap(element("deck.Test Deck"), "Test Deck") {
                renameDeck(to: "My Spellcaster Test Deck With A Long Name")
                check(app.navigationBars["My Spellcaster Test Deck With A Long Name"].waitForExistence(timeout: 5),
                      "Renaming the deck shows the new name")
                renameDeck(to: "Test Deck")
                tapAny("Import deck list")
                let editor = element("deckimport.text")
                if tap(editor, "Deck list text editor") {
                    editor.typeText("Main\n3 Ash Blossom & Joyous Spring\n2 Dark Magician\n1 Raigeki\n3 Pot of Desires\nExtra\n1 Accesscode Talker\n2 Knightmare Unicorn\nSide\n2 Infinite Impermanence\n")
                    shot("deck-import-text")
                    let done = app.toolbars.buttons["Done"].firstMatch
                    if done.waitForExistence(timeout: 2) { safeTap(done, "Done") } else { check(false, "Keyboard has a Done button") }
                    tap(element("deckimport.read"), "Read list")
                    check(element("deckimport.name").waitForExistence(timeout: 5), "Deck import shows a deck name field")
                    shot("deck-import-preview")
                    tap(element("deckimport.create"), "Import into deck")
                }
                let owned = element("deck.owned")
                check(owned.waitForExistence(timeout: 5) && label(owned) == "9/14 owned", "Test Deck is 9/14 owned (\(label(owned)))")
                shot("test-deck")

                if tap(element("deck.missingList"), "Missing list") {
                    shot("missing-list")
                    if tap(element("missing.export"), "Missing export menu") {
                        tapAny("Share order list")
                        check(waitForShareSheet(), "Share sheet opens for the order list")
                        shot("missing-share")
                        dismissShareSheet()
                    }
                    tapAny("Close")
                }
                if tap(element("deck.pull"), "Pull from collection") {
                    tapAny("From collection & folders")
                    shot("after-pull")
                }
                goBack()
            }
        }

        step("Wishlist: pick a set, remove single copies, export the order") {
            tapTab("Wishlist")
            let count = element("wishlist.count")
            check(count.waitForExistence(timeout: 5) && label(count) == "6 cards", "Wishlist has 6 cards (\(label(count)))")
            shot("wishlist")
            if tap(element("wishlist.row.Pot of Desires"), "Pot of Desires row") {
                if let print = firstElement(prefix: "print.", excluding: "print.any") {
                    safeTap(print, "first print")
                    let code = String(print.identifier.dropFirst("print.".count))
                    let note = scrollTo(element("wishlistItem.note"))
                    if tap(note, "Note field") { note.typeText("Near Mint, English") }
                    check(app.keyboards.firstMatch.waitForExistence(timeout: 3), "Keyboard opens for the note")
                    app.navigationBars.staticTexts["Wishlist card"].firstMatch.tap()
                    check(waitUntil(3) { !self.app.keyboards.firstMatch.exists }, "Tapping outside the field hides the keyboard")
                    shot("wishlist-item")
                    tap(element("wishlistItem.done"), "Wishlist item done")
                    let row = element("wishlist.row.Pot of Desires")
                    check(row.waitForExistence(timeout: 5) && label(row).contains(code), "Row shows the chosen set \(code) (\(label(row)))")
                } else {
                    check(false, "Print options are listed for Pot of Desires")
                }
            }
            if tap(element("wishlist.remove.Knightmare Unicorn"), "Knightmare heart") {
                tapAny("Remove 1 copy (1 left)")
            }
            check(waitUntil(3) { label(count) == "5 cards" }, "Removing one copy leaves 5 cards (\(label(count)))")
            tap(element("wishlist.remove.Ash Blossom & Joyous Spring"), "Ash Blossom heart")
            check(waitUntil(3) { label(count) == "4 cards" }, "Removing Ash Blossom leaves 4 cards (\(label(count)))")
            shot("wishlist-after-removing")
            if tap(element("wishlist.export"), "Wishlist export") {
                tapAny("Share order list (with sets)")
                check(waitForShareSheet(), "Share sheet opens for the wishlist order")
                shot("wishlist-share")
                dismissShareSheet()
            }
        }

        step("Sell cards and see the sales history") {
            tapTab("Collection")
            tap(element("segment.ALL"), "ALL segment")
            let card = "Called by the Grave"
            searchCollection(card)
            if tap(element("item.\(card)"), card) {
                if tap(scrollTo(element("item.sell")), "Sell…") {
                    shot("sell-sheet")
                    tap(element("sell.confirm"), "Sell 1 of 2")
                }
                // The editor is scrolled down to "Sell…"; go back up to the quantity.
                let qty = scrollUpTo(element("item.quantity"))
                check(waitUntil(5) { qty.exists && label(qty).contains("Quantity: 1") }, "Selling 1 of 2 leaves 1 copy (\(label(qty)))")
                shot("after-selling-one")
                tap(scrollTo(element("item.sell")), "Sell… again")
                tap(element("sell.confirm"), "Sell all 1")
                check(waitUntil(5) { !self.element("item.\(card)").exists }, "Selling the last copy removes \(card)")
            }
            tap(element("collection.menu"), "Collection menu")
            tapAny("Sales history")
            let total = element("sales.total")
            check(total.waitForExistence(timeout: 5) && label(total).hasPrefix("2 cards sold"), "Sales history shows 2 cards sold (\(label(total)))")
            shot("sales")
            let row = app.cells.containing(NSPredicate(format: "label CONTAINS %@", "Called by the Grave")).firstMatch
            if row.waitForExistence(timeout: 3) {
                row.swipeLeft()
                tapAny("Undo sale")
            } else {
                check(false, "Sale row is listed")
            }
            goBack()
            check(element("item.Called by the Grave").waitForExistence(timeout: 5), "Undo sale puts the card back")
        }

        step("Delete a card, a folder and a deck") {
            tapTab("Collection")
            tap(element("segment.ALL"), "ALL segment")
            searchCollection("")
            let before = label(element("collection.summary"))
            searchCollection("Monster Reborn")
            if tap(element("item.Monster Reborn"), "Monster Reborn") {
                tap(scrollTo(element("item.delete")), "Delete card")
                check(waitUntil(5) { !self.element("item.Monster Reborn").exists }, "Deleted card disappears")
            }
            shot("after-delete-card")
            searchCollection("")
            let after = label(element("collection.summary"))
            check(after != before, "Card count changed after delete (\(before) → \(after))")

            tap(element("segment.FOLDERS"), "FOLDERS segment")
            if tap(element("folder.Binder"), "Binder") {
                tap(element("folder.menu"), "Folder menu")
                tapAny("Delete folder")
                tapAny("Delete folder, keep cards in collection")
                check(waitUntil(5) { !self.element("folder.Binder").exists }, "Binder folder is gone")
            }
            tap(element("segment.DECKS"), "DECKS segment")
            if tap(element("deck.Test Deck"), "Test Deck") {
                tap(element("deck.menu"), "Deck menu")
                tapAny("Delete")
                tapAny("Delete deck (cards go back to collection)")
                check(waitUntil(5) { !self.element("deck.Test Deck").exists }, "Test Deck is gone")
            }
            tap(element("segment.ALL"), "ALL segment")
            searchCollection("Accesscode")
            check(element("item.Accesscode Talker").waitForExistence(timeout: 5), "Cards from the deleted folder stay in the collection")
            shot("after-deletes")
        }

        step("Settings: find lost collection") {
            tapTab("Home")
            let before = label(element("home.count"))
            if tap(element("home.settings"), "Settings") {
                if tap(scrollTo(element("settings.backupNow")), "Back up now") {
                    let message = element("settings.backupMessage")
                    check(message.waitForExistence(timeout: 5) && label(message).hasPrefix("Saved:"),
                          "Back up now saves a backup (\(label(message)))")
                    shot("backup-now")
                }
                if tap(scrollTo(element("settings.recovery")), "Find lost collection") {
                    let cards = element("recovery.cards.0")
                    check(cards.waitForExistence(timeout: 20) && label(cards).hasPrefix("4 cards"),
                          "Finds the older database with 4 cards (\(label(cards)))")
                    shot("recovery-found")
                    if tap(element("recovery.restore.0"), "Restore this copy") {
                        tapAny("Add the found cards to them")
                        let summary = element("recovery.summary")
                        check(summary.waitForExistence(timeout: 10) && label(summary).hasPrefix("Restored 4 cards"),
                              "Says what was restored (\(label(summary)))")
                        shot("recovery-restored")
                    }
                    goBack()
                }
                tap(element("settings.done"), "Settings done")
            }
            let after = label(element("home.count"))
            check(waitUntil(5) { label(self.element("home.count")) != before },
                  "Home count grows after the restore (\(before) → \(after))")
            tapTab("Collection")
            searchCollection("")
            tap(element("segment.FOLDERS"), "FOLDERS segment")
            check(element("folder.Old Binder").waitForExistence(timeout: 5), "Restored folder Old Binder is listed")
            tap(element("segment.DECKS"), "DECKS segment")
            check(element("deck.Old Deck").waitForExistence(timeout: 5), "Restored deck Old Deck is listed")
            shot("recovery-collection")
            tap(element("segment.ALL"), "ALL segment")
        }

        step("Settings: switch prices to TCGplayer") {
            tapTab("Home")
            if tap(element("home.settings"), "Settings") {
                tapSegment("TCGplayer ($)")
                shot("settings")
                tap(element("settings.done"), "Settings done")
                check(waitUntil(3) { label(self.element("home.value")).hasPrefix("$") }, "Home value is in $ (\(label(element("home.value"))))")
                shot("home-tcgplayer")
            }
        }

        step("Scanner tab opens without a camera") {
            tapTab("Scan")
            _ = waitUntil(2) { false }
            shot("scanner")
            check(app.state == .runningForeground, "App still running after opening the scanner")
        }

        writeLog()
    }

    // MARK: - Helpers

    private func step(_ name: String, _ body: () -> Void) {
        note("== \(name)")
        XCTContext.runActivity(named: name) { _ in body() }
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func firstElement(prefix: String, excluding: String? = nil) -> XCUIElement? {
        let predicate = NSPredicate(format: "identifier BEGINSWITH %@", prefix)
        let matches = app.descendants(matching: .any).matching(predicate)
        _ = matches.firstMatch.waitForExistence(timeout: 5)
        for i in 0..<min(matches.count, 50) {
            let e = matches.element(boundBy: i)
            if e.identifier != excluding { return e }
        }
        return nil
    }

    @discardableResult
    private func tap(_ e: XCUIElement, _ what: String, timeout: TimeInterval = 8) -> Bool {
        guard e.waitForExistence(timeout: timeout) else {
            check(false, "Can't find \(what)")
            return false
        }
        safeTap(e, what)
        return true
    }

    /// A plain `tap()` on a covered element throws and ends the whole test; tap its center instead and log it.
    private func safeTap(_ e: XCUIElement, _ what: String) {
        // Menus and sheets animate in; asking for hittability mid-animation fails the whole test.
        _ = waitUntil(3) { e.exists && e.frame.width > 1 && e.frame.height > 1 }
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        guard e.exists, e.frame.width > 1 else { check(false, "\(what) has no frame"); return }
        if !e.isHittable { _ = waitUntil(2) { e.isHittable } }
        if e.isHittable {
            e.tap()
        } else {
            note("note: \(what) is not hittable, tapping its center")
            e.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
    }

    private func tapAny(_ label: String) {
        let e = app.buttons[label].firstMatch
        if e.waitForExistence(timeout: 6) {
            safeTap(e, "button '\(label)'")
        } else {
            let t = app.staticTexts[label].firstMatch
            if t.waitForExistence(timeout: 1) { safeTap(t, "text '\(label)'") } else { check(false, "Can't find button '\(label)'") }
        }
    }

    private func tapSegment(_ label: String) {
        let e = app.segmentedControls.buttons[label].firstMatch
        if e.waitForExistence(timeout: 5) { safeTap(e, "segment \(label)") } else { tapAny(label) }
    }

    private func tapTab(_ name: String) {
        let tab = app.tabBars.buttons[name]
        if tab.waitForExistence(timeout: 5) { safeTap(tab, "tab \(name)") } else { check(false, "Tab \(name) missing") }
    }

    private func renameDeck(to name: String) {
        guard tap(element("deck.menu"), "Deck menu") else { return }
        tapAny("Rename")
        let field = element("nameEditor.field")
        guard field.waitForExistence(timeout: 5) else { check(false, "Rename shows a name field"); return }
        check(field.frame.width > 250, "Rename field is wide (\(Int(field.frame.width)) pt)")
        // The field opens focused with the cursor after the current name.
        _ = waitUntil(1) { false }
        let current = (field.value as? String) ?? ""
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count + 3) + name)
        shot("rename-deck")
        tap(element("nameEditor.save"), "Save name")
    }

    /// Types into the collection search (empty text clears it), the way a user finds one card in a long grid.
    private func searchCollection(_ text: String) {
        let search = element("collection.search")
        guard search.waitForExistence(timeout: 5) else { check(false, "Can't find collection search"); return }
        let clearButton = element("collection.search.clear")
        if clearButton.exists { safeTap(clearButton, "clear search") }
        guard !text.isEmpty else { dismissKeyboard(); return }
        safeTap(search, "collection search")
        search.typeText(text + "\n")
        _ = waitUntil(1) { false }
    }

    /// Label of an element, or a marker when it is not on screen (reading `label` of a missing element fails the test).
    private func label(_ e: XCUIElement) -> String {
        e.exists ? e.label : "<not found>"
    }

    private func goBack() {
        let back = app.navigationBars.buttons.element(boundBy: 0)
        if back.waitForExistence(timeout: 3) { safeTap(back, "back") }
    }

    private func clear(_ field: XCUIElement) {
        let clearButton = field.buttons["Clear text"]
        if clearButton.exists {
            clearButton.tap()
        } else if let value = field.value as? String, !value.isEmpty {
            field.tap()
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: value.count))
        }
    }

    private func dismissKeyboard() {
        if app.keyboards.firstMatch.exists {
            app.keyboards.buttons["return"].firstMatch.exists ? app.keyboards.buttons["return"].firstMatch.tap() : app.typeText("\n")
        }
    }

    /// Scrolls the frontmost list / form up until the element is loaded.
    private func scrollTo(_ e: XCUIElement) -> XCUIElement {
        var tries = 0
        while !e.waitForExistence(timeout: 1.5) && tries < 5 {
            app.swipeUp()
            tries += 1
        }
        return e
    }

    private func shareSheetVisible() -> Bool {
        app.otherElements["ActivityListView"].exists ||
            app.navigationBars["UIActivityContentView"].exists ||
            app.cells["Copy"].exists
    }

    private func scrollUpTo(_ e: XCUIElement) -> XCUIElement {
        var tries = 0
        while !e.waitForExistence(timeout: 1.5) && tries < 5 {
            app.swipeDown()
            tries += 1
        }
        return e
    }

    private func waitForShareSheet() -> Bool {
        waitUntil(8) { self.shareSheetVisible() }
    }

    /// Closes the system share sheet without touching the app's own "Close" button underneath it.
    private func dismissShareSheet() {
        let ownClose = app.navigationBars["UIActivityContentView"].buttons["Close"]
        if ownClose.exists && ownClose.isHittable {
            ownClose.tap()
        } else {
            // Tap the dimmed area above the half-height sheet.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.22)).tap()
        }
        if !waitUntil(3, { !self.shareSheetVisible() }) {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.99)))
            _ = waitUntil(3) { !self.shareSheetVisible() }
        }
        check(!shareSheetVisible(), "Share sheet closes")
    }

    private func waitUntil(_ seconds: TimeInterval, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        repeat {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        } while Date() < end
        return condition()
    }

    private func check(_ ok: Bool, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        note((ok ? "PASS " : "FAIL ") + message)
        if !ok {
            shot("FAIL")
            XCTFail(message, file: file, line: line)
        }
    }

    private func note(_ line: String) {
        print("[userflow] \(line)")
        logLines.append(line)
        writeLog()
    }

    private func writeLog() {
        guard let outDir else { return }
        try? logLines.joined(separator: "\n").write(to: outDir.appendingPathComponent("steps.log"), atomically: true, encoding: .utf8)
    }

    private func shot(_ name: String) {
        shotCounter += 1
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let outDir {
            let file = outDir.appendingPathComponent(String(format: "%02d-%@.png", shotCounter, name))
            try? screenshot.pngRepresentation.write(to: file)
        }
    }
}
