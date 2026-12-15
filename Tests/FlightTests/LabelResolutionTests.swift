import Flight
import Testing

@Suite("OCR label resolution")
struct LabelResolutionTests {
    @Test(arguments: [
        ("Ready", "Already signed in"), ("File", "Profile"), ("Edit", "Credit card"),
        ("Send", "Resend"), ("Save As", "Autosave As"), ("Open", "Reopen last"),
        ("35%", "135%"), ("35%", "0.35%"), ("Ready", "state_ready"), ("7", "B7"),
        ("готов", "Подготовка"), ("باب", "أسباب"), ("ספר", "מספר"), ("फाइल", "प्रोफाइल"),
        ("Save", "S\u{0430}ve"),  // Cyrillic а
        ("?", "Help?"),
    ])
    func noCandidate(_ query: String, _ label: String) {
        let labels = LabelMap("[11,22] \(label)")
        #expect(labels.matches(query, exact: false).isEmpty)
        #expect(labels.matches(query, exact: true).isEmpty)
    }

    @Test(arguments: [
        ("Ready", "Status:Ready"), ("Save As", "File › Save As…"), ("résumé", "View RESUME.pdf"),
        ("sav", "Save"), ("Edit", "Credit / Edit"), ("Save", "Autosave Save"),
        ("35%", "Downloading 35%"), ("C++", "Learn C++"), ("[x]", "Flag [x]"), ("+", "Add+"),
        ("①", "Step ① First"), ("go go", "Cargo Go Go"), ("Ready", "Ready / Ready"),
        ("Готово", "Загрузка: Готово"), ("حفظ", "ملف / حفظ"), ("שמירה", "פעולה • שמירה"),
        ("हटाएँ", "फ़ाइल हटाएँ"), ("保存", "ファイルを保存"), ("文件", "打开文件"), ("저장", "다른 이름으로 저장"),
    ])
    func partialMatchCannotClick(_ query: String, _ label: String) {
        let labels = LabelMap("[70,80] \(label)")
        #expect(labels.matches(query, exact: false).map(\.center) == [Point(70, 80)])
        #expect(labels.matches(query, exact: true).isEmpty)
    }

    @Test(arguments: [
        ("Ready", "Already signed in", "Status • Ready now"), ("File", "Profile", "New File"),
        ("35%", "135%", "Download 35%"), ("готов", "Подготовка", "Задача готова"),
    ])
    func ignoresEmbeddedTextInEitherOrder(_ query: String, _ distractor: String, _ target: String) {
        for (scene, expected) in [
            ("[11,22] \(distractor)\n[33,44] \(target)", Point(33, 44)),
            ("[1000,0] \(target)\n[0,1000] \(distractor)", Point(1000, 0)),
        ] {
            let labels = LabelMap(scene)
            #expect(labels.matches(query, exact: false).map(\.center) == [expected])
            #expect(labels.matches(query, exact: true).isEmpty)
        }
    }

    @Test func ambiguousPrefixesRemainAmbiguous() {
        let labels = LabelMap("[11,22] Save As…\n[33,44] Save a Copy\n[55,66] Save As…")
        #expect(
            labels.matches("Save", exact: false).map(\.center) == [Point(11, 22), Point(33, 44), Point(55, 66)])
        #expect(labels.matches("Save", exact: true).isEmpty)
    }

    @Test func allFoldedFullMatchesTakePrecedence() {
        let labels = LabelMap("[11,22] Resume later\n[33,44] “Résumé”\n[55,66] RESUME!\n[77,88] Resume…")
        for exact in [false, true] {
            #expect(labels.matches("resume", exact: exact).map(\.center) == [Point(33, 44), Point(55, 66)])
            #expect(labels.matches("Resume…", exact: exact).map(\.center) == [Point(77, 88)])
        }
    }

    @MainActor @Test func guideRefusesAmbiguityAndChecksConsentOnAMiss() async throws {
        let f = FlightFixture()
        defer { f.runner.stop() }
        f.settings.mode = .guide
        f.settings.sight = .text
        f.settings.destination = "example.invalid"
        f.mac.labels = "[11,22] Profile\n[33,44] New File\n[55,66] Files"
        #expect(try await f.failure("Point to File").contains("Several"))
        f.mac.labels = "[11,22] Profile"
        #expect(try await f.approval("Point to File").kind == .sharing)
        #expect(f.mac.actions.isEmpty && f.model.requests.isEmpty)
    }
}
