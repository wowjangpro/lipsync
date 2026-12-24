import Foundation

/// 승인을 물을 때 사용자가 정하는 데 필요한 것. 무엇을, 어디서, 왜 하는지와 승인하거나 취소하면 어떻게 되는지. 화면도 두뇌도 모르고 값만 다룬다.
struct Ask {
    /// 무엇을 하려는지 한 줄. 말로 한 대답을 판정하는 감독에게 가는 글이고, 같은 일인지 견주는 데도 쓴다.
    let what: String
    /// 사용자가 바로 이 일을 시켰다. 승인을 앞세운다.
    var asked = false
    /// 따로 보일 전문(넣을 스크립트 글).
    var detail: String?
    /// 조작하려는 프로그램과 창.
    var app = "", window = ""
    /// 비서가 적은 것. 없으면 빈 글이다.
    var why = "", yes = "", no = ""
    /// 비서가 위험하다고 적은 것이 아니라, 앱이 이름이나 글쇠를 보고 잡아냈다.
    var caught = false

    /// 물음 아래에 차례로 보일 줄. task: 사용자가 시킨 일. 비서가 까닭을 적지 않았을 때 대신 보인다.
    func rows(task: String) -> [Row] {
        var out: [Row] = []
        let place = [app, window == app ? "" : Self.cut(window, 40)].filter { !$0.isEmpty }.joined(separator: " · ")
        if !place.isEmpty { out.append(Row(head: "어디서", body: place)) }
        if !why.isEmpty { out.append(Row(head: "왜", body: why)) }
        else if !task.isEmpty { out.append(Row(head: "시킨 일", body: Self.cut(task, 60))) }
        if caught { out.append(Row(head: "묻는 까닭", body: "되돌릴 수 없는 일일 수 있어 앱이 확인합니다.")) }
        out.append(Row(head: "승인하면", body: yes.isEmpty ? usual : yes))
        out.append(Row(head: "취소하면", body: no.isEmpty ? "이 조작은 하지 않습니다. 지금까지 한 것은 그대로 남습니다." : no))
        return out
    }

    struct Row: Equatable { let head: String, body: String }

    /// 비서가 적지 않았을 때 승인하면 어떻게 되는지. 이름만 보고 아는 만큼만 말한다.
    private var usual: String {
        if detail != nil { return "아래 글을 그대로 넣습니다. 그 안의 명령이 실제로 실행될 수 있습니다." }
        if Guard.pays(what) { return "값을 치르는 단계로 바로 넘어갑니다. 되돌리지 못할 수 있습니다." }
        func has(_ p: String) -> Bool { what.range(of: p, options: [.regularExpression, .caseInsensitive]) != nil }
        if has("삭제|지우|지움|휴지통|초기화|탈퇴|delete|erase|trash|discard") { return "바로 지웁니다. 되돌리지 못할 수 있습니다." }
        if has("보내|전송|발송|게시|올리기|발행|제출|send|post|publish|submit") { return "내용이 바로 나갑니다. 되돌리지 못할 수 있습니다." }
        return "바로 실행합니다. 되돌리지 못할 수 있습니다."
    }

    private static func cut(_ s: String, _ n: Int) -> String { s.count > n ? s.prefix(n) + "…" : s }

    /// 소리로 읽을 물음. 어느 프로그램에서 하는지까지만 읽는다.
    var spoken: String {
        let head = app.isEmpty ? what : "\(app)에서 \(what)"
        return detail == nil ? "\(head), 실행할까요?" : "\(head). 전문을 확인하고 정해 주세요."
    }
    /// 답을 기다리는 초.
    var patience: Double { detail.map { Guard.patience($0.count) } ?? 45 }
}
