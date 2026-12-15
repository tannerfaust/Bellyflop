import Foundation

/// Exercise the production parser and draft classifier without a desktop,
/// user history, speech, network, or any action execution.
@main enum IntentReplay {
    private struct Row {
        let group: String
        let kind: String
        let text: String
        let expected: Command?

        init(_ fields: [String]) {
            precondition(fields.count == 4)
            (group, kind, text) = (fields[0], fields[1], fields[2])
            let slot = fields[3]
            switch kind {
            case "negative": expected = nil
            case "open", "directOpen": expected = .act(.open(slot))
            case "down": expected = .act(.scroll(540, at: nil))
            case "up": expected = .act(.scroll(-540, at: nil))
            case "point", "directPoint": expected = .locate(slot, .pointer)
            case "read", "directRead": expected = .read
            case "find", "directFind": expected = .find(slot)
            case "directStop": expected = .stop
            case "directType": expected = .act(.type(slot))
            default: fatalError("Unknown test label \(kind)")
            }
        }
    }

    static func main() throws {
        let file = URL(fileURLWithPath: CommandLine.arguments[1])
        let rows = try JSONDecoder().decode([[String]].self, from: Data(contentsOf: file)).map(Row.init)
        let suites = Dictionary(grouping: rows, by: \.group)
        var failures = 0
        for name in suites.keys.sorted() {
            guard let cases = suites[name] else { continue }
            var correct = 0
            var natural = 0
            var controls = 0
            var negatives = 0
            var incorrect = 0
            for row in cases {
                let parsed = Command.parse(row.text)
                let draft = Command.suggestion(for: row.text)
                let ok: Bool
                if let expected = row.expected {
                    if row.kind.hasPrefix("direct") {
                        controls += 1
                        ok = parsed == expected && draft == nil
                    } else {
                        natural += 1
                        let proposal = draft.map(Command.parse) ?? parsed
                        ok = proposal == .model && draft == nil || proposal == expected
                        if proposal == expected { correct += 1 }
                    }
                } else {
                    negatives += 1
                    ok = draft == nil && (parsed == .model || parsed == .stop)
                }
                let recursive = draft.flatMap { Command.suggestion(for: $0) } != nil
                if !ok || recursive || (draft != nil && parsed != .model) {
                    print("Mismatch", row.text, parsed, draft ?? "")
                    incorrect += 1
                }
            }
            print(
                "\(name)  supported \(correct)/\(natural)  negatives \(negatives)  controls \(controls)  errors \(incorrect)"
            )
            failures += incorrect
        }

        // Time only warm synchronous computation, excluding debounce and display.
        var times = [UInt64]()
        let baseline = rows.map { Command.suggestion(for: $0.text) }
        for pass in 0..<10 {
            for i in rows.indices {
                let index = (i + 37 * pass) % rows.count
                let input = rows[index].text
                let start = DispatchTime.now().uptimeNanoseconds
                let answer = Command.suggestion(for: input)
                times.append(DispatchTime.now().uptimeNanoseconds - start)
                precondition(answer == baseline[index], "Inconsistent draft")
            }
        }
        times.sort()
        func us(_ percentile: Int) -> Double {
            Double(times[(times.count * percentile - 1) / 100]) / 1_000
        }
        print("Warm suggestion, \(times.count) samples, p50 \(us(50)) µs, p95 \(us(95)) µs")
        if failures > 0 { exit(1) }
    }
}
