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

    private nonisolated static let fileName = "voice.json"
    private static let file = URL(filePath: ProcessInfo.processInfo.environment["LIPSYNC_GUIDES"] ?? Brain.guides.path).appending(path: fileName)
    /// 그 폴더에 앞서 적어 둔 목소리 기록이 있는지. 점검이 앞 판의 기준이 남았음을 알릴 때 쓴다.
    nonisolated static func kept(in folder: URL) -> Bool {
        FileManager.default.fileExists(atPath: folder.appending(path: fileName).path)
    }
    private static func number(_ key: String, _ fallback: Double) -> Double { ProcessInfo.processInfo.environment[key].flatMap(Double.init) ?? fallback }
    /// 이만큼 일을 시킨 뒤에 주인을 정한다.
    private static let need = Int(number("LIPSYNC_VOICE_AFTER", 20))
    /// 주인이 정해진 뒤 들은 말을 두뇌로 넘길지 정하는 문. 덩어리 전체가 주인 목소리와 이보다 멀면 다른 사람으로 본다. 말이 끝나기 전 주인 목소리인지 미리 가릴 때도 이 값이다.
    /// 0.51: 한 날 한 자리의 사용자 녹음에서 0.45 로 버려지던 주인 지시 일부가 넘어가고, 주변 소리의 가장 가까운 값(0.54)보다 아래다.
    private static let gate = Float(number("LIPSYNC_VOICE_LIMIT", 0.51))
    /// 기준 목소리(일을 시킨 목소리, 승인 대답을 견주는 기준, 조각을 견주는 기준, 씨앗)와 같은 목소리로 보는 한계. 말로 하는 승인을 확인하는 안전 쪽 값이라 문과 따로 두고 바꾸지 않는다.
    private static let limit: Float = 0.45
    /// 이보다 짧은 말은 누구 목소리인지 가리기 어려워 그대로 받는다.
    private static let shortest = 1.0
    /// 한 덩어리를 조각으로 나눠 볼 때, 기준 목소리와 이보다 멀어야 다른 목소리라고 적는다. 한계와 이 값 사이는 모른다고 적는다.
    private static let apart = limit + 0.15
    /// 기준 목소리가 없을 때 조각끼리 견주는 값. 이보다 짧은 조각은 견주지 않고, 이보다 가까우면 같은 목소리, 이보다 멀면 다른 목소리로 본다.
    private static let pairShortest = number("LIPSYNC_VOICE_PAIR", 1.5)
    private static let pairSame: Float = 0.4
    private static let pairApart: Float = 0.7
    /// 덩어리 전체가 기준 목소리와 이보다 가까우면 한 사람의 말로 보고 조각을 따로 재지 않는다. 보통의 말이 늦어지지 않게 한다.
    private static let sure = Float(number("LIPSYNC_VOICE_SURE", 0.15))
    /// 한 덩어리에서 따로 재는 조각의 수. 넘으면 앞의 것들은 묶어서 한 번에 잰다.
    private static let most = 4

    private var state: State
    /// reading 이 거짓이면 voice.json 을 읽지 않고 빈 상태로 시작한다(점검 전용, 사용자의 목소리 설정에 닿지 않게).
    init(reading: Bool = true) {
        state = reading ? (try? JSONDecoder().decode(State.self, from: Data(contentsOf: Voice.file))) ?? State() : State()
    }
    private var diarizer: DiarizerManager?
    /// 방금 들은 말이 속한 목소리.
    private var pending: Int?
    /// 방금 들은 말의 목소리 특징.
    private var heardPrint: [Float]?
    /// 지금 하는 일을 시킨 목소리. 주인을 아직 익히는 중일 때, 일이 끝날 때까지만 기준으로 쓴다. 파일로 남기지 않는다.
    private var boss: [Float]?
    /// 비서에게 넘겼고 아직 비서에게 한 말인지 가려지지 않은 말들. 그 목소리 특징과 넘긴 때.
    private var awaiting: [Int: (print: [Float]?, at: Date, idle: Bool, named: Bool, short: [Float]?, voices: [(print: [Float], seconds: Double)], aside: Aside?)] = [:]
    /// 기준 목소리가 일을 시작한 말이나 이름을 부른 말에서 온 것이 아니다. 이름을 부른 말이 받아들여지면 그 목소리로 바꾼다.
    private var bossSoft = false
    private var heardNamed = false
    /// 목소리를 가릴 수 없는 짧은 말로 시작된 일이다. 기준이 설 때까지는 모두 받고, 처음 받아들여진 긴 말의 목소리를 기준으로 삼는다.
    private var openStart = false
    /// 방금 들은 말이 목소리를 가릴 수 없게 짧았을 때, 앞뒤 조용한 부분을 뺀 그 말소리. 그 말로 일이 시작되면 씨앗을 뽑는 데 쓴다.
    private var heardShort: [Float]?
    /// 방금 들은 말이 기준 없이 섞인 덩어리였을 때, 그 안의 목소리마다(첫째, 둘째 차례로) 가장 긴 조각의 특징과 그 길이.
    private var heardVoices: [(print: [Float], seconds: Double)] = []
    /// 섞였다고 서지 않은 덩어리에 낀 짧은 조각들. long 은 긴 조각들의 특징, lead 는 첫째 목소리 조각 가운데 가장 긴 것, short 는 마지막 긴 조각보다 뒤의 짧은 조각들의 말소리.
    private typealias Aside = (long: [[Float]], lead: (print: [Float], seconds: Double), short: [[Float]])
    /// 방금 들은 말에 짧은 조각이 끼어 있었으면 그 조각들. 쉬는 중의 말에서만 있다.
    private var heardAside: Aside?
    /// 점검 손잡이(checkHeard)만 세운다. 모델 없이 승인 확인 자리를 돌게 한다. 제품 길에서는 늘 거짓이다.
    private var pretendModel = false
    /// 방금 verdict 가 짧은 조각을 재느라 특징을 뽑은 횟수와 든 시간(점검용).
    private(set) var verdictTally: (parts: Int, ms: Double) = (0, 0)
    /// 짧은 말로 시작된 일에서, 일을 시작한 목소리의 약한 특징과 그것에 쓰는 한계. 긴 말은 씨앗과 가까울 때만 기준이 된다. 파일로 남기지 않는다.
    private var seeds: [(print: [Float], limit: Float)] = []
    /// 짧은 말에서 뽑은 특징은 약해서 한계를 넓게 둔다. 이보다 짧은 말소리는 다른 사람과 갈리지 않아 씨앗으로 쓰지 않는다.
    private static let seedLimit: Float = 0.6
    private static let seedShortest = 0.5
    /// 조각이 이보다 길어야 그 특징을 바로 기준으로 삼을 만큼 믿는다.
    private static let pairStrong = 1.5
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

    // 거리로 가르는 판정. 자리마다 따로 두어 점검(--self-check)이 거리 값만으로 각 자리의 한계를 본다.
    /// 주인이 정해진 뒤 문: 이 말을 받는지.
    static func ownerTakes(_ d: Float) -> Bool { d < gate }
    /// 확실히 그 목소리인 긴 말이라 기준을 조금 옮기는지(주인 기준과 일을 시킨 목소리 기준 둘 다).
    static func follows(_ d: Float, seconds: Double) -> Bool { d < 0.25 && seconds >= 2 }
    /// 익히는 중 일하는 동안: 일을 시킨 목소리의 말인지.
    static func bossTakes(_ d: Float) -> Bool { d < limit }
    /// 말이 끝나기 전 미리 가리기. 기준이 주인이면(locked) 문과 같은 한계, 일을 시킨 목소리면 그 한계다.
    static func glanceWho(_ d: Float, locked: Bool) -> Who { (locked ? ownerTakes(d) : bossTakes(d)) ? .owner : .other }
    /// 승인 대답의 목소리가 기준으로 확인되는지.
    static func speaker(_ d: Float, mixed: Bool, unconfirmed: Bool) -> Speaker {
        guard d < limit else { return .other }
        return mixed || unconfirmed ? .unsure : .known
    }
    /// 승인 대답의 목소리 판정. 기준 특징과 들은 특징을 받는다(lastSpeaker 가 모델과 기준을 확인한 뒤 부름).
    static func heardSpeaker(base: [Float], print: [Float], mixed: Bool, unconfirmed: Bool) -> Speaker { speaker(distance(base, print), mixed: mixed, unconfirmed: unconfirmed) }
    /// 주인이 정해진 뒤 문의 판정. 주인 특징과 들은 특징을 받아 거리, 받는지, 기준을 옮기는지를 낸다.
    static func ownerVerdict(owner: [Float], print: [Float], seconds: Double) -> (d: Float, take: Bool, follow: Bool) {
        let d = distance(owner, print)
        return (d, ownerTakes(d), ownerTakes(d) && follows(d, seconds: seconds))
    }
    /// 승인을 기다리는 중 조각 하나를 기준 목소리로 재지 못했는지.
    static func doubts(_ d: Float, seconds: Double) -> Bool { d >= limit || (seconds >= 6 && d >= 0.25) }
    /// 한 덩어리 안 조각 하나가 기준 목소리와 이만큼 떨어졌을 때의 이름표. bundled 는 여러 마디를 묶어 잰 조각이다.
    static func pieceKind(_ d: Float, seconds: Double, bundled: Bool) -> Part.Kind {
        // 묶은 조각은 기준 목소리가 앞에 있으면 섞였어도 기준과 가깝게 나온다. 기준이라고는 적지 않는다.
        if bundled { return d >= apart ? .other : .bundled }
        // 긴 조각이 기준과 어중간하게 가까우면 그 안에 다른 목소리가 섞였을 수 있다. 한 사람의 긴 말은 훨씬 가깝게 나온다.
        if seconds >= 6, d >= 0.25, d < limit { return .unsure }
        return d < limit ? .mine : d >= apart ? .other : .unsure
    }
    /// 섞인 덩어리로 시작된 일에서 그 안의 목소리 하나를 씨앗으로 둘 때의 한계. 긴 조각은 기준이 선 뒤와 같은 한계다.
    static func seedLimit(seconds: Double) -> Float { seconds >= pairStrong ? limit : seedLimit }
    private static func blend(_ a: [Float], _ b: [Float], _ share: Float) -> [Float] {
        let mixed = zip(a, b).map { $0 * (1 - share) + $1 * share }
        let size = mixed.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return size > 0 ? mixed.map { $0 / size } : a
    }

    /// 하던 일이 끝났다. 그 일을 시킨 목소리는 잊는다. 멈춘 일의 기준 표에 든 그 목소리는 남긴다.
    func taskEnded() {
        if boss != nil { onLog("일이 끝나 일을 시킨 목소리를 잊음") }
        boss = nil
        bossBase = nil
        openStart = false
        bossSoft = false
        seeds = []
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
        guard Self.bossTakes(d) else { return false }
        if Self.follows(d, seconds: seconds) { self.boss = Self.blend(boss, print, 0.1) }
        return true
    }

    // MARK: - 멈춘 일의 기준 목소리

    /// 일의 기준 목소리(주인, 또는 일을 시킨 목소리)에 번호를 붙여 든다. 일이 끝나 boss 를 잊어도 남겨, 멈춘 뒤 들린 말이 그 목소리인지 잴 수 있게 한다.
    /// 두뇌가 멈춘 일에 그 번호를 묶는다. 파일로 남기지 않는다(앱을 다시 켜면 빈다).
    private struct Base { var print: [Float]; var owner: Bool; var at: Date }
    private var bases: [Int: Base] = [:]
    private var lastBase = 0
    private var ownerBase: Int?
    private var bossBase: Int?
    /// 표에 두는 기준의 수와 시간. 두뇌가 멈춘 일을 목록에 두는 2시간과 맞춘다.
    private static let baseMost = 8
    private static let baseKeep: TimeInterval = 2 * 60 * 60

    private func pruneBases() {
        bases = bases.filter { Date().timeIntervalSince($0.value.at) < Self.baseKeep }
        while bases.count > Self.baseMost, let oldest = bases.min(by: { $0.value.at < $1.value.at })?.key { bases[oldest] = nil }
        if let k = ownerBase, bases[k] == nil { ownerBase = nil }
        if let k = bossBase, bases[k] == nil { bossBase = nil }
    }

    /// 지금 일의 기준 번호. 주인이 정해졌으면 주인, 익히는 중이면 일을 시킨 목소리(이름을 부른 말로 선 기준은 치지 않음). 없으면 nil.
    /// 부를 때마다 그 번호의 특징과 때를 지금 것으로 고친다(따라가기로 고쳐진 기준을 쓰고, 2시간은 마지막으로 쓴 때부터 센다).
    func taskBase() -> Int? {
        pruneBases()
        if state.mode == "locked", let owner = state.owner {
            if ownerBase == nil { lastBase += 1; ownerBase = lastBase }
            bases[ownerBase!] = Base(print: owner, owner: true, at: Date())
            return ownerBase
        }
        if state.mode == "learning", let boss, !bossSoft {
            if bossBase == nil { lastBase += 1; bossBase = lastBase }
            bases[bossBase!] = Base(print: boss, owner: false, at: Date())
            return bossBase
        }
        return nil
    }

    /// 방금 accepts 가 본 말을 표의 기준마다 견준다. 읽기만 하고 아무것도 바꾸지 않는다. 표가 비었으면 빈 표(두뇌가 묶음을 푼다).
    func stopFacts() -> [Int: Speaker] {
        pruneBases()
        let usable = state.mode != "off" && (diarizer != nil || pretendModel)
        return bases.mapValues { Self.stopFact(base: $0.print, owner: $0.owner, print: usable ? heardPrint : nil, mixed: heardMixed) }
    }

    /// 목소리를 잴 수 없는 마이크 말(소리 없이 넣은 말 등). 표의 기준마다 unsure.
    func unsureFacts() -> [Int: Speaker] {
        pruneBases()
        return bases.mapValues { _ in .unsure }
    }

    /// 멈춘 일의 기준 하나와 들은 말의 특징을 견준다. 한계는 그 기준이 일하는 중에 쓰던 것: 주인은 문의 한계, 일을 시킨 목소리는 fromBoss 의 한계.
    /// 특징이 없거나(짧음, 꺼짐, 모델 없음) 한 덩어리 안에서 목소리가 바뀌었으면 가릴 수 없음.
    static func stopFact(base: [Float], owner: Bool, print: [Float]?, mixed: Bool) -> Speaker {
        guard let print, !mixed else { return .unsure }
        let d = distance(base, print)
        return (owner ? ownerTakes(d) : bossTakes(d)) ? .known : .other
    }

    /// 두뇌로 가는 말에 실을 목소리 사실. 마이크 말은 기준마다의 값(표가 비었어도 빈 표), 손으로 넣은 말(글 칸, 화면 단추)은 "typed".
    static func heardField(spoken: Bool, facts: [Int: Speaker]) -> Any {
        spoken ? Dictionary(uniqueKeysWithValues: facts.map { (String($0.key), $0.value == .known ? "known" : $0.value == .other ? "other" : "unsure") }) : "typed"
    }

    /// 기준이 틀렸다고 사용자가 했거나(다시 배우기) 목소리 구분을 껐다. 앞 기준으로 막지 않게 표를 비운다.
    private func dropBases() {
        bases = [:]
        ownerBase = nil
        bossBase = nil
    }

    // MARK: - 한 덩어리 안의 목소리 바뀜

    /// 방금 accepts 가 본 덩어리 안에서 목소리가 바뀐 것이 분명했는지. accepts 를 부른 그 흐름 안에서만 그 말의 것이다.
    private(set) var heardMixed = false
    /// 그 덩어리의 어느 부분이 누구 목소리인지 적은 한 줄. 섞였을 때만 있다.
    private(set) var heardNote: String?
    /// 승인을 기다리는 중에 들린 여러 조각의 말에서, 기준 목소리로 재지 못한 조각(짧아서 모름, 특징을 못 뽑음, 기준과 멂)이 있었는지.
    /// 그 조각이 승인 대답이면 누구 것인지 알 수 없다. accepts 를 부른 그 흐름 안에서만 그 말의 것이다.
    private(set) var heardUnconfirmed = false
    /// 조각 하나를 본 결과. seconds 는 앞뒤 조용한 부분을 뺀 길이, distance 는 견준 목소리와의 거리다.
    struct Part {
        /// mine: 기준 목소리. other: 기준이 아닌 목소리. voice: 기준이 없을 때 몇째 목소리인지.
        /// tooShort: 짧아서 모름. unsure: 가리지 못함. bundled: 여러 마디를 묶어 재서 가리지 못함.
        enum Kind: Equatable { case mine, other, voice(Int), tooShort, unsure, bundled }
        var text: String
        var seconds: Double
        var kind: Kind
        var distance: Float?
        /// 그 조각의 이름표를 사람이 읽는 말로. 기준이 무엇이었는지에 따라 말이 달라진다.
        var label = ""
    }
    /// 조각마다 본 것. 조각을 견줘 봤으면 섞이지 않았어도 채운다.
    private(set) var heardParts: [Part] = []
    /// 방금 accepts 의 셈(점검용). 통짜 벡터와 기준의 거리, 특징을 뽑은 횟수, 조각을 보는 데 든 시간.
    /// ask 는 승인을 기다리는 중에 조각을 기준과 견주는 데 든 시간이다.
    private(set) var heardTally: (whole: Float?, wholes: Int, parts: Int, ms: Double, ask: Double) = (nil, 0, 0, 0, 0)

    /// 앞뒤의 조용한 부분을 뺀 소리. 침묵이 섞이면 목소리 특징이 흐려진다. 가운데의 쉼은 그대로 둔다.
    static func voiced(_ samples: ArraySlice<Float>) -> [Float] {
        let (levels, floor) = loudness(samples)
        guard let first = levels.firstIndex(where: { $0 >= floor }), let last = levels.lastIndex(where: { $0 >= floor }) else { return [] }
        return Array(samples[(samples.startIndex + first * frame)..<min(samples.startIndex + (last + 1) * frame, samples.endIndex)])
    }

    /// 가운데 쉼까지 빼고 말소리 틀만 이은 소리. 짧은 소리는 가운데 쉼이 차지하는 몫이 커서 특징이 더 흐려진다.
    static func spoken(_ samples: [Float]) -> [Float] {
        let (levels, floor) = loudness(samples[...])
        return levels.indices.filter { levels[$0] >= floor }.flatMap { samples[($0 * frame)..<min(($0 + 1) * frame, samples.count)] }
    }

    private static let frame = 320
    /// 20ms 틀마다의 소리 크기와 목소리로 보는 바닥값.
    private static func loudness(_ samples: ArraySlice<Float>) -> (levels: [Float], floor: Float) {
        let levels = stride(from: samples.startIndex, to: samples.endIndex, by: frame).map { i -> Float in
            let part = samples[i..<min(i + frame, samples.endIndex)]
            return (part.reduce(0) { $0 + $1 * $1 } / Float(part.count)).squareRoot()
        }
        // 마이크 쪽에서 목소리로 보는 바닥값과, 이 조각에서 가장 큰 소리의 15% 가운데 큰 쪽.
        return (levels, max(0.004, (levels.max() ?? 0) * 0.15))
    }

    /// 조각마다 목소리를 견줘, 한 덩어리 안에서 목소리가 분명히 바뀌었으면 사실을 남기고 true 를 돌려준다.
    /// true 면 그 덩어리는 넘긴다. false 면 아무것도 바꾸지 않았으니 통짜 벡터로 하던 대로 한다.
    private func mixed(_ samples: [Float], pieces: [Ears.Piece], whole: [Float]?, working: Bool, with diarizer: DiarizerManager) -> Bool {
        let locked = state.mode == "locked" && state.owner != nil
        // 익히는 중에 일하고 있는데 기준도 없고 가리는 중도 아니면 이름을 부른 말만 받는다. 조각을 볼 일이 없다.
        if !locked, working, boss == nil, !deciding, !openStart { return false }
        let began = Date()
        defer { heardTally.ms = Date().timeIntervalSince(began) * 1000 }
        let base = locked ? state.owner : working ? boss : nil
        if let base, let whole {
            let d = Self.distance(base, whole)
            heardTally.whole = d
            // 특징은 소리의 앞 10초에서만 나온다. 그보다 긴 덩어리는 뒤에 다른 목소리가 붙어도 거리에 드러나지 않으니 건너뛰지 않는다.
            if d < Self.sure, samples.count <= 160000 {
                onLog(String(format: "덩어리 전체가 기준 목소리와 가까워(%.2f) 조각을 따로 재지 않음", d))
                return false
            }
        }
        // 기준이 있으면 그 기준과, 없으면 조각끼리 견준다. 조각끼리는 더 길어야 믿을 수 있다.
        let least = base == nil ? Self.pairShortest : Self.shortest
        var clips = pieces.map { Self.voiced(samples[max(0, $0.from)..<min($0.to, samples.count)]) }
        var parts = zip(pieces, clips).map { Part(text: $0.text, seconds: Double($1.count) / 16000, kind: .tooShort) }
        // 잴 조각이 많으면 뒤의 것들만 따로 재고 앞의 것들은 한데 묶는다. 묶은 것은 그 안에서 목소리가 바뀌었을 수 있다.
        let long = parts.indices.filter { parts[$0].seconds >= least }
        if long.count > Self.most {
            let keep = long[long.count - (Self.most - 1)]
            let sound = Self.voiced(samples[max(0, pieces[0].from)..<min(pieces[keep - 1].to, samples.count)])
            parts = [Part(text: parts[..<keep].map(\.text).joined(), seconds: Double(sound.count) / 16000, kind: .bundled)] + parts[keep...]
            clips = [sound] + clips[keep...]
        }
        func extract(_ i: Int) -> [Float]? {
            heardTally.parts += 1
            return (try? diarizer.extractSpeakerEmbedding(from: clips[i])).flatMap { diarizer.validateEmbedding($0) ? $0 : nil }
        }
        var prints: [[Float]?] = parts.map { _ in nil }
        if let base {
            for i in parts.indices where parts[i].seconds >= Self.shortest {
                prints[i] = extract(i)
                guard let p = prints[i] else { parts[i].kind = parts[i].kind == .bundled ? .bundled : .unsure; continue }
                let d = Self.distance(base, p)
                parts[i].distance = d
                parts[i].kind = Self.pieceKind(d, seconds: parts[i].seconds, bundled: parts[i].kind == .bundled)
            }
        } else {
            // 차례대로 묶는다. 각 목소리는 그 목소리로 처음 들린 조각이 대표다.
            var voices: [[Float]] = []
            for i in parts.indices where parts[i].seconds >= least && parts[i].kind != .bundled {
                prints[i] = extract(i)
                guard let p = prints[i] else { parts[i].kind = .unsure; continue }
                let near = voices.indices.map { ($0, Self.distance(voices[$0], p)) }.min { $0.1 < $1.1 }
                parts[i].distance = near?.1
                if let (v, d) = near, d < Self.pairSame { parts[i].kind = .voice(v + 1) }
                else if near == nil || near!.1 >= Self.pairApart {
                    voices.append(p)
                    parts[i].kind = .voice(voices.count)
                } else { parts[i].kind = .unsure }
            }
        }
        for i in parts.indices { parts[i].label = Self.label(parts[i].kind, locked: locked) }
        heardParts = parts
        onLog("조각 \(parts.count)개: " + parts.map { p in
            p.label + (p.distance.map { String(format: " %.2f", $0) } ?? "") + String(format: " (%.1f초)", p.seconds)
        }.joined(separator: " / "))
        let kinds = parts.map(\.kind)
        if base != nil {
            guard kinds.contains(.mine), kinds.contains(.other) else { return false }
        } else if !kinds.contains(.voice(2)) {
            // 섞였다고 할 수는 없어도, 일을 시작하는 말에 낀 짧은 조각은 다른 사람의 것일 수 있다.
            // 여기서는 재지 않고 들고만 간다. 이 말이 받아들여져 기준이 되려 할 때 verdict 가 잰다.
            if !working, state.mode == "learning" {
                // 말소리가 0.5초 못 되는 조각은 잴 수 없어 없는 것으로 친다. 긴 조각이 없으면 견줄 데가 없어 하던 대로 한다.
                let long = parts.indices.compactMap { prints[$0] }
                let lead = parts.indices.filter { parts[$0].kind == .voice(1) && prints[$0] != nil }.max { parts[$0].seconds < parts[$1].seconds }
                // 비서에게 한 말은 덩어리 끝에 오고 옆 소리는 앞에 붙는다. 마지막 긴 조각보다 뒤의 짧은 조각만 덩어리 전체의 목소리를 의심할 증거로 본다.
                // 긴 조각 앞이나 사이의 짧은 조각이 달라도, 끝에서 길게 말한 사람이 덩어리의 대부분이라 하던 대로 둔다.
                let last = parts.indices.last { prints[$0] != nil } ?? parts.count
                let short = parts.indices.filter { $0 > last && parts[$0].kind == .tooShort && parts[$0].seconds >= Self.seedShortest }.suffix(Self.most)
                if let lead, let p = prints[lead], !short.isEmpty {
                    heardAside = (long, (p, parts[lead].seconds), short.map { clips[$0] })
                }
            }
            return false
        }
        heardMixed = true
        heardNote = Self.note(parts, known: base != nil, locked: locked)
        // 누가 사용자인지 모르는 채로 섞였으면 어느 조각도 기준으로 삼지 않는다. 무리에도 넣지 않는다.
        guard let base else {
            onLog("한 덩어리에 목소리가 섞여 있어 이 말로는 목소리를 익히지 않음")
            // 이 말로 일이 시작되면 이 목소리들 가운데 하나가 일을 시킨 목소리다. 목소리마다 가장 긴 조각의 특징을 들고 있는다.
            var n = 1
            while let i = parts.indices.filter({ parts[$0].kind == .voice(n) && prints[$0] != nil }).max(by: { parts[$0].seconds < parts[$1].seconds }), let p = prints[i] {
                heardVoices.append((p, parts[i].seconds))
                n += 1
            }
            return true
        }
        // 덩어리 전체가 아니라 기준 목소리인 조각 가운데 기준과 가장 가까운 것을 이 말의 목소리로 삼는다. 2초가 넘는 조각이 있으면 그 가운데서 고른다.
        let mine = parts.indices.filter { parts[$0].kind == .mine && prints[$0] != nil }
        let lasting = mine.filter { parts[$0].seconds >= 2 }
        let best = (lasting.isEmpty ? mine : lasting)
            .min { (parts[$0].distance ?? 9, -parts[$0].seconds) < (parts[$1].distance ?? 9, -parts[$1].seconds) }
        guard let best, let print = prints[best], let d = parts[best].distance else { return true }
        let seconds = parts[best].seconds
        heardPrint = print
        if locked {
            onLog(String(format: "한 덩어리에 다른 목소리가 섞여 있음. 주인 목소리인 조각의 거리 %.2f (%.1f초)", d, seconds))
            if d < 0.25, seconds >= 2 {
                state.owner = Self.blend(base, print, 0.05)
                save()
            }
            return true
        }
        // 익히는 중: 통짜 벡터로 하던 무리 짓기를 그 조각의 목소리로 한다.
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
        onLog(String(format: "한 덩어리에 다른 목소리가 섞여 있음. 일을 시킨 목소리인 조각의 거리 %.2f (%.1f초)", d, seconds))
        if d < 0.25, seconds >= 2 { boss = Self.blend(base, print, 0.1) }
        return true
    }

    private static func label(_ kind: Part.Kind, locked: Bool) -> String {
        switch kind {
        case .mine: locked ? "주인 목소리" : "지금 하는 일을 시킨 목소리"
        case .other: locked ? "주인이 아닌 다른 목소리" : "그 목소리가 아닌 다른 목소리"
        case .voice(let n): (["첫째", "둘째", "셋째", "넷째"].indices.contains(n - 1) ? ["첫째", "둘째", "셋째", "넷째"][n - 1] : "\(n)번째") + " 목소리"
        case .tooShort: "짧아서 누구 목소리인지 모름"
        case .unsure: "누구 목소리인지 가리지 못함"
        case .bundled: "여러 마디를 묶어 재서 가리지 못함"
        }
    }

    /// 두뇌에 넘길 한 줄. 글은 자르지 않고, 어느 부분이 누구 목소리로 들렸는지만 적는다.
    private static func note(_ parts: [Part], known: Bool, locked: Bool) -> String {
        // 이웃한 같은 이름표는 하나로 합쳐 적는다.
        var runs: [Part] = []
        for p in parts {
            if let last = runs.last, last.kind == p.kind {
                runs[runs.count - 1].text += p.text
                runs[runs.count - 1].seconds += p.seconds
            } else { runs.append(p) }
        }
        let told = runs.map { String(format: "\"%@\" %.1f초: %@", $0.text.trimmingCharacters(in: .whitespacesAndNewlines), $0.seconds, $0.label) }
        // 두뇌는 받은 말들을 " / "로 이어 둔다. 그 표시와 헷갈리지 않게 쉼표로 잇는다.
        return "(이 말은 한 덩어리로 들렸지만 소리로 재 보니 중간에 목소리가 바뀌었다. " + told.joined(separator: ", ")
            // 기준이 무엇이었는지에 따라, 다른 목소리라는 말을 얼마나 믿을 수 있는지를 함께 적는다.
            + (!known ? ". 어느 쪽이 사용자인지는 소리로는 알 수 없다."
                : locked ? ". 주인 목소리가 정해져 있어, 주인이 아닌 다른 목소리의 부분은 사용자의 말이 아니다."
                : ". 지금 하는 일을 시킨 목소리가 아닌 부분은 그 일을 시킨 사람의 말이 아닐 수 있다.") + ")"
    }

    /// 이 말을 비서에게 넘겨도 되는지. working: 비서가 일을 하고 있는 중인지. asking: 앱이 승인을 묻고 대답을 기다리는 중인지.
    func accepts(_ samples: [Float], text: String, working: Bool = false, pieces: [Ears.Piece] = [], asking: Bool = false) -> Bool {
        pending = nil
        heardPrint = nil
        heardShort = nil
        heardVoices = []
        heardAside = nil
        heardMixed = false
        heardNote = nil
        heardParts = []
        heardTally = (nil, 0, 0, 0, 0)
        heardUnconfirmed = false
        heardIdle = !working
        heardNamed = Phrases.callsMe(text, name: Prefs.callName)
        let seconds = Double(samples.count) / 16000
        // 멈추라는 말은 누구 목소리든 받는다. 멈추는 것은 틀려도 안전한 쪽이다.
        guard state.mode != "off", let diarizer, !Phrases.isStop(text) else { return true }
        // 승인 대답은 덩어리의 어느 조각에 있을지 모른다. 아래의 길이 끝난 뒤, 조각마다 기준 목소리인지 따로 확인한다. 다른 때의 길은 그대로다.
        defer { if asking { confirm(samples, pieces: pieces, with: diarizer) } }
        let made = seconds >= Self.shortest ? (try? diarizer.extractSpeakerEmbedding(from: samples)).flatMap { diarizer.validateEmbedding($0) ? $0 : nil } : nil
        if seconds >= Self.shortest { heardTally.wholes = 1 }
        // 쉬는 중에 들린 짧은 말은 일을 시작하는 말일 수 있다. 특징은 여기서 뽑지 않고 말소리만 들고 있는다.
        else if state.mode == "learning", !working, Ears.pieceMode != "off" { heardShort = Self.voiced(samples[...]) }
        // 조각이 여럿이면 한 덩어리 안에서 목소리가 바뀌었는지 본다. 분명히 섞였을 때만 여기서 끝내고, 아니면 아래의 길을 그대로 탄다.
        if made != nil, pieces.count > 1, mixed(samples, pieces: pieces, whole: made, working: working, with: diarizer) { return true }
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
            let v = Self.ownerVerdict(owner: owner, print: print, seconds: seconds)
            onLog(String(format: "목소리 거리 %.2f (%.1f초)", v.d, seconds))
            guard v.take else {
                passed = (text, print)
                skipped = Array((skipped + [(text, print)]).suffix(5))
                return false
            }
            // 확실히 주인인 말로 기준을 조금씩 따라가게 한다.
            if v.follow {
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
            who = Self.glanceWho(Self.distance(owner, print), locked: state.mode == "locked")
        }
        glance = (Date(), who)
        return who
    }

    /// 방금 들은 말의 목소리가 기준 목소리로 확인됐는지. known: 기준과 가깝다. other: 기준과 멀다. unsure: 가릴 수 없다.
    enum Speaker { case known, other, unsure }

    /// 승인 대답의 목소리를 견주는 기준. 주인이 정해졌으면 주인 목소리, 익히는 중이면 지금 일을 시킨 목소리다. 일을 시작한 말이나 이름을 부른 말에서 오지 않은 기준은 치지 않는다.
    private var answerBase: [Float]? { state.mode == "locked" ? state.owner : (bossSoft ? nil : boss) }

    /// 방금 accepts 가 본 말(그 뒤 clear 나 mark 가 불리기 전)의 목소리를 기준과 견준다. 읽기만 하고 아무것도 바꾸지 않는다.
    /// 짧아서 특징이 없거나, 기준이 없거나, 꺼 두었거나, 모델이 없으면 unsure 다.
    /// 기준과 가깝게 나왔어도, 한 덩어리 안에서 목소리가 바뀌었거나 승인을 기다리는 중에 들린 말의 조각 가운데 기준 목소리로 재지 못한 것이 있으면 unsure 다.
    /// 그때 heardPrint 는 기준 목소리 조각이나 덩어리 전체의 특징이라, 그것만 견주면 옆 사람의 대답이 붙은 말도 기준과 가깝게 나온다. 기준과 멀게 나온 말은 그대로 other 다.
    /// pieces 가 거짓이면 조각 확인(heardUnconfirmed)을 보지 않는다. 점검이 이 확인 전의 답과 견주는 데만 쓴다.
    func lastSpeaker(pieces: Bool = true) -> Speaker {
        guard state.mode != "off", diarizer != nil || pretendModel, let print = heardPrint, let base = answerBase else { return .unsure }
        return Self.heardSpeaker(base: base, print: print, mixed: heardMixed, unconfirmed: pieces && heardUnconfirmed)
    }

    /// 승인을 기다리는 중에 들린 여러 조각의 말을 조각마다 기준 목소리와 견준다. 하나라도 기준 목소리로 재지 못하면 heardUnconfirmed 를 세운다.
    /// 덩어리 전체가 기준과 가까워도 잰다. 끝에 붙은 옆 사람의 짧은 대답은 전체 거리에 드러나지 않는다. 짧은 조각은 특징을 뽑지 않고 바로 모름으로 친다.
    /// 아무것도 바꾸지 않는다(무리, 주인 목소리, 일을 시킨 목소리, heardPrint 그대로). lastSpeaker 가 known 일 수 없는 말(섞였다고 섰음, 기준이 없음, 덩어리가 기준과 멂)은 재지 않는다.
    private func confirm(_ samples: [Float], pieces: [Ears.Piece], with diarizer: DiarizerManager) {
        guard pieces.count > 1, let base = Self.confirmable(base: answerBase, print: heardPrint, mixed: heardMixed) else { return }
        let began = Date()
        defer { heardTally.ask = Date().timeIntervalSince(began) * 1000 }
        let clips = pieces.map { Self.voiced(samples[max(0, $0.from)..<min(max(0, $0.to), samples.count)]) }
        let r = Self.measure(base: base, lengths: clips.map { Double($0.count) / 16000 }) { i in (try? diarizer.extractSpeakerEmbedding(from: clips[i])).flatMap { diarizer.validateEmbedding($0) ? $0 : nil } }
        if r.doubted { heardUnconfirmed = true }
        onLog("승인을 기다리는 중의 조각 \(pieces.count)개: " + r.told.joined(separator: " / ") + (r.doubted ? ". 승인 대답이 누구 것인지 알 수 없음" : ""))
    }

    /// confirm 이 조각을 잴 말이면 그 기준. 섞였다고 서지 않았고, 기준이 있고, 덩어리 전체가 기준으로 확인되는 말이다. 특징만 받는다.
    static func confirmable(base: [Float]?, print: [Float]?, mixed: Bool) -> [Float]? {
        guard !mixed, let print, let base, speaker(distance(base, print), mixed: false, unconfirmed: false) == .known else { return nil }
        return base
    }

    /// confirm 의 잼. 조각마다의 말소리 길이(초)와 그 조각의 특징을 뽑는 함수를 받아, 기준 목소리로 재지 못한 조각이 있었는지와 기록 글을 돌려준다.
    static func measure(base: [Float], lengths: [Double], print extract: (Int) -> [Float]?) -> (doubted: Bool, told: [String]) {
        var doubted = false, told: [String] = []
        func doubt(_ i: Int, _ why: String) {
            doubted = true
            told.append(String(format: "%@ (%.1f초)", why, lengths[i]))
        }
        // 짧은 조각이 있으면 특징을 뽑을 것도 없이 모름이다.
        for i in lengths.indices where lengths[i] < shortest { doubt(i, "짧아서 누구 목소리인지 모름") }
        if !doubted {
            for i in lengths.indices {
                let seconds = lengths[i]
                guard let p = extract(i) else { doubt(i, "누구 목소리인지 가리지 못함"); break }
                let d = distance(base, p)
                // 한 사람의 긴 말은 기준과 훨씬 가깝게 나온다. 긴 조각이 어중간하게 가까우면 그 안에 다른 목소리가 섞였을 수 있다.
                if doubts(d, seconds: seconds) { doubt(i, String(format: "기준 목소리로 재지 못함 %.2f", d)); break }
                told.append(String(format: "기준 목소리 %.2f (%.1f초)", d, seconds))
            }
        }
        return (doubted, told)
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
        ownerBase = nil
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
    func clear() { pending = nil; heardPrint = nil; heardIdle = false; heardShort = nil; heardVoices = []; heardAside = nil; heardUnconfirmed = false }

    /// 방금 가린 말을 이 번호로 비서에게 넘긴다.
    func mark(_ uid: Int, spoken: Bool = true) {
        if let i = pending { sent[uid] = i }
        pending = nil
        // 글로 넣은 말은 목소리가 없어 기준을 세우는 데 쓰지 않는다.
        if spoken { awaiting[uid] = (heardPrint, Date(), heardIdle, heardNamed, heardShort, heardVoices, heardAside) }
        heardPrint = nil
        heardShort = nil
        heardVoices = []
        heardAside = nil
        heardIdle = false
        if awaiting.count > 40 { awaiting = awaiting.filter { $0.key > uid - 40 } }
        if sent.count > 40 { sent = sent.filter { $0.key > uid - 40 } }
    }

    /// 비서가 그 말을 자기에게 한 말로 받아들였는지 알려 왔다. 받아들였으면 그 목소리가 일을 시킨 것으로 센다.
    /// picked: 목소리가 섞인 말에서 두뇌가 지시였다고 본 목소리의 차례(첫째가 1). 모르면 nil.
    func verdict(_ uid: Int, heeded: Bool, picked: Int? = nil) {
        verdictTally = (0, 0)
        if var said = awaiting.removeValue(forKey: uid), heeded, state.mode == "learning" {
            // 두뇌가 지목한 목소리가 있어도 바로 기준으로 삼지 않는다. 지목이 틀릴 수 있어서, 씨앗을 그 목소리 하나로 좁히기만 한다.
            // 기준은 그 뒤 씨앗과 가까운 긴 말이 받아들여질 때 서고, 그때까지는 모든 말을 받으므로 지목이 틀려도 사용자의 말이 버려지지 않는다. 다만 틀리게 지목된 쪽의 긴 말이 받아들여지면 그쪽이 기준이 된다.
            if boss == nil, said.print == nil, said.idle, let picked, said.voices.indices.contains(picked - 1) {
                said.voices = [said.voices[picked - 1]]
                onLog("두뇌의 지목으로 기준 후보를 \(picked)번째 목소리로 좁힘")
            }
            // 짧은 조각이 낀 덩어리로 일이 시작되면, 그 조각이 긴 조각과 같은 사람인지 지금 잰다. 짧은 조각의 특징은 약해서 넉넉한 한계로 본다.
            // 다르다고 잰 조각이 있으면 덩어리 전체의 목소리를 기준으로 삼지 않고, 긴 조각과 다르다고 잰 조각의 목소리를 씨앗으로 두고 모두 받는다.
            // 섞인 덩어리에만 쓰는 지목이 닿지 않게 지목 뒤에 둔다.
            var unsure = false
            if boss == nil, said.idle, said.print != nil, let aside = said.aside, let diarizer {
                let began = Date()
                var weak: [(print: [Float], seconds: Double)] = []
                var seen: [String] = []
                for clip in aside.short {
                    // 조각 경계에 따라 가운데 쉼이 들어와 같은 사람도 멀게 나온다. 쉼을 빼고 재고, 그러고도 말소리가 모자라면 잴 수 없어 없는 것으로 친다.
                    let sound = Self.spoken(clip)
                    let seconds = Double(sound.count) / 16000
                    guard seconds >= Self.seedShortest else {
                        seen.append(String(format: "재지 않음 (말소리 %.1f초)", seconds))
                        continue
                    }
                    verdictTally.parts += 1
                    guard let made = try? diarizer.extractSpeakerEmbedding(from: sound), diarizer.validateEmbedding(made) else {
                        seen.append(String(format: "뽑지 못함 (%.1f초)", seconds))
                        continue
                    }
                    let d = aside.long.map { Self.distance($0, made) }.min() ?? 0
                    seen.append(String(format: "%.2f (%.1f초)", d, seconds))
                    // 긴 조각과 같은 사람으로 잰 짧은 조각은 씨앗에 더하는 것이 없고 넓은 한계로 남을 받아들일 여지만 늘린다.
                    if d >= Self.seedLimit { weak.append((made, seconds)) }
                }
                verdictTally.ms = Date().timeIntervalSince(began) * 1000
                onLog("짧은 조각과 긴 조각의 거리: " + (seen.isEmpty ? "잴 수 없음" : seen.joined(separator: " / ")))
                if !weak.isEmpty {
                    onLog("짧은 조각의 목소리가 긴 조각과 달라 덩어리 전체를 일을 시킨 목소리로 삼지 않음")
                    said.print = nil
                    unsure = true
                    // 긴 조각은 첫째 목소리의 가장 긴 것 하나만 씨앗으로 둔다. 가리지 못한 긴 조각은 목소리로 세지 않는다.
                    said.voices = [aside.lead] + weak
                    // 누구 말인지 모르는 덩어리라 주인을 정하는 셈에도 넣지 않는다.
                    sent[uid] = nil
                }
            }
            if boss == nil {
                // 기준이 없을 때 처음 받아들여진 말의 목소리가 그 일을 시킨 목소리다.
                if let print = said.print {
                    // 일을 시작한 목소리의 씨앗이 있으면 그것과 가까운 목소리만 기준이 된다. 이름을 부른 말은 멀어도 기준이 된다.
                    let near = seeds.map { (Self.distance($0.print, print), $0.limit) }.min { $0.0 - $0.1 < $1.0 - $1.1 }
                    if let near { onLog(String(format: "일을 시작한 목소리와의 거리 %.2f (한계 %.2f)", near.0, near.1)) }
                    if openStart, !said.named, let near, near.0 >= near.1 {
                        onLog("일을 시작한 목소리와 달라 일을 시킨 목소리로 삼지 않음")
                    } else {
                        boss = print
                        // 일을 시작한 말도 이름을 부른 말도 아니면 옆 사람 것일 수 있다. 이름을 부른 목소리가 나오면 그쪽으로 바꾼다.
                        bossSoft = !said.idle && !said.named
                        openStart = false
                        seeds = []
                        onLog("이 말의 목소리를 일을 시킨 목소리로 삼음")
                    }
                } else if said.idle {
                    openStart = true
                    onLog(unsure ? "누구 말인지 확인되지 않은 덩어리로 시작된 일이라 기준 목소리가 설 때까지 모두 받음" : "짧은 말로 시작된 일이라 기준 목소리가 설 때까지 모두 받음")
                    // 시작한 말의 말소리가 넉넉하면 그 목소리를 씨앗으로 둔다. 두뇌로 넘긴 뒤라 여기서 뽑아도 늦어지는 것이 없다.
                    // 목소리가 섞인 덩어리로 시작됐으면 그 안의 목소리들이 씨앗이다. 긴 조각의 특징은 기준이 선 뒤와 같은 한계로 본다.
                    seeds = said.voices.map { ($0.print, Self.seedLimit(seconds: $0.seconds)) }
                    if !seeds.isEmpty { onLog("덩어리 안의 목소리 \(seeds.count)가지를 씨앗으로 둠") }
                    if let sound = said.short, let diarizer {
                        let seconds = Double(sound.count) / 16000
                        if seconds >= Self.seedShortest, let made = try? diarizer.extractSpeakerEmbedding(from: sound), diarizer.validateEmbedding(made) {
                            seeds = [(made, Self.seedLimit)]
                            onLog(String(format: "시작한 말의 목소리를 씨앗으로 둠 (말소리 %.2f초)", seconds))
                        } else {
                            onLog(String(format: "시작한 말이 짧아 씨앗을 두지 못함 (말소리 %.2f초)", seconds))
                        }
                    }
                }
            } else if bossSoft, said.named, let print = said.print {
                boss = print
                bossSoft = false
                bossBase = nil
                onLog("이름을 부른 목소리로 일을 시킨 목소리를 바꿈")
            }
        }
        guard let i = sent.removeValue(forKey: uid), heeded, state.mode == "learning", state.groups.indices.contains(i) else { return }
        state.groups[i].asked += 1
        onLog("목소리 \(i + 1)번이 시킨 일 \(state.groups[i].asked)번")
        let total = state.groups.reduce(0) { $0 + $1.asked }
        if total >= Self.need, let top = state.groups.max(by: { $0.asked < $1.asked }), Double(top.asked) >= Double(total) * 0.7 {
            state = State(mode: "locked", owner: top.center, groups: [])
            ownerBase = nil
            sent = [:]
            onDecided("지금까지 일을 가장 많이 시킨 목소리를 주인으로 정했습니다. 이제 이 목소리의 말만 듣겠습니다. 아니면 글로 \"목소리 다시 배워\"라고 입력해 주세요.")
        }
        save()
    }

    /// 주인 목소리와 이 소리의 거리. 점검이 주인 목소리가 흐르는지 보는 데만 쓴다. 아무것도 바꾸지 않는다.
    func ownerDistance(_ samples: [Float]) -> Float? {
        guard let owner = state.owner, let diarizer, let made = try? diarizer.extractSpeakerEmbedding(from: samples), diarizer.validateEmbedding(made) else { return nil }
        return Self.distance(owner, made)
    }

    /// 지금 일을 시킨 목소리와 이 소리의 거리(점검용). 기준이 없거나 소리가 짧으면 nil. 아무것도 바꾸지 않는다.
    func bossDistance(_ samples: [Float]) -> Float? {
        guard let boss, let diarizer, let made = try? diarizer.extractSpeakerEmbedding(from: samples), diarizer.validateEmbedding(made) else { return nil }
        return Self.distance(boss, made)
    }

    private var status: String {
        switch state.mode {
        case "locked": "주인 목소리가 정해져 있어 그 목소리의 말만 전한다. 멈추라는 말과 1초보다 짧은 말, 글로 입력한 말은 누구 것이든 전한다. 한 덩어리에 주인 목소리와 다른 목소리가 섞여 들리면 전하되, 부분마다 누구 목소리인지 붙여 전한다."
        case "off": "사용자가 꺼서 누구의 말이든 전한다." + (state.owner == nil ? "" : " 익혀 둔 주인 목소리는 남아 있다.")
        default: diarizer == nil ? "목소리 구분을 쓸 수 없어 누구의 말이든 전한다."
            : "주인 목소리를 익히는 중이다. 쉬고 있을 때는 누구의 말이든 전하고, 일하는 중에는 그 일을 시킨 목소리의 말과 '\(Prefs.callName)'(이)라고 부른 말, 멈추라는 말만 전한다. 글로 시킨 일은 처음에 그 이름으로 부른 목소리가 기준이 된다. 한 덩어리에 목소리가 섞여 들리면 전하되, 부분마다 누구 목소리인지 붙여 전한다. 일을 시킨 말 \(state.groups.reduce(0) { $0 + $1.asked })번 / \(Self.need)번, 들은 목소리 \(state.groups.count)가지."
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
            dropBases()
            passed = nil
            skipped = []
            sent = [:]
        case "off":
            state.mode = "off"
            dropBases()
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

/// 점검 도구(--voice-bench)가 목소리 구분의 셈을 그대로 쓰도록 여는 통로.
/// 모두 static 이고 Voice 의 상태와 voice.json 을 건드리지 않는다. 앱의 판정은 이 함수들을 부르지 않는다.
extension Voice {
    static func benchDistance(_ a: [Float], _ b: [Float]) -> Float { distance(a, b) }
    static func benchBlend(_ a: [Float], _ b: [Float], _ share: Float) -> [Float] { blend(a, b, share) }
    /// 분석 도구의 "지금 방식" 이 재는 문의 한계(미리 가리기의 주인 갈래도 같은 값).
    static var benchLimit: Float { gate }
    static var benchShortest: Double { shortest }

    /// 점검 전용(--approve-check). 주인이 정해진 상태와 방금 들은 말의 특징(합성)을 넣고 모델이 있는 것으로 친다. 그 뒤 lastSpeaker() 를 부르면 승인 확인 자리를 그대로 탄다.
    /// pieces 를 주면 승인을 기다리는 중에 들린 조각들로 보고 confirm 과 같은 차례(confirmable, measure)로 잰다(조각마다 2초). 제품 길은 이것을 부르지 않는다.
    func checkHeard(owner: [Float], heard: [Float], pieces: [[Float]] = []) {
        pretendModel = true
        state.mode = "locked"
        state.owner = owner
        heardPrint = heard
        heardMixed = false
        heardUnconfirmed = false
        if pieces.count > 1, let base = Self.confirmable(base: answerBase, print: heardPrint, mixed: heardMixed) {
            heardUnconfirmed = Self.measure(base: base, lengths: pieces.map { _ in 2 }) { pieces[$0] }.doubted
        }
    }

    /// 점검 전용(--approve-check). 익히는 중 일하는 상태와 일을 시킨 목소리, 방금 들은 말을 넣는다. 일을 시킨 목소리가 새로 선 것으로 친다(새 기준 번호). 모델이 있는 것으로 친다.
    func checkWorking(boss: [Float], soft: Bool = false, heard: [Float]?, mixed: Bool = false) {
        pretendModel = true
        state.mode = "learning"
        self.boss = boss
        bossSoft = soft
        bossBase = nil
        heardPrint = heard
        heardMixed = mixed
    }
    /// 점검 전용. 표의 기준을 seconds 만큼 오래된 것으로 만든다.
    func checkAge(_ seconds: TimeInterval) { for k in bases.keys { bases[k]!.at.addTimeInterval(-seconds) } }
    /// 점검 전용. 사실 계산이 바꾸지 않아야 할 것(heardPrint, boss, 주인).
    var checkHeld: [[Float]?] { [heardPrint, boss, state.owner] }

    /// 자리마다 한계를 거리 값만으로 본다(--self-check, 모델 없이). 문과 미리 가리기의 주인 갈래만 0.51 이고 나머지는 0.45 그대로인지.
    static func limitCheck() -> (count: Int, failed: [String]) {
        var count = 0, failed: [String] = []
        func expect(_ name: String, _ ok: Bool) {
            count += 1
            if !ok { failed.append(name) }
        }
        expect("문: 주인과 0.48 이면 받음", ownerTakes(0.48))
        expect("문: 주인과 0.51 이면 버림(미만이면 받음)", !ownerTakes(0.51))
        expect("승인 확인: 기준과 0.48 이면 다른 목소리", speaker(0.48, mixed: false, unconfirmed: false) == .other)
        expect("승인 확인: 기준과 0.44 이면 확인됨", speaker(0.44, mixed: false, unconfirmed: false) == .known)
        expect("승인을 기다리는 중 조각: 기준과 0.48 이면 재지 못함", doubts(0.48, seconds: 2))
        expect("따라가기: 0.48 인 긴 말로는 기준을 옮기지 않음", !follows(0.48, seconds: 3))
        expect("따라가기: 0.24 인 2초 말로는 옮김", follows(0.24, seconds: 2))
        expect("따라가기: 0.26 이면 옮기지 않음", !follows(0.26, seconds: 3))
        expect("미리 가리기: 주인 기준과 0.48 이면 주인", glanceWho(0.48, locked: true) == .owner)
        expect("미리 가리기: 일을 시킨 목소리 기준과 0.48 이면 다른 목소리", glanceWho(0.48, locked: false) == .other)
        expect("일을 시킨 목소리: 0.48 이면 받지 않음", !bossTakes(0.48))
        expect("일을 시킨 목소리: 0.44 이면 받음", bossTakes(0.44))
        expect("조각: 기준과 0.48 이면 기준 목소리가 아님", pieceKind(0.48, seconds: 2, bundled: false) == .unsure)
        expect("조각: 기준과 0.44 이면 기준 목소리", pieceKind(0.44, seconds: 2, bundled: false) == .mine)
        expect("조각: 0.62 이면 다른 목소리, 0.58 이면 모름(apart 0.60)", pieceKind(0.62, seconds: 2, bundled: false) == .other && pieceKind(0.58, seconds: 2, bundled: false) == .unsure)
        expect("묶은 조각: 0.62 이면 다른 목소리, 0.58 이면 묶음", pieceKind(0.62, seconds: 2, bundled: true) == .other && pieceKind(0.58, seconds: 2, bundled: true) == .bundled)
        expect("씨앗: 긴 조각은 0.45, 짧은 조각은 0.6", seedLimit(seconds: 2) == 0.45 && seedLimit(seconds: 1) == 0.6)
        expect("분석 도구가 읽는 문의 한계가 0.51", benchLimit == 0.51)
        // 특징을 받는 자리 판정에 합성 특징을 넣는다. 2차원 단위 벡터라 거리 = 1 - cos.
        func unit(_ d: Float) -> [Float] { [1 - d, (1 - (1 - d) * (1 - d)).squareRoot()] }
        let base: [Float] = [1, 0]
        expect("자리(승인 확인): 기준과 0.48 인 말은 다른 목소리", heardSpeaker(base: base, print: unit(0.48), mixed: false, unconfirmed: false) == .other)
        expect("자리(승인 확인): 기준과 0.30 인 말은 확인됨", heardSpeaker(base: base, print: unit(0.30), mixed: false, unconfirmed: false) == .known)
        expect("자리(조각 잼 앞): 덩어리가 0.48 이면 재지 않음, 0.30 이면 잼", confirmable(base: base, print: unit(0.48), mixed: false) == nil && confirmable(base: base, print: unit(0.30), mixed: false) != nil)
        let pieces = [unit(0.30), unit(0.48)], fine = [unit(0.30), unit(0.30)]
        expect("자리(조각 잼): 0.48 인 조각이 있으면 재지 못함", measure(base: base, lengths: [2, 2]) { pieces[$0] }.doubted)
        expect("자리(조각 잼): 조각이 모두 0.30 이면 잼", !measure(base: base, lengths: [2, 2]) { fine[$0] }.doubted)
        let v = ownerVerdict(owner: base, print: unit(0.48), seconds: 3), far = ownerVerdict(owner: base, print: unit(0.52), seconds: 3), close = ownerVerdict(owner: base, print: unit(0.2), seconds: 3)
        expect("자리(문): 주인과 0.48 이면 받고 기준은 안 옮김, 0.52 면 버림, 0.2 면 받고 옮김", v.take && !v.follow && !far.take && close.take && close.follow)
        return (count, failed)
    }
    /// enroll(_ samples:) 안에 숫자로 적힌 등록 규칙의 사본. 이보다 짧은 문장은 받지 않는다.
    static let benchEnrollSeconds = 1.5
    /// enroll(_ samples:) 안에 숫자로 적힌 등록 규칙의 사본. 첫 문장과 이보다 멀면 버린다.
    static let benchEnrollFar: Float = 0.4

    /// accepts, glance, enroll 이 특징을 뽑는 식의 사본. 길이가 모자라거나 뽑지 못했거나 쓸 수 없는 값이면 nil.
    static func benchPrint(_ samples: [Float], atLeast seconds: Double, with diarizer: DiarizerManager) -> [Float]? {
        guard Double(samples.count) / 16000 >= seconds else { return nil }
        return (try? diarizer.extractSpeakerEmbedding(from: samples)).flatMap { diarizer.validateEmbedding($0) ? $0 : nil }
    }

    /// start() 가 모델을 준비하는 차례의 사본. Voice 를 만들지 않아 voice.json 을 읽지 않는다.
    static func benchDiarizer() async throws -> DiarizerManager {
        let models = try await DiarizerModels.downloadIfNeeded()
        let d = DiarizerManager()
        d.initialize(models: models)
        return d
    }
}
