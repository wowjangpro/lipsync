import Foundation

/// 승인을 물을 때 사용자에게 보이는 것. 무엇을 어떻게 하려는지가 든 물음 한 문장이면 된다. 화면도 두뇌도 모르고 값만 다룬다.
struct Ask {
    /// 무엇을 하려는지. 비서가 적은 것은 그대로 물음 문장이고, 앱이 잡아낸 것은 짧은 이름이다.
    /// 말로 한 대답을 판정하는 감독에게 가는 글이고, 같은 일인지 견주는 데도 쓴다.
    let what: String
    /// 사용자가 바로 이 일을 시켰다. 승인을 앞세운다.
    var asked = false
    /// 따로 보일 전문(넣을 스크립트 글).
    var detail: String?
    /// 조작하려는 프로그램.
    var app = ""

    /// 승인 창에 보이고 소리로 읽는 물음 한 문장. "실행할까요?"만으로는 무엇을 승인하는지 알 수 없으니, 무엇을 어떻게 하는지를 자연스러운 말로 묻는다.
    var question: String {
        let w = what.trimmingCharacters(in: .whitespacesAndNewlines)
        // 비서가 물음으로 적은 글은 그대로 쓴다.
        if w.hasSuffix("?") { return w }
        let at = app.isEmpty ? "" : "\(app)에서 "
        // 앱이 이름이나 글쇠를 보고 잡아낸 일.
        if w.hasPrefix("'"), w.hasSuffix("' 누르기") { return "\(at)\(w.dropLast(4)) 버튼을 누를까요?" }
        switch w {
        case "메시지 보내기": return "\(at)메시지를 보낼까요?"
        case "보내기 단축키 누르기": return "\(at)보내기 단축키를 누를까요?"
        case "터미널 명령 실행": return "터미널 명령을 실행할까요?"
        case "파일을 휴지통으로 옮기기": return "고른 파일을 휴지통으로 옮길까요?"
        default: break
        }
        // 그 밖의 글은 고치지 않고 물음만 붙인다.
        let body = w.hasSuffix(".") ? String(w.dropLast()) : w
        return body.hasSuffix("다") ? "\(body). 진행할까요?" : "\(body), 진행할까요?"
    }

    /// 물음 아래에 덧붙일 줄. 전문이 딸린 물음에만 있다.
    var rows: [Row] {
        detail == nil ? [] : [Row(head: "넣을 글", body: "아래 글을 그대로 넣습니다. 그 안의 명령이 실제로 실행될 수 있습니다.")]
    }

    struct Row: Equatable { let head: String, body: String }

    /// 소리로 읽을 물음.
    var spoken: String { detail == nil ? question : "\(question) 전문을 확인하고 정해 주세요." }
    /// 답을 기다리는 초.
    var patience: Double { detail.map { Guard.patience($0.count) } ?? 45 }
}
