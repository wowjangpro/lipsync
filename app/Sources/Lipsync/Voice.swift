import FluidAudio
import Foundation

/// 일을 시키는 목소리를 스스로 익혀, 익힌 뒤에는 그 목소리의 말만 넘긴다.
/// 목소리의 특징은 이 맥 안에서만 계산하고 이 맥에만 둔다.
@MainActor
final class Voice {
    private struct Group: Codable {
        var center: [Float]
        /// 이 목소리가 시켜서 비서가 실제로 움직인 횟수.
        var asked = 0
        var heard = 0
    }
    private struct State: Codable {
        /// learning: 익히는 중이라 모두 듣는다. locked: 주인 목소리만 듣는다. off: 사용자가 꺼서 모두 듣는다.
        var mode = "learning"
        var owner: [Float]?
        var groups: [Group] = []
    }

    private static let file = URL(filePath: ProcessInfo.processInfo.environment["LIPSYNC_GUIDES"] ?? Brain.guides.path).appending(path: "voice.json")
    private static func number(_ key: String, _ fallback: Double) -> Double { ProcessInfo.processInfo.environment[key].flatMap(Double.init) ?? fallback }
    /// 이만큼 일을 시킨 뒤에 주인을 정한다.
    private static let need = Int(number("LIPSYNC_VOICE_AFTER", 20))
    /// 주인 목소리와 이보다 멀면 다른 사람으로 본다.
    private static let limit = Float(number("LIPSYNC_VOICE_LIMIT", 0.45))
    /// 이보다 짧은 말은 누구 목소리인지 가리기 어려워 그대로 받는다.
    private static let shortest = 1.0

    private var state = (try? JSONDecoder().decode(State.self, from: Data(contentsOf: Voice.file))) ?? State()
    private var diarizer: DiarizerManager?
    /// 방금 들은 말이 속한 목소리.
    private var pending: Int?
    /// 방금 들은 말의 목소리 특징.
    private var heardPrint: [Float]?
    /// 지금 하는 일을 시킨 목소리. 주인을 아직 익히는 중일 때, 일이 끝날 때까지만 기준으로 쓴다. 파일로 남기지 않는다.
    private var boss: [Float]?
    /// 비서에게 넘겼고 아직 비서에게 한 말인지 가려지지 않은 말들. 그 목소리 특징과 넘긴 때.
    private var awaiting: [Int: (print: [Float]?, at: Date, idle: Bool, named: Bool)] = [:]
    /// 기준 목소리가 일을 시작한 말이나 이름을 부른 말에서 온 것이 아니다. 이름을 부른 말이 받아들여지면 그 목소리로 바꾼다.
    private var bossSoft = false
    private var heardNamed = false
    /// 목소리를 가릴 수 없는 짧은 말로 시작된 일이다. 기준이 설 때까지는 모두 받고, 처음 받아들여진 긴 말의 목소리를 기준으로 삼는다.
    private var openStart = false
    /// 방금 들은 말이 쉬고 있을 때 들린 것인지.
    private var heardIdle = false
    private var deciding: Bool { awaiting.values.contains { Date().timeIntervalSince($0.at) < 20 } }
    /// 비서에게 넘긴 말과 그 목소리. 비서가 자기에게 한 말로 받아들이면 그 목소리가 시킨 것으로 센다.
    private var sent: [Int: Int] = [:]
    /// 다른 목소리라 넘긴 마지막 말.
    private var passed: (text: String, print: [Float])?
    /// 다른 목소리라 넘긴 최근 말들. 설정 창에서 보고 내 목소리라고 바로잡을 수 있다. 파일로 남기지 않는다.
    private(set) var skipped: [(text: String, print: [Float])] = []
    struct Summary: Equatable {
        let mode: String, asked: Int, need: Int, ready: Bool
        /// 직접 등록하는 중이면 지금까지 받은 문장 수. 아니면 nil.
        var enrolled: Int? = nil
        var enrollNote = ""
    }
    var summary: Summary {
        Summary(mode: state.mode, asked: state.groups.reduce(0) { $0 + $1.asked }, need: Self.need, ready: diarizer != nil,
                enrolled: enrolling ? taken.count : nil, enrollNote: enrollNote)
    }
    var onDecided: (String) -> Void = { _ in }
    var onLog: (String) -> Void = { _ in }

    func start() {
        Task {
            do {
                let models = try await DiarizerModels.downloadIfNeeded()
                let d = DiarizerManager()
                d.initialize(models: models)
                diarizer = d
                onLog("목소리 구분 준비됨 (\(state.mode))")
            } catch {
                // 모델이 없으면 가리지 않고 모두 듣는다.
                onLog("목소리 구분을 쓸 수 없음: \(error.localizedDescription)")
            }
        }
    }

    private func save() {
        try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? JSONEncoder().encode(state).write(to: Self.file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.file.path)
    }

    private static func distance(_ a: [Float], _ b: [Float]) -> Float { SpeakerUtilities.cosineDistance(a, b) }
    private static func blend(_ a: [Float], _ b: [Float], _ share: Float) -> [Float] {
        let mixed = zip(a, b).map { $0 * (1 - share) + $1 * share }
        let size = mixed.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return size > 0 ? mixed.map { $0 / size } : a
    }

    /// 하던 일이 끝났다. 그 일을 시킨 목소리는 잊는다.
    func taskEnded() {
        if boss != nil { onLog("일이 끝나 일을 시킨 목소리를 잊음") }
        boss = nil
        openStart = false
        bossSoft = false
    }

    /// 주인을 익히는 중에 일하는 동안 들린 말: 그 일을 시킨 목소리이거나 비서의 이름을 부른 말만 넘긴다.
    /// 일을 시킨 목소리가 없으면(글로 시킨 일) 이름을 부른 말만 넘기고, 그 말이 받아들여지면 그 목소리가 기준이 된다.
    private func fromBoss(_ print: [Float]?, text: String, seconds: Double) -> Bool {
        if Phrases.callsMe(text, name: Prefs.callName) {
            onLog("비서를 불러서 받음")
            return true
        }
        // 일을 시킨 말이 비서에게 한 말인지 아직 가려지는 중이면 기준이 없다. 그동안은 모두 받는다.
        guard let boss else {
            if deciding || openStart { return true }
            onLog("일을 시킨 목소리가 없어 비서를 부른 말만 받음")
            return false
        }
        guard let print else {
            onLog("짧아서 누구 목소리인지 가릴 수 없어 넘김")
            return false
        }
        let d = Self.distance(boss, print)
        onLog(String(format: "일을 시킨 목소리와의 거리 %.2f (%.1f초)", d, seconds))
        guard d < Self.limit else { return false }
        if d < 0.25, seconds >= 2 { self.boss = Self.blend(boss, print, 0.1) }
        return true
    }

    /// 이 말을 비서에게 넘겨도 되는지. working: 비서가 일을 하고 있는 중인지.
    func accepts(_ samples: [Float], text: String, working: Bool = false, pieces: [Ears.Piece] = []) -> Bool {
        pending = nil
        heardPrint = nil
        heardIdle = !working
        heardNamed = Phrases.callsMe(text, name: Prefs.callName)
        let seconds = Double(samples.count) / 16000
        // 멈추라는 말은 누구 목소리든 받는다. 멈추는 것은 틀려도 안전한 쪽이다.
        guard state.mode != "off", let diarizer, !Phrases.isStop(text) else { return true }
        let made = seconds >= Self.shortest ? (try? diarizer.extractSpeakerEmbedding(from: samples)).flatMap { diarizer.validateEmbedding($0) ? $0 : nil } : nil
        // 주인을 익히는 중이고 일하는 중이면, 아주 짧은 말도 그 일을 시킨 목소리인지 가릴 수 없어 넘기지 않는다.
        if state.mode != "locked", working, made == nil {
            guard fromBoss(nil, text: text, seconds: seconds) else {
                // 목소리 특징이 없어 나중에 내 말이었다고 바로잡을 수 없다. 앞서 넘긴 다른 말이 대신 쓰이지 않게 지운다.
                passed = nil
                return false
            }
            return true
        }
        // 주인이 정해져 있으면 아주 짧은 말은 누구 목소리든 받는다.
        guard let print = made else { return true }
        heardPrint = print
        if state.mode == "locked", let owner = state.owner {
            let d = Self.distance(owner, print)
            onLog(String(format: "목소리 거리 %.2f (%.1f초)", d, seconds))
            guard d < Self.limit else {
                passed = (text, print)
                skipped = Array((skipped + [(text, print)]).suffix(5))
                return false
            }
            // 확실히 주인인 말로 기준을 조금씩 따라가게 한다.
            if d < 0.25, seconds >= 2 {
                state.owner = Self.blend(owner, print, 0.05)
                save()
            }
            return true
        }
        // 익히는 중: 비슷한 목소리끼리 모은다.
        let near = state.groups.indices.map { ($0, Self.distance(state.groups[$0].center, print)) }.min { $0.1 < $1.1 }
        if let (i, d) = near, d < 0.4 {
            state.groups[i].heard += 1
            state.groups[i].center = Self.blend(state.groups[i].center, print, 1 / Float(min(state.groups[i].heard, 20)))
            pending = i
        } else {
            if state.groups.count >= 12, let weakest = state.groups.indices.min(by: { (state.groups[$0].asked, state.groups[$0].heard) < (state.groups[$1].asked, state.groups[$1].heard) }) {
                state.groups.remove(at: weakest)
            }
            state.groups.append(Group(center: print, heard: 1))
            pending = state.groups.count - 1
        }
        onLog("목소리 \(state.groups.count)가지, 지금 말은 \((pending ?? -1) + 1)번")
        save()
        guard working, !fromBoss(print, text: text, seconds: seconds) else { return true }
        passed = (text, print)
        skipped = Array((skipped + [(text, print)]).suffix(5))
        return false
    }

    /// 방금 accepts 가 본 덩어리 안에서 목소리가 바뀐 것이 분명했는지. accepts 를 부른 그 흐름 안에서만 그 말의 것이다.
    private(set) var heardMixed = false
    /// 그 덩어리의 어느 부분이 누구 목소리인지 적은 한 줄. 섞였을 때만 있다.
    private(set) var heardNote: String?
    /// 조각마다 본 것. 조각을 견줘 봤으면 섞이지 않았어도 채운다.
    struct Part { let text: String; let seconds: Double; let label: String; let distance: Float? }
    private(set) var heardParts: [Part] = []
    /// 방금 accepts 의 셈(점검용). 통짜 벡터와 기준의 거리, 특징을 뽑은 횟수, 조각을 보는 데 든 시간.
    private(set) var heardTally: (whole: Float?, wholes: Int, parts: Int, ms: Double) = (nil, 0, 0, 0)

    enum Who { case owner, other, tooShort, undecided }
    private var glance: (at: Date, who: Who) = (.distantPast, .undecided)

    /// 말이 끝나기 전에, 지금 들리는 소리가 주인 목소리인지 미리 가린다.
    /// 주인이 정해지지 않았으면 undecided, 소리가 모자라 아직 가릴 수 없으면 tooShort.
    func glance(_ samples: [Float], working: Bool = false) -> Who {
        // 주인을 익히는 중에 일하고 있으면 그 일을 시킨 목소리를 기준으로 본다. 기준이 없으면 이름을 부른 말만 받으니 손을 멈추지 않는다.
        if state.mode == "learning", working, diarizer != nil, boss == nil, !deciding, !openStart { return .other }
        guard let diarizer, let owner = state.mode == "locked" ? state.owner : (state.mode == "learning" && working ? boss : nil) else { return .undecided }
        // 말하는 내내 여러 번 불린다. 방금 가린 것은 잠깐 그대로 쓴다.
        if Date().timeIntervalSince(glance.at) < 0.4 { return glance.who }
        var who = Who.tooShort
        if Double(samples.count) / 16000 >= Self.shortest, let print = try? diarizer.extractSpeakerEmbedding(from: samples), diarizer.validateEmbedding(print) {
            who = Self.distance(owner, print) < Self.limit ? .owner : .other
        }
        glance = (Date(), who)
        return who
    }

    // MARK: - 직접 등록

    /// 문장 몇 개를 읽어 주인 목소리를 바로 정한다.
    static let sentences = ["오늘 할 일을 하나씩 정리해서 알려 줘.", "화면에 보이는 창을 왼쪽으로 옮겨 줘.", "방금 연 문서를 저장하고 닫아 줘."]
    private var taken: [[Float]] = []
    private var enrollUntil = Date.distantPast
    private var enrollNote = ""
    var enrolling: Bool { enrollUntil > Date() }

    func enroll(_ on: Bool) {
        taken = []
        enrollNote = on && diarizer == nil ? "목소리 구분 모델이 아직 준비되지 않았습니다." : ""
        enrollUntil = on && diarizer != nil ? Date().addingTimeInterval(90) : .distantPast
    }

    /// 등록 중에 들은 말 하나. 끝났으면 true.
    func enroll(_ samples: [Float]) -> Bool {
        guard enrolling, let diarizer else { return false }
        let seconds = Double(samples.count) / 16000
        guard seconds >= 1.5, let print = try? diarizer.extractSpeakerEmbedding(from: samples), diarizer.validateEmbedding(print) else {
            enrollNote = "너무 짧게 들렸습니다. 문장을 끝까지 읽어 주세요."
            return false
        }
        if let first = taken.first, Self.distance(first, print) > 0.4 {
            enrollNote = "앞 문장과 다른 목소리로 들렸습니다. 같은 문장을 다시 읽어 주세요."
            return false
        }
        taken.append(print)
        enrollNote = ""
        enrollUntil = Date().addingTimeInterval(90)
        onLog("목소리 등록 \(taken.count)/\(Self.sentences.count)")
        guard taken.count >= Self.sentences.count else { return false }
        let owner = taken.enumerated().dropFirst().reduce(taken[0]) { Self.blend($0, $1.element, 1 / Float($1.offset + 1)) }
        state = State(mode: "locked", owner: owner, groups: [])
        sent = [:]
        passed = nil
        skipped = []
        taken = []
        enrollUntil = .distantPast
        glance = (.distantPast, .undecided)
        save()
        onLog("목소리 등록으로 주인 정함")
        return true
    }

    /// 글로 넣은 말처럼 목소리가 없는 말이다.
    func clear() { pending = nil; heardPrint = nil; heardIdle = false }

    /// 방금 가린 말을 이 번호로 비서에게 넘긴다.
    func mark(_ uid: Int, spoken: Bool = true) {
        if let i = pending { sent[uid] = i }
        pending = nil
        // 글로 넣은 말은 목소리가 없어 기준을 세우는 데 쓰지 않는다.
        if spoken { awaiting[uid] = (heardPrint, Date(), heardIdle, heardNamed) }
        heardPrint = nil
        heardIdle = false
        if awaiting.count > 40 { awaiting = awaiting.filter { $0.key > uid - 40 } }
        if sent.count > 40 { sent = sent.filter { $0.key > uid - 40 } }
    }

    /// 비서가 그 말을 자기에게 한 말로 받아들였는지 알려 왔다. 받아들였으면 그 목소리가 일을 시킨 것으로 센다.
    func verdict(_ uid: Int, heeded: Bool) {
        if let said = awaiting.removeValue(forKey: uid), heeded, state.mode == "learning" {
            if boss == nil {
                // 기준이 없을 때 처음 받아들여진 말의 목소리가 그 일을 시킨 목소리다.
                if let print = said.print {
                    boss = print
                    // 일을 시작한 말도 이름을 부른 말도 아니면 옆 사람 것일 수 있다. 이름을 부른 목소리가 나오면 그쪽으로 바꾼다.
                    bossSoft = !said.idle && !said.named
                    openStart = false
                    onLog("이 말의 목소리를 일을 시킨 목소리로 삼음")
                } else if said.idle {
                    openStart = true
                    onLog("짧은 말로 시작된 일이라 기준 목소리가 설 때까지 모두 받음")
                }
            } else if bossSoft, said.named, let print = said.print {
                boss = print
                bossSoft = false
                onLog("이름을 부른 목소리로 일을 시킨 목소리를 바꿈")
            }
        }
        guard let i = sent.removeValue(forKey: uid), heeded, state.mode == "learning", state.groups.indices.contains(i) else { return }
        state.groups[i].asked += 1
        onLog("목소리 \(i + 1)번이 시킨 일 \(state.groups[i].asked)번")
        let total = state.groups.reduce(0) { $0 + $1.asked }
        if total >= Self.need, let top = state.groups.max(by: { $0.asked < $1.asked }), Double(top.asked) >= Double(total) * 0.7 {
            state = State(mode: "locked", owner: top.center, groups: [])
            sent = [:]
            onDecided("지금까지 일을 가장 많이 시킨 목소리를 주인으로 정했습니다. 이제 이 목소리의 말만 듣겠습니다. 아니면 글로 \"목소리 다시 배워\"라고 입력해 주세요.")
        }
        save()
    }

    private var status: String {
        switch state.mode {
        case "locked": "주인 목소리가 정해져 있어 그 목소리의 말만 전한다. 멈추라는 말과 1초보다 짧은 말, 글로 입력한 말은 누구 것이든 전한다."
        case "off": "사용자가 꺼서 누구의 말이든 전한다." + (state.owner == nil ? "" : " 익혀 둔 주인 목소리는 남아 있다.")
        default: diarizer == nil ? "목소리 구분을 쓸 수 없어 누구의 말이든 전한다."
            : "주인 목소리를 익히는 중이다. 쉬고 있을 때는 누구의 말이든 전하고, 일하는 중에는 그 일을 시킨 목소리의 말과 '\(Prefs.callName)'(이)라고 부른 말, 멈추라는 말만 전한다. 글로 시킨 일은 처음에 그 이름으로 부른 목소리가 기준이 된다. 일을 시킨 말 \(state.groups.reduce(0) { $0 + $1.asked })번 / \(Self.need)번, 들은 목소리 \(state.groups.count)가지."
        }
    }

    /// 설정 창에서 넘긴 말 하나를 내 목소리라고 바로잡았다.
    func adopt(_ i: Int) {
        guard skipped.indices.contains(i) else { return }
        let p = skipped.remove(at: i)
        guard !p.print.isEmpty else { return }
        if let owner = state.owner { state.owner = Self.blend(owner, p.print, 0.4) }
        else if let boss { self.boss = Self.blend(boss, p.print, 0.4) } else { boss = p.print }
        if passed?.text == p.text { passed = nil }
        save()
    }

    /// 사용자가 목소리 가리기에 대해 한 말을 처리한다.
    func handle(_ args: [String: Any]) -> (text: String, failed: Bool) {
        switch args["action"] as? String ?? "status" {
        case "relearn":
            state = State()
            passed = nil
            skipped = []
            sent = [:]
        case "off":
            state.mode = "off"
        case "on":
            state.mode = state.owner == nil ? "learning" : "locked"
        case "mine":
            guard let p = passed else { return ("다른 목소리라고 넘긴 말이 없다. " + status, true) }
            if let owner = state.owner { state.owner = Self.blend(owner, p.print, 0.4) }
            else if let boss { self.boss = Self.blend(boss, p.print, 0.4) } else { boss = p.print }
            passed = nil
            save()
            return ("넘겼던 말: \"\(p.text)\". 그 목소리도 주인으로 듣도록 기준을 고쳤다. 그 말이 시키는 일이면 지금 한다. " + status, false)
        default: break
        }
        save()
        return (status, false)
    }
}
