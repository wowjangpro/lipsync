import Foundation

/// 되돌리기 어려운 동작인지 모델의 판단과 별개로 앱이 확인한다.
enum Guard {
    /// 파일로 내보내기는 이 맥 안에 파일을 만드는 일이라 "보내기"에서 뺀다.
    private static let words = try! NSRegularExpression(
        pattern: "(?<!내)보내기|전송|발송|삭제|휴지통 비우기|결제|구매|주문하기|송금|이체|게시|올리기|발행|제출|탈퇴|초기화"
            + #"|\b(send|delete|erase|purchase|buy|pay|checkout|place order|post|publish|submit|empty trash|discard)\b"#,
        options: [.caseInsensitive])
    /// 현금 가격. 게임 안의 재화는 화폐 기호가 없다.
    private static let price = try! NSRegularExpression(pattern: #"[₩$€¥]\s?\d|\d[\d,.]*\s?원(?![가-힣])|\b(KRW|USD)\b"#)
    private static let messengers = ["kakao", "slack", "com.apple.mobilesms", "telegram", "discord", "line", "teams", "whatsapp"]
    private static let terminals = ["terminal", "iterm", "ghostty", "warp", "alacritty", "kitty", "wezterm", "orca"]

    static func isMessenger(_ bundle: String) -> Bool { messengers.contains(where: bundle.lowercased().contains) }
    static func isTerminal(_ bundle: String) -> Bool { terminals.contains(where: bundle.lowercased().contains) }

    // MARK: 승인으로도 풀리지 않는 것

    /// 맥을 끄거나, 디스크를 지우거나, 관리자 권한을 얻는 일은 사용자가 승인해도 비서가 하지 않는다.
    /// 판단은 모델이 먼저 하고, 여기서는 화면과 입력에서 확실히 읽히는 것만 한 번 더 막는다.
    static let refusal = " 시스템을 끄거나 망가뜨리거나 관리자 권한을 얻는 일은 승인을 받아도 하지 않는다. 다른 길로 돌아서 하지도 않는다. 사용자에게 직접 해야 한다고 알린다."

    /// 관리자 암호나 Touch ID 를 묻는 창, 끄기 전에 확인하는 창을 띄우는 프로세스.
    private static let gates = ["com.apple.securityagent", "com.apple.localauthentication.ui", "com.apple.coreauthd", "com.apple.loginwindow"]
    static func isGate(_ bundle: String) -> Bool { gates.contains(where: bundle.lowercased().hasPrefix) }

    private static func rx(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: [.caseInsensitive]) }
    private static func hit(_ r: NSRegularExpression, _ t: String) -> Bool { r.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) != nil }
    /// 애플 메뉴의 끄기 항목. 게임의 '다시 시작'과 섞이지 않게 맥이 쓰는 이름 그대로만 본다.
    private static let power = rx(#"^(시스템 종료|재시동|Shut Down|Restart)(…|\.\.\.)$|로그아웃(…|\.\.\.)$|^Log Out .*(…|\.\.\.)$"#)
    private static let wipe = rx(#"모든 콘텐츠 및 설정 지우기|Erase All Content and Settings|^(Mac 지우기|Erase Mac)"#)
    private static let diskWords = rx(#"^(지우기|파티션|복원|삭제|Erase|Partition|Restore|Delete)(…|\.\.\.)?$|볼륨 (그룹 )?(삭제|지우기)|Delete .*Volume|Erase Volume"#)
    private static let command = rx([
        #"(^|[\s;&|(`])(sudo|doas)(\s|$)"#, #"(^|[\s;&|(`])su(\s+-|\s+root|\s*$)"#,
        #"(^|[\s;&|(`])(shutdown|reboot|halt|poweroff)(\s|$)"#,
        #"diskutil\s+(erase|reformat|partition|zero|secureErase|randomDisk|apfs\s+(delete|erase)|cs\s+delete)"#,
        #"(^|[\s;&|(`])(mkfs|newfs)[\w.]*\s"#, #"(^|[\s;&|(`])dd\s.*of=/dev/"#, #">\s*/dev/r?disk"#,
        #"rm\s+(-[a-z]*\s+)*-[a-z]*[rR][a-z]*\s+(-[a-z]*\s+)*(/|~|\$HOME|/\*|~/\*|/(System|Library|Users|Applications|usr|bin|sbin|etc|var|private)/?)(\s|$)"#,
        #"csrutil\s|spctl\s+--(master|global)-disable|fdesetup\s+disable|nvram\s+[^-p]|(^|\s)bless\s"#,
        #"dseditgroup\s.*admin|dscl\s.*(admin|passwd|-create|-delete)|visudo|/etc/sudoers"#,
        #"ch(mod|own)\s+(-[a-z]*\s+)*-[a-z]*R[a-z]*\s.*\s/(System|Library|usr|bin|sbin|etc|var|private)?/?(\s|$)"#,
        #"launchctl\s+(reboot|bootout\s+system)|killall\s+(-\S+\s+)*(loginwindow|WindowServer)"#,
        #"(shut\s*down|restart|log\s*out)\b.*System Events|System Events.*\b(shut\s*down|restart|log\s*out)|with administrator privileges"#,
        #":\(\)\s*\{.*\|.*&\s*\}"#,
    ].joined(separator: "|"))
    private static let scripters = ["com.apple.scripteditor", "com.apple.automator", "com.apple.shortcuts"]
    private static func runsText(_ bundle: String) -> Bool { isTerminal(bundle) || scripters.contains(where: bundle.lowercased().hasPrefix) }

    // MARK: 명령과 코드 실행

    /// 글을 명령이나 코드로 돌리는 길은 사용자가 설정에서 풀기 전에는 승인으로도 열리지 않는다.
    static let noCode = " 이 맥에서는 비서가 명령이나 코드를 실행하지 못하게 해 두었다. 터미널, 스크립트 편집기, 코드 편집기, 브라우저의 개발자 도구를 쓰지 않고, 코드를 만들어 돌리는 다른 길로 돌아가지도 않는다. 화면을 보고 누르고 입력하는 길로 하고, 그 길이 없으면 멈추고 사용자에게 알린다."

    /// 알려진 터미널의 묶음 ID 앞머리. 승인으로도 풀리지 않는 차단이라, 이름 일부가 겹치는 다른 프로그램이 걸리지 않게 앞머리로만 본다.
    private static let shells = ["com.apple.terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.", "org.alacritty", "io.alacritty",
                                 "net.kovidgoyal.kitty", "com.github.wez.wezterm", "com.stablyai.orca", "co.zeit.hyper", "org.tabby", "com.raphaelamorim.rio"]
    private static let editors = ["com.microsoft.vscode", "com.vscodium", "com.apple.dt.xcode", "com.jetbrains.", "com.google.android.studio",
                                  "dev.zed.", "com.sublimetext.", "com.todesktop.230313mzl4w4u92", "com.exafunction.windsurf", "com.panic.nova"]
    /// 브라우저마다 개발자 도구를 여는 단축키. 같은 조합이 다른 브라우저에서는 다른 일을 하므로 브라우저별로 둔다.
    private static let toolKeys: [(prefixes: [String], combos: [Set<String>])] = [
        (["com.google.chrome", "org.chromium.", "com.brave.browser"], [["cmd", "alt", "i"], ["cmd", "alt", "j"], ["cmd", "alt", "c"], ["cmd", "shift", "c"], ["f12"]]),
        (["com.microsoft.edgemac", "com.vivaldi.", "com.operasoftware.", "com.naver.whale"], [["cmd", "alt", "i"], ["cmd", "alt", "j"], ["cmd", "alt", "c"], ["f12"]]),
        (["company.thebrowser."], [["cmd", "alt", "i"], ["cmd", "alt", "j"]]),
        (["com.apple.safari"], [["cmd", "alt", "i"], ["cmd", "alt", "c"], ["cmd", "alt", "u"], ["cmd", "alt", "a"], ["cmd", "shift", "c"]]),
        (["org.mozilla."], [["cmd", "alt", "i"], ["cmd", "alt", "k"], ["cmd", "alt", "c"], ["cmd", "shift", "c"], ["cmd", "shift", "k"], ["f12"]]),
    ]
    static func isBrowser(_ bundle: String) -> Bool { toolKeys.contains { $0.prefixes.contains(where: bundle.lowercased().hasPrefix) } }
    /// 글을 명령이나 코드로 돌리는 프로그램: 터미널, 스크립트 편집기, 코드 편집기.
    static func runsCode(_ bundle: String) -> Bool {
        let b = bundle.lowercased()
        return (shells + scripters + editors).contains(where: b.hasPrefix)
    }

    /// 개발자 도구를 여는 메뉴와 단추의 이름. 본문 속 글과 섞이지 않게 이름 전체가 맞을 때만 본다.
    private static let tools = rx(#"^(개발자 도구|개발자 도구 표시|Developer Tools|Toggle Developer Tools|JavaScript 콘솔|JavaScript Console|JavaScript 콘솔 보기|Show JavaScript Console"#
        + #"|웹 속성 보기|Show Web Inspector|웹 개발자 도구|Web Developer Tools)(…|\.\.\.)?$"#)
    /// 브라우저 안에서만 개발자 도구를 뜻하는 이름. 다른 프로그램과 웹 페이지에서는 흔한 단추 이름이다.
    private static let browserTools = rx(#"^(검사|Inspect|요소 검사|요소 점검|Inspect Elements?|브라우저 콘솔|Browser Console|개발자용|Develop|개발자 정보|Developer)(…|\.\.\.)?$"#)
    /// 개발자 도구가 그리는 웹 영역의 주소. 페이지 제목은 누구나 지을 수 있어 보지 않는다.
    private static let toolURL = rx(#"^url:(devtools|chrome-devtools|inspector):|^url:about:devtools"#)
    /// 사파리의 웹 속성은 따로 뜨는 창이고 주소가 없어 창 제목으로 본다.
    private static let toolWindow = rx(#"^win:(Web Inspector|웹 속성)\s[—-]"#)
    private static let scriptFile = rx(#"\.(command|sh|zsh|bash|fish|py|rb|pl|js|mjs|ts|php|scpt|scptd|applescript|workflow|tool|jar|swift|go)$"#)
    private static let opens = rx(#"^(열기|Open|다음으로 열기|Open With)$"#)

    private static func codeApp(_ bundle: String) -> String? { runsCode(bundle) ? "명령이나 코드를 실행하는 프로그램을 조작하는 일" : nil }
    /// areas: 그 자리를 품은 웹 영역의 주소("url:…")와 창의 제목("win:…").
    private static func inTools(_ areas: [String], _ bundle: String) -> String? {
        let safari = bundle.lowercased().hasPrefix("com.apple.safari")
        return areas.contains(where: { hit(toolURL, $0) || (safari && hit(toolWindow, $0)) }) ? "브라우저의 개발자 도구를 조작하는 일" : nil
    }
    private static func script(_ names: [String]) -> String? { names.first { $0.count <= 255 && hit(scriptFile, $0) } }

    /// count: 누르는 횟수. selection: Finder 에서 지금 골라 둔 항목의 이름. 읽지 못했으면 nil 이고, 그때는 여는 조작을 막는 쪽으로 본다.
    static func code(click names: [String], areas: [String], bundle: String, count: Int = 1, selection: [String]? = []) -> String? {
        if let why = codeApp(bundle) ?? inTools(areas, bundle) { return why }
        if let n = names.first(where: { $0.count <= 40 && hit(tools, $0) }) { return "개발자 도구를 여는 '\(n)'" }
        if isBrowser(bundle), let n = names.first(where: { $0.count <= 40 && hit(browserTools, $0) }) { return "개발자 도구를 여는 '\(n)'" }
        guard bundle.lowercased() == "com.apple.finder" else { return nil }
        if count >= 2, let n = script(names) { return "스크립트 파일 '\(n)' 실행" }
        if names.contains(where: { hit(opens, $0) }) {
            guard let selection else { return "무엇을 골랐는지 읽지 못한 채 Finder 에서 여는 일" }
            if let n = script(selection) { return "스크립트 파일 '\(n)' 실행" }
        }
        return nil
    }

    /// selection 이 nil 이면 골라 둔 항목을 읽지 못한 것이라 Finder 의 여는 단축키를 막는다.
    static func code(key combo: Set<String>, areas: [String], bundle: String, selection: [String]? = []) -> String? {
        if let why = codeApp(bundle) ?? inTools(areas, bundle) { return why }
        let b = bundle.lowercased()
        // fn 은 글쇠의 뜻을 바꾸지 않는다. 글자 글쇠가 여럿이면 어느 것이 눌릴지 몰라 하나씩 다 본다.
        let mods = combo.intersection(["cmd", "alt", "ctrl", "shift"])
        let keys = combo.subtracting(mods).subtracting(["fn"])
        if b == "com.apple.finder", mods.contains("cmd"), !keys.isDisjoint(with: ["o", "down"]) {
            guard let selection else { return "무엇을 골랐는지 읽지 못한 채 Finder 에서 여는 단축키" }
            if let n = script(selection) { return "스크립트 파일 '\(n)' 실행" }
        }
        let table = toolKeys.filter { $0.prefixes.contains(where: b.hasPrefix) }.flatMap(\.combos)
        if keys.contains(where: { table.contains(mods.union([$0])) }) { return "개발자 도구를 여는 단축키" }
        return nil
    }

    /// 끌어다 놓기: 코드를 돌리는 프로그램 위에 놓거나, 스크립트 파일을 Finder 밖으로 끌어 놓는 것.
    static func code(drag names: [String], from: String, to: String) -> String? {
        if let why = codeApp(to) ?? codeApp(from) { return why }
        if from.lowercased() == "com.apple.finder", to.lowercased() != "com.apple.finder", let n = script(names) { return "스크립트 파일 '\(n)' 을 다른 프로그램에 끌어다 놓는 일" }
        return nil
    }

    /// already: 글을 넣을 칸에 이미 들어 있는 글. 나눠 넣어 이어 붙이는 것을 알아본다.
    static func code(text: String, areas: [String], bundle: String, already: String = "") -> String? {
        if let why = codeApp(bundle) ?? inTools(areas, bundle) { return why }
        guard isBrowser(bundle) else { return nil }
        for t in [text, already + text].map({ $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }) {
            if t.hasPrefix("javascript:") || t.hasPrefix("data:text/html") { return "주소 칸에 코드를 넣어 실행하는 일" }
        }
        return nil
    }

    static func forbidden(click names: [String], bundle: String) -> String? {
        if isGate(bundle) { return "관리자 권한이나 시스템 종료를 확인하는 창" }
        let short = names.filter { $0.count <= 40 }
        if let n = short.first(where: { hit(power, $0) }) { return "'\(n)'" }
        if let n = short.first(where: { hit(wipe, $0) }) { return "'\(n)'" }
        if bundle.lowercased() == "com.apple.diskutility", let n = short.first(where: { hit(diskWords, $0) }) { return "디스크 유틸리티의 '\(n)'" }
        return nil
    }

    static func forbidden(key combo: Set<String>, bundle: String) -> String? {
        if isGate(bundle) { return "관리자 권한이나 시스템 종료를 확인하는 창" }
        // 로그아웃, 그리고 묻지 않고 끄거나 재시동하는 단축키.
        if combo.contains("cmd"), combo.contains("shift"), combo.contains("q") { return "로그아웃 단축키" }
        if combo.contains("ctrl"), combo.contains("cmd") || combo.contains("alt") || combo.contains("opt") || combo.contains("option"),
           !combo.isDisjoint(with: ["eject", "power"]) { return "끄기 단축키" }
        return nil
    }

    static func forbidden(text: String, bundle: String) -> String? {
        if isGate(bundle) { return "관리자 권한이나 시스템 종료를 확인하는 창" }
        guard runsText(bundle), hit(command, text) else { return nil }
        return "시스템을 끄거나 지우거나 관리자 권한을 얻는 명령"
    }

    static func click(names: [String], bundle: String) -> String? {
        // 계산기의 '삭제'는 숫자 하나를 지우는 버튼이다.
        if bundle == "com.apple.calculator" { return nil }
        // 긴 글(본문 속 문장)은 버튼 이름이 아니다.
        return names.first { n in
            n.count <= 40 && [words, price].contains { $0.firstMatch(in: n, range: NSRange(n.startIndex..., in: n)) != nil }
        }.map { "'\($0)' 누르기" }
    }

    static func key(_ combo: Set<String>, bundle: String) -> String? {
        let enter = combo.contains("return") || combo.contains("enter")
        if enter, combo.contains("cmd") || combo.contains("ctrl") { return "보내기 단축키 누르기" }
        if enter, !combo.contains("shift"), isMessenger(bundle) { return "메시지 보내기" }
        if enter, isTerminal(bundle) { return "터미널 명령 실행" }
        if combo.contains("delete"), combo.contains("cmd"), bundle == "com.apple.finder" { return "파일을 휴지통으로 옮기기" }
        return nil
    }

    /// 값을 치르는 일로 보이는지. 승인 창에서 취소를 앞세우는 데만 쓴다: 사용자가 시킨 일이어도 돈은 한 번 더 조심한다.
    static func pays(_ what: String) -> Bool {
        price.firstMatch(in: what, range: NSRange(what.startIndex..., in: what)) != nil
            || what.range(of: "결제|구매|구입|충전|purchase|buy|pay|checkout", options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func text(_ text: String, bundle: String) -> String? {
        text.contains(where: \.isNewline) && isTerminal(bundle) ? "터미널 명령 실행" : nil
    }

    // MARK: 글 내용 (프로그램을 가리지 않음)

    /// 넣을 글이 셸을 부르거나 파일을 지우는 꼴이면 까닭과 보여 줄 전문. already: 칸에 이미 든 글.
    static func script(text: String, already: String = "") -> (why: String, shown: String)? { nil }
    /// 스크립트를 거쳐도 승인으로 풀리지 않는 내용이면 까닭.
    static func forbidden(script text: String, already: String = "") -> String? { nil }
    /// 한 묶음이 넣을 글들에 대한 같은 검사.
    static func forbidden(scripts texts: [String]) -> String? { nil }
    /// 한 묶음이 넣을 글들 가운데 전문을 보여 주고 승인받을 것. declared: 비서가 스크립트라고 알렸다.
    static func review(_ texts: [String], declared: Bool) -> (why: String, texts: [String])? { nil }
    /// 승인 창에 보일 전문.
    static func fullText(_ texts: [String]) -> String { "" }
    /// 승인 물음을 건너뛰어도 되는지.
    static func skips(detail: String?, shown: [String], cleared: Bool, again: Bool) -> Bool { cleared || again }
    /// 점검 실행의 거절 무늬에 맞출 글.
    static func denyText(_ what: String, detail: String?) -> String { what }
    /// 전문이 딸린 물음을 열어 두는 초.
    static func patience(_ count: Int) -> Double { 45 }
    static let boxLimit = 110.0
    /// 승인 창의 전문 칸 높이와, 칸을 넘는지.
    static func box(_ detail: String) -> (lines: Int, height: Double, over: Bool) { (0, 0, false) }
}
