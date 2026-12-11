import XCTest

/// How much the invisible tap areas help, measured: everyday messages typed
/// by a simulated finger that lands around each key with Gaussian scatter,
/// letters counted wrong with plain geometry and with KeyTargets. Off unless
/// asked for (GLYF_KEYTARGET_SIM=1 → TEST_RUNNER_GLYF_KEYTARGET_SIM=1);
/// prints `SIM|` rows to grep. It tuned maxShift and weight (2026-12-11).
final class KeyTargetsSimTests: XCTestCase {

    static let messages = """
    hey are you free tonight
    what time does the movie start
    i will be there in ten minutes
    can you send me the address please
    thanks so much for the help yesterday
    let me know when you get home
    i think we should leave early tomorrow
    did you see the game last night
    sorry i missed your call
    running a bit late but almost there
    have you eaten yet
    the meeting got moved to friday afternoon
    happy birthday hope you have a great day
    where do you want to go for dinner
    i am working from home today
    please remember to bring the charger
    that sounds like a great plan
    my phone battery is about to die
    could you pick up some milk on the way back
    we are going to the beach this weekend
    i love this song so much
    what are you doing right now
    just finished the report and sent it over
    good morning how did you sleep
    the train is delayed again
    i really need a coffee
    can we talk later tonight
    she said she would call back in an hour
    i forgot my keys at the office
    are we still on for lunch tomorrow
    the weather is beautiful today
    tell me when you are ready
    i will check and let you know
    he wants to know if you are coming
    this is the best pizza i have ever had
    do you have the password for the wifi
    my flight lands at seven in the evening
    please share the photos from the trip
    we should catch up soon
    i am so tired after work
    thank you for the lovely gift
    what do you think about the new design
    the kids are asleep finally
    can you help me move on saturday
    i just got the tickets for the concert
    how much did it cost
    let us know if you need anything
    i will be back in a few minutes
    the store closes at nine
    are you watching the new show
    i have a doctor appointment at three
    remind me to buy flowers for mom
    see you at the station
    that was the funniest thing ever
    i cannot believe it is already december
    please keep me posted
    she is bringing her friend to the party
    which restaurant did you book
    we need to finish this by monday
    my internet is really slow today
    """.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }

    /// What a dictionary can't know: names, brands, slang, codes. The cost
    /// side of the bargain — these must not get much worse.
    static let names = """
    arpit glyf zomato swiggy priya rahul kavya
    lol brb tbh ngl idk smh fr
    xoxo yolo omw hbu wbu
    kubernetes figma vercel solana jupiter
    quokka zyzzyva kvetch fjord pzazz
    """.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }

    private struct Rng {
        var state: UInt64
        mutating func next() -> Double {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            z ^= z >> 31
            return Double(z >> 11) / Double(1 << 53)
        }
        mutating func gaussian() -> Double {
            let u = max(next(), 1e-12), v = next()
            return sqrt(-2 * log(u)) * cos(2 * .pi * v)
        }
    }

    func testSimulate() throws {
        guard ProcessInfo.processInfo.environment["GLYF_KEYTARGET_SIM"] != nil else {
            throw XCTSkip("GLYF_KEYTARGET_SIM not set")
        }
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let trie = try XCTUnwrap(GlydTrie.mapped(path: repo.appendingPathComponent("app/dict/en.glyd").path))
        let engine = TypingEngine(base: trie)

        let pitch: CGFloat = 40, rowPitch: CGFloat = 54
        let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"], offsets: [CGFloat] = [0, 0.5, 1.5]
        var centres: [CGPoint] = [], letters: [UInt32?] = [], index: [Character: Int] = [:]
        for (r, row) in rows.enumerated() {
            for (k, ch) in row.enumerated() {
                index[ch] = centres.count
                centres.append(CGPoint(x: (CGFloat(k) + 0.5 + offsets[r]) * pitch, y: (CGFloat(r) + 0.5) * rowPitch))
                letters.append(ch.unicodeScalars.first!.value)
            }
        }
        func nearest(_ p: CGPoint) -> Int {
            centres.indices.min { a, b in
                hypot((centres[a].x - p.x) / pitch, (centres[a].y - p.y) / rowPitch)
                    < hypot((centres[b].x - p.x) / pitch, (centres[b].y - p.y) / rowPitch)
            }!
        }

        struct Config { let shift: Float; let weight: Float }
        var configs = [Config(shift: 0, weight: 0)]
        for shift in [Float(0.22), 0.26, 0.3] { for weight in [Float(0.3), 0.5] { configs.append(Config(shift: shift, weight: weight)) } }
        let corpora: [(String, [String])] = [("messages", Self.messages), ("names", Self.names)]

        for (corpusName, corpus) in corpora {
        for scatter in [0.22, 0.28] {
            for config in configs {
                var letterErrors = 0, letterCount = 0, wordErrors = 0, wordCount = 0
                var rng = Rng(state: 42)
                for _ in 0..<3 {
                    for message in corpus {
                        var previous: String?
                        for word in message.split(separator: " ").map(String.init) {
                            var typed = ""
                            for ch in word {
                                guard let i = index[ch] else { typed.append(ch); continue }
                                let p = CGPoint(x: centres[i].x + CGFloat(rng.gaussian() * scatter) * pitch,
                                                y: centres[i].y + CGFloat(rng.gaussian() * scatter) * rowPitch)
                                let base = nearest(p)
                                var got = base
                                if config.shift > 0 {
                                    got = KeyTargets.resolve(point: p, base: base, centres: centres, letters: letters,
                                                             odds: engine.nextLetterOdds(typed: typed, previous: previous),
                                                             pitch: pitch, rowPitch: rowPitch,
                                                             maxShift: config.shift, weight: config.weight)
                                }
                                let out = Character(Unicode.Scalar(letters[got]!)!)
                                typed.append(out)
                                letterCount += 1
                                if out != ch { letterErrors += 1 }
                            }
                            wordCount += 1
                            if typed != word { wordErrors += 1 }
                            previous = typed
                        }
                    }
                }
                let le = 100 * Double(letterErrors) / Double(letterCount)
                let we = 100 * Double(wordErrors) / Double(wordCount)
                print(String(format: "SIM|%@|scatter %.2f|shift %.2f|weight %.1f|letters wrong %.2f%%|words wrong %.2f%%",
                             corpusName, scatter, config.shift, config.weight, le, we))
            }
        }
        }
    }
}
