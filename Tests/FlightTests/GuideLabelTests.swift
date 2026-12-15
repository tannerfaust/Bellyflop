import Flight
import Testing

@Suite("Guide OCR typography")
struct GuideLabelTests {
    @Test(arguments: [
        ("Save As", "Save   As"), ("New Window", "File › New\tWindow…"),
        ("System Settings", "System\u{00A0}Settings"), ("35 %", "Progress 35\u{202F}%"),
        ("Показать все", "Показать\u{2009}все"), ("保存 文件", "保存\u{3000}文件"),
        ("حفظ باسم", "حفظ\u{00A0}باسم"), ("Open   Recent", "Open Recent"),
        ("Don't Save", "Don’t Save"), ("L’Éditeur", "L'éditeur"),
        ("Wi-Fi Settings", "System › Wi\u{2011}Fi\u{00A0}Settings"),
        ("Sign-In Options", "Sign\u{2010}In Options"),
    ])
    func guidePreservesOriginalRow(_ query: String, _ text: String) {
        let labels = LabelMap("[23,45] Other\n[67,89] \(text)")
        let matches = labels.matches(query, exact: false)
        #expect(matches.map(\.text) == [text])
        #expect(matches.map(\.center) == [Point(67, 89)])
        #expect(labels.matches(query, exact: true).isEmpty)
    }

    @Test func completeGuideLabelBeatsLongerPrefixInEitherOrder() {
        for rows in [
            "[9,1] New Tab Group\n[3,2] New\tTab",
            "[3,2] New\tTab\n[9,1] New Tab Group",
        ] {
            let labels = LabelMap(rows)
            #expect(labels.matches("New Tab", exact: false).map(\.center) == [Point(3, 2)])
            #expect(labels.matches("New Tab", exact: true).isEmpty)
        }
    }

    @Test func equivalentRowsRemainAmbiguous() {
        let labels = LabelMap("[1,2] Sign in\n[3,4] Sign\u{A0}in\n[5,6] SIGN IN!\n[7,8] Sign in Options")
        for query in ["Sign in", "Sign  in"] {
            #expect(
                labels.matches(query, exact: false).map(\.center) == [Point(1, 2), Point(3, 4), Point(5, 6)])
        }
        #expect(labels.matches("Sign in", exact: true).map(\.center) == [Point(1, 2), Point(5, 6)])
        #expect(labels.matches("Sign  in", exact: true).isEmpty)
        let wifi = LabelMap("[1,2] Wi\u{2011}Fi\n[3,4] Wi\u{2010}Fi")
        #expect(wifi.matches("Wi-Fi", exact: false).map(\.center) == [Point(1, 2), Point(3, 4)])
        #expect(wifi.matches("Wi-Fi", exact: true).isEmpty)
    }

    @Test(arguments: [
        ("Save As", "Save\n[70,80] As"), ("Save As", "Autosave   As"), ("35 %", "0.35\u{202F}%"),
        ("Sign in", "Sign\u{2028}in"), ("Sign in", "Sign\u{200B}in"), ("Sign in", "Sign-in"),
        ("Don't Save", "Dont Save"), ("Wi-Fi", "Wi–Fi"), ("Wi-Fi", "WiFi"), ("Wi-Fi", "Wi−Fi"),
        ("-", "Wi\u{2011}Fi"), ("'", "Don’t Save"), ("Wi-Fi -5", "Wi\u{2011}Fi \u{2011}5"),
        ("Don't 'Go'", "Don’t ’Go’"),
        ("New Tab", "New   Table"), ("Export PDF", "Export\u{A0}PDFX"), ("Wi-Fi", "Wi\u{2011}Final"),
        ("Version 2", "Version\u{202F}20"), ("Page Setup", "Page   Setup_id"),
        ("Version 2", "Version\u{A0}2.1"), ("Learn C", "Learn\u{A0}C++"), ("Wi-Fi", "Wi\u{2011}Fi+"),
        ("System Settings", "System\u{A0}Settings.json"),
    ])
    func noTarget(_ query: String, _ text: String) {
        let labels = LabelMap("[23,45] \(text)")
        #expect(labels.matches(query, exact: false).isEmpty)
        #expect(labels.matches(query, exact: true).isEmpty)
    }

    @Test func literalPrefixesStillWorkInRowsWithUnrelatedSpacing() {
        let labels = LabelMap("[3,4] Save As   ⇧⌘S")
        #expect(labels.matches("Save A", exact: false).map(\.center) == [Point(3, 4)])
        #expect(labels.matches("Save A", exact: true).isEmpty)
    }

    @Test(arguments: [
        ("Save", "Saved passwords"), ("Open", "OpenAI"), ("Edit", "Document Editor"),
        ("Tab", "Table"), ("Menu", "MenuBar"), ("File", "Files"), ("Next Tab", "Next Tablet"),
        ("Duplicate Tab", "Duplicate Table"), ("Pin Tab", "Pin Table"), ("Main Menu", "Main Menus"),
        ("Share Menu", "Share MenuBar"), ("Mute Tab", "Mute Tablet"),
        ("New Tab", "New Table"), ("New  Tab", "New  Table"), ("Page Setup", "Page Setup2"),
        ("Settings", "Settings_backup"), ("Sign In", "Sign into another account"),
    ])
    func aControlNameCannotPointInsideALongerWord(_ title: String, _ row: String) {
        let labels = LabelMap("[4,5] \(row)")
        #expect(labels.matches(title, exact: false).isEmpty)
        #expect(labels.matches(title, exact: true).isEmpty)
    }

    @Test(arguments: [
        ("Search", "Search:"), ("Save As", "Save As… ⇧⌘S"), ("Save", "Saved · Save"),
        ("Tab", "New Tab"), ("Menu", "Main Menu"), ("sav", "Save"),
    ])
    func acceptsWordEndingsAndAbbreviations(_ title: String, _ row: String) {
        let labels = LabelMap("[4,5] \(row)")
        #expect(labels.matches(title, exact: false).map(\.center) == [Point(4, 5)])
        #expect(labels.matches(title, exact: true).isEmpty)
    }

    @Test func neverSelectsOneRowByDiscardingAnAmbiguousPrefix() {
        let labels = LabelMap("[1,2] New File\n[3,4] Files")
        #expect(labels.matches("File", exact: false).map(\.center) == [Point(1, 2), Point(3, 4)])
        #expect(labels.matches("File", exact: true).isEmpty)
    }
}
