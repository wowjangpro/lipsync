/// 들은 말 가운데 알약에 적을 것을 고른다. 값만 다룬다.
/// 마이크로 들은 말은 주변 소리일 수 있어, 두뇌가 비서에게 한 말로 가린 뒤에야 적는다. 그 전에는 받아쓴 글도, 시킨 일 자리에도 내놓지 않는다.
struct HeardWords {
    /// 아직 가려지지 않은 말들.
    private var waiting: [Int: String] = [:]
    /// 받아들인 말 가운데 마지막 것. 손을 대기 시작하면 알약의 하는 일이 된다.
    private var asked = ""
    /// 쉬던 중에 들린 말을 가리느라 바쁠 뿐, 받아들인 일은 아직 없다. 알약은 쉬는 때와 같게 둔다.
    private(set) var judging = false

    /// 말이 들어왔다. 바로 적을 글이면 돌려준다. gated 는 두뇌가 가려야 하는 말, fresh 는 하던 일이 없을 때 온 말인지.
    mutating func came(_ uid: Int, _ text: String, gated: Bool, fresh: Bool) -> String? {
        if gated {
            waiting[uid] = text
            if fresh { judging = true }
            return nil
        }
        judging = false
        asked = text
        return text
    }

    /// 앱이 스스로 일을 시켰거나, 멈추라는 말을 들었다. 가리는 중이 아니라 알약에 보일 것이 있다.
    mutating func shown() { judging = false }

    /// 두뇌가 가렸다. 받아들인 말이면 적을 글을 돌려준다.
    mutating func judged(_ uid: Int, heeded: Bool) -> String? {
        guard let text = waiting.removeValue(forKey: uid), heeded else { return nil }
        judging = false
        asked = text
        return text
    }

    /// 손을 대기 시작했다. 새로 받아들인 일이 있으면 한 번만 돌려준다.
    mutating func began() -> String? {
        judging = false
        defer { asked = "" }
        return asked.isEmpty ? nil : asked
    }

    /// 하던 일이 없어졌다. 아직 가리는 중인 말은 남겨 둔다.
    mutating func ended() { (asked, judging) = ("", false) }
}
