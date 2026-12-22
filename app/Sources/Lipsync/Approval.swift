import Foundation

/// 승인을 기다리는 중에 들린 말의 살림. 어느 물음의 어느 말이 어떤 목소리였는지 쥐고 있다가, 판정이 돌아오면 할 일 하나를 정한다.
/// 말로 하는 승인은 목소리가 확인된 말에만 난다. 화면도 두뇌도 모르고 값만 다룬다.
struct Approval {
    /// 승인 대답인지 물으러 보내는 말에 붙는 번호 둘과 그 말의 목소리.
    struct Ticket: Equatable {
        let question: Int
        let utterance: Int
        let voice: Voice.Speaker
    }

    /// 판정을 받고 할 일.
    enum Step: Equatable {
        /// 지금 떠 있는 물음의 판정이 아니라 버린다.
        case drop
        case approve
        case reject
        /// 물음을 그대로 둔다.
        case leave
        /// 목소리를 확인하지 못해 승인하지 않고 물음을 그대로 둔다. 단추로 승인해 달라고 알린다. first: 이 물음에서 처음 알리는 것인지.
        case guide(first: Bool)

        // 아래 값들이 이 할 일의 전부다. 받는 쪽은 갈래를 나누지 않고 값대로 하기만 한다.
        /// 물음에 이렇게 답하고 닫는다. nil 이면 물음을 그대로 둔다.
        var answer: Bool? {
            switch self {
            case .approve: true
            case .reject: false
            case .drop, .leave, .guide: nil
            }
        }
        /// 그 말을 비서에게도 넘긴다. 거절하며 한 말에는 고칠 내용이 들어 있을 수 있다.
        var handsOver: Bool { self == .reject }
        /// 물음 아래에 보일 안내.
        var note: String? { if case .guide = self { Approval.guide } else { nil } }
        /// 안내를 소리로도 읽는다. 물음마다 한 번만이다.
        var speaksNote: Bool { self == .guide(first: true) }
        /// 점검 기록에 남길 줄.
        var log: String? {
            switch self {
            case .drop: "지난 물음의 판정이라 버림"
            case .guide: "목소리를 확인하지 못해 말로는 승인하지 않고 단추로 승인해 달라고 알림"
            case .approve, .reject, .leave: nil
            }
        }
    }

    /// 기록에 적는 목소리 갈래의 이름.
    static func name(_ voice: Voice.Speaker) -> String {
        switch voice {
        case .known: "확인됨"
        case .other: "다른 목소리"
        case .unsure: "가릴 수 없음"
        }
    }

    /// 말로 승인이 안 됐을 때 보이는 글.
    static let guide = "목소리를 확인하지 못해 말로는 승인하지 않았어요. 승인 단추를 눌러 주세요."

    /// 지금(또는 마지막으로) 띄운 물음의 번호.
    private var question = 0
    private var open = false
    /// 말 번호는 물음이 바뀌어도 다시 쓰지 않는다.
    private var utterance = 0
    /// 이 물음에서 들린 말의 번호와 그 말의 목소리.
    private var voices: [Int: Voice.Speaker] = [:]
    private var guided = false

    /// 물음을 띄웠다.
    mutating func opened() {
        question += 1
        open = true
        voices = [:]
        guided = false
    }

    /// 물음이 닫혔다. 앞 물음에서 확인된 목소리가 다음 물음에 남지 않게 모두 비운다.
    mutating func closed() {
        open = false
        voices = [:]
        guided = false
    }

    /// 물음이 떠 있는 동안 말이 들렸다. 보낼 말이면 실어 보낼 번호를 주고, 보내지 않을 말이면 nil.
    /// 확인된 목소리가 되는 길은 둘뿐이다: 사용자가 글 칸에 넣은 말(typed), 마이크로 들은 말(spoken)의 목소리가 기준과 가까울 때.
    /// 소리 없이 들어온 말에는 앞 말의 목소리가 붙지 않게, mixed 와 last 는 마이크로 들은 말일 때만 읽는다.
    /// mixed: 그 말이 한 덩어리 안에서 목소리가 바뀐 것이 분명했는지. 기준과 가까운 조각이 있어 확인된 목소리로 읽혀도, 승인 대답이 누구 것인지 알 수 없어 가릴 수 없음으로 본다.
    mutating func heard(typed: Bool, spoken: Bool, mixed: () -> Bool, last: () -> Voice.Speaker) -> Ticket? {
        guard open else { return nil }
        var voice: Voice.Speaker = typed ? .known : spoken ? last() : .unsure
        if spoken, !typed, voice == .known, mixed() { voice = .unsure }
        // 확실히 다른 목소리의 말은 승인으로도 거절로도 받지 않는다.
        if voice == .other { return nil }
        utterance += 1
        voices[utterance] = voice
        return Ticket(question: question, utterance: utterance, voice: voice)
    }

    /// 판정이 왔다. ok 는 승인이면 true, 거절이면 false, 모름이면 nil.
    mutating func judged(question: Int?, utterance: Int?, ok: Bool?) -> Step {
        // 번호가 없거나 지금 떠 있는 물음의 것이 아니면 쓰지 않는다.
        guard open, let question, question == self.question else { return .drop }
        guard let ok else { return .leave }
        // 한 말의 판정은 한 번만 쓴다. 짝을 찾지 못한 말은 가릴 수 없는 목소리로 다룬다.
        let voice = utterance.flatMap { voices.removeValue(forKey: $0) } ?? .unsure
        if voice == .other { return .leave }
        if !ok { return .reject }
        if voice == .known { return .approve }
        defer { guided = true }
        return .guide(first: !guided)
    }
}
