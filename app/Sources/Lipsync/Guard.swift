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
        let caught = names.filter { n in n.count <= 40 && [words, price].contains { hit($0, n) } }
        // 여럿이 걸리면 잃는 쪽의 이름을 앞세운다. 보내기로 보고 넘어가지 않게 한다.
        return (caught.first(where: harms) ?? caught.first).map { "'\($0)' 누르기" }
    }

    /// 시킨 일이어도 묻는 것: 지우기, 덮어쓰기, 값 치르기, 계정과 권한, 명령 실행. 비서가 잃는 것이 없다고 적었어도 물음 글이나 누를 이름에 이런 낱말이 있으면 묻는다.
    private static let harm = rx(#"삭제|지우|지울|지웁|제거|휴지통|비우기|덮어|대체|대치|교체|결제|구매|구입|주문|송금|이체|충전|탈퇴|해지|초기화|권한|비밀번호|암호|인증번호|명령|스크립트|\d[\d,.]*\s?[천만억]*\s?원(?!들|칙|인|래|본|격)|\b(delete|erase|remove|trash|discard|replace|overwrite|purchase|buy|pay|checkout|order|transfer|reset|password|permission)\b"#)
    static func harms(_ what: String) -> Bool { hit(harm, what) || hit(price, what) }

    /// 묻지 않고 해도 되는지. 사용자가 바로 이 일을 시켰고(asked) 비서가 잃는 것이 없다고 적었으며(harmless) 앱이 보기에도 그럴 때만이다. 전문이 딸린 물음과 일정으로 시작한 일은 넘기지 않는다.
    static func ordered(_ what: String, asked: Bool, harmless: Bool, detail: String?, scheduled: Bool) -> Bool {
        asked && harmless && detail == nil && !scheduled && !harms(what)
    }

    /// 초점이 있는 자리가 글을 써서 보내는 칸이 아닌 것이 분명한지: 검색 칸, 고르는 칸, 목록. focus 는 그 자리와 바로 위 몇 겹의 역할과 이름이다. 읽지 못해 비어 있으면 아니라고 본다.
    /// 글을 보내는 칸의 이름에 검색이라는 낱말이 들어 있을 수 있어(이름이 "검색"인 대화방) 보내기를 뜻하는 낱말이 있으면 검색 칸으로 보지 않는다.
    static func searching(_ focus: [String]) -> Bool {
        let own = focus.prefix(8)
        if own.contains(where: { $0.range(of: "메시지|메세지|보내|답글|댓글|message|reply|send|comment", options: [.regularExpression, .caseInsensitive]) != nil }) { return false }
        // 고르는 칸(AXComboBox)에서 누르는 Return 은 목록에서 하나를 고르는 것이다. 글을 써서 보내는 칸은 이 역할이 아니다.
        // Slack 의 검색 칸은 이름이 "질문"인 AXComboBox 로 읽혀 이름만으로는 알 수 없다.
        // 목록이나 표에 초점이 있을 때의 Return 은 그 줄을 여는 것이다(카카오톡의 대화 목록).
        if ["AXComboBox", "AXSearchField", "AXTable", "AXOutline", "AXList", "AXRow"].contains(focus.first ?? "") { return true }
        if own.contains("AXSearchField") { return true }
        // 여러 줄을 쓰는 칸은 글을 써서 보내는 칸이다. 대화방 이름에 든 낱말("맛집 찾기 모임") 때문에 묻지 않고 보내면 안 되니 이름으로는 가리지 않는다.
        if focus.first == "AXTextArea" { return false }
        return own.contains { $0.count <= 30 && $0.range(of: "검색|찾기|\\bsearch\\b|\\bfind\\b", options: [.regularExpression, .caseInsensitive]) != nil }
    }

    /// focus: 초점이 있는 칸과 바로 위 몇 겹의 역할과 이름. 검색 칸에서 누르는 Return 은 찾기이지 보내기가 아니다.
    static func key(_ combo: Set<String>, bundle: String, focus: [String] = []) -> String? {
        let enter = combo.contains("return") || combo.contains("enter")
        if enter, combo.contains("cmd") || combo.contains("ctrl") { return "보내기 단축키 누르기" }
        if enter, !combo.contains("shift"), isMessenger(bundle), !searching(focus) { return "메시지 보내기" }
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

    // 어느 프로그램에 넣든 글이 코드로 돌 수 있다. 프로그램 이름이 아니라 글의 꼴만 본다.
    // 낱말이 아니라 문법 꼴(호출 괄호가 붙은 이름, 명령 자리의 명령과 인자)이라 보통 글에는 거의 걸리지 않는다.
    // 홑 execute, exec, remove, delete, run 은 프로그램 자기 기능과 가를 수 없어 보지 않는다.
    private static func rxs(_ p: [String], loose: Bool = false) -> NSRegularExpression {
        try! NSRegularExpression(pattern: p.joined(separator: "|"), options: loose ? [.anchorsMatchLines, .caseInsensitive] : [.anchorsMatchLines])
    }
    /// 셸을 부르는 호출 꼴.
    private static let shellCall = rxs([
        #"\bos\s*\.\s*(system|popen|exec[lv]p?e?|spawn[lv]p?e?|posix_spawnp?|startfile|execute)\s*\("#,
        #"\bsubprocess\.\w|\b(from|import)\s+subprocess\b|\bfrom\s+os\s+import\s[^\n]{0,200}\b(system|popen|exec[lv]p?e?|spawn[lv]p?e?)\b"#,
        #"\bcreate_subprocess_(shell|exec)\s*\(|__import__\s*\(\s*["'](os|subprocess)["']\s*\)"#,
        // 다른 이름으로 들여온 os 는 들여오는 줄이 같은 글에 있을 때만 알아본다.
        #"\bimport\s+os\s+as\s+(?<alias>\w+)\b[\s\S]{0,4000}?\b\k<alias>\s*\.\s*(system|popen|exec[lv]p?e?|spawn[lv]p?e?)\s*\("#,
        #"\bio\s*\.\s*popen\s*\("#,
        #"\bchild_process\b|\b(execSync|spawnSync|execFileSync|execFile)\s*\("#,
        #"\b(doShellScript|callSystem)\s*\("#,
        #"(?i:\bdo\s+shell\s+script\b|\bdo\s+script\s+")"#,
        #"\b(Kernel|IO|Open3|Process)\s*\.\s*(system|popen[23]?e?|spawn|exec|capture[23]e?)\b|\bqx[({\[/]"#,
        // 괄호 붙은 홑 system 은 보통 글에도 있어, 인자가 따옴표 글이거나 이름 하나일 때만 본다.
        #"(?<![\w.:>$@])(shell_exec|popen|passthru|proc_open)\("#, #"(?<![\w.:>$@])system(\(\s*(["'`$]|[A-Za-z_]\w*\s*\))|\s+["'`])"#,
        // 서식 문자열의 홑 %x 는 보지 않는다.
        #"%x[({\[]"#,
        #"\bgetRuntime\s*\(\s*\)\s*\.\s*exec\s*\(|\bProcessBuilder\s*\(|\bexec\s*\.\s*Command\s*\("#,
    ])
    /// 셸을 다시 부르는 셸 줄. 스크립트의 호출 꼴이 아니라 셸 줄 자체라, 승인에는 쓰되 무조건 막기의 "셸 부르기 꼴"로는 세지 않는다.
    private static let reshell = rxs([
        #"(^|[\s;&|(`"',\[])(ba|z|da|k|fi)?sh["',\s]+-[a-z]*c\b"#, #"\|\s*(sudo\s+)?(ba|z|da|k|fi)?sh\b(?![ \t]*\|)"#, #"\bosascript\s+-"#,
        // 한 줄 전체가 백틱에 싼 명령인 것. 등호 뒤에 담는 백틱 글은 보통 글 담기와 가를 수 없어 보지 않는다.
        #"^[ \t]*`[^`\n]+`[ \t]*;?[ \t]*$"#,
    ])
    /// 파일이나 폴더를 지우는 꼴. 홑 removeItem 은 목록과 저장소의 자기 기능이라 파일 관리자 꼴만 본다.
    private static let fileDelete = rxs([
        #"\bos\s*\.\s*(remove|unlink|rmdir|removedirs)\s*\("#,
        #"\bshutil\s*\.\s*rmtree\b|\bfrom\s+shutil\s+import\s[^\n]{0,200}\brmtree\b|\bfrom\s+os\s+import\s[^\n]{0,200}\b(remove|unlink|rmdir|removedirs)\b"#,
        // 인자 없는 unlink 와 rmdir 은 경로 객체의 것이다. 인자가 있는 것은 프로그램 자기 객체의 떼기일 수 있어 보지 않는다.
        #"\.\s*(rmtree|unlinkSync|rmSync|rmdirSync)\s*\(|\.\s*(unlink|rmdir)\s*\(\s*(\)|missing_ok)"#,
        #"\bfs\s*\.\s*(promises\s*\.\s*)?(rm|rmdir|unlink)\s*\("#,
        #"(?<![\w.:>$@])(unlink|rmdir|rmSync|rmdirSync|unlinkSync)\("#,
        #"\b(File|Dir|Pathname)\s*\.\s*(delete|unlink|rmdir)\b|\bFileUtils\s*\.\s*(rm|remove)\w*"#,
        #"\b(File|Folder)\s*\([^)\n]*\)\s*\.\s*remove\s*\("#,
        #"FileManager[^\n]{0,80}\.\s*(removeItem|trashItem)\s*\(|\b(removeItem|trashItem)\s*\(\s*(at|atPath)\s*:"#,
        #"(?i:\bdelete\s+(POSIX\s+)?(file|folder|alias|disk item)s?\s*")"#,
        #"(?i:\btell\s+app(lication)?\b[\s\S]{0,2000}?\b(delete\s+\(?(every\s+|the\s+)?(POSIX\s+)?(file|folder|item|alias|disk item)s?\s*("|\(|of\b|whose\b|\d|$)|empty\s+(the\s+)?trash\b))"#,
    ])
    /// 명령 자리: 줄 머리, 명령을 잇는 글자 뒤, 명령을 받는 셸 말 뒤. 명령 앞에 경로가 붙어도 같다.
    private static let lead = #"|\$\(|\b(then|do|else|env|command|exec|nohup)[ \t])[ \t]*(/[\w./-]*/)?"#
    private static let spot = #"(^|[;&|(`]"# + lead
    /// 셸 명령 자체: 명령 자리의 지우는 명령 뒤에 옵션이나 경로 꼴 낱말이 오거나, 줄 전체가 그 명령과 낱말 하나일 때.
    private static let shellLine = rxs([
        spot + #"(rm|rmdir|unlink|srm|trash)[ \t]+(-[a-z]|["']|\S*[/~*$]|\S*\.[a-z0-9/*])"#,
        #"^[ \t]*(rm|rmdir|unlink|srm)[ \t]+[\x21-\x7e]+[ \t]*$"#,
        #"\bfind\s[^\n]{0,300}?\s-(delete\b|exec\s+(rm|unlink|srm)\b)|\bxargs\s+(-\S+\s+)*(rm|unlink|srm)\b"#,
    ], loose: true)
    /// 감춘 것을 풀어 돌리는 꼴. 둘이 한 글에 함께 있을 때만 본다.
    private static let unpacks = rxs([#"(?<![\w.])(eval|exec|loadstring|Function)\s*\("#])
    private static let unveils = rxs([#"base64|b64decode|fromCharCode|\batob\s*\(|\bchr\s*\(|unhexlify"#])

    // 승인으로도 풀리지 않는 명령의, 글 속에서 쓰는 판. 위의 command 는 빈칸으로만 갈린 줄을 보아 따옴표나 목록에 든 것을 놓친다.
    /// 인자 사이: 빈칸, 또는 목록 꼴의 따옴표와 쉼표.
    private static let gap = #"["',\s]+"#
    private static let roots = #"(/|~/?|\$HOME/?|\$\{HOME\}/?|/\*|~/\*|/(System|Library|Users|Applications|usr|bin|sbin|etc|var|private)/?)"#
    /// 한 낱말짜리 명령은 주석이나 문장 속 낱말과 섞이지 않게, 명령 자리(따옴표 바로 뒤도 든다)에 인자와 함께 있을 때만 본다.
    private static let quoted = #"(^|\\?["'`]|[;&|]"# + lead
    private static let hardWord = rxs([
        // 낱말로 시작하는 보통 문장과 섞이지 않게, 뒤에 흔한 이음 말이 오면 보지 않는다.
        quoted + #"(sudo|doas)([ \t]+(?!(is|are|was|isn't|can|cannot|will|should|must|may|and|or|to|not|does|has)\b)[\x21-\x7e]|["'][ \t]*,)"#,
        quoted + #"su[ \t]+(-|root\b)"#,
        quoted + #"(shutdown|reboot|halt|poweroff)([ \t]+([-+]|now[ \t]*($|[;&|"'`])|\d)|["'][ \t]*,[ \t]*["']([-+]|now\b|\d))"#,
        // 인자 없이 줄 전체가 그 낱말이면 셸 줄이다.
        #"^[ \t]*(/[\w./-]*/)?(shutdown|reboot|halt|poweroff)[ \t]*$"#,
    ], loose: true)
    /// 인자 없는 낱말 하나가 따옴표에 싸인 것은 값일 수 있다. 셸을 부르는 호출의 첫 인자일 때만 명령으로 본다.
    private static let hardArg = rxs([
        #"\b(system|popen[23]?|run|call|check_output|check_call|getoutput|exec\w*|spawn\w*|execute|doShellScript|callSystem|shell_exec|passthru|capture[23]e?|script)\s*\(?\s*\[?\s*\\?["'`](/[\w./-]*/)?(shutdown|reboot|halt|poweroff)\\?["'`]"#,
        // 호출 인자 안에서 명령을 잇는 글자 뒤에 놓여 닫는 따옴표로 끝나는 것도 명령이다. 호출 자리 안에서만 본다.
        #"[;&|][ \t]*(/[\w./-]*/)?(shutdown|reboot|halt|poweroff)[ \t]*\\?["'`]"#,
    ], loose: true)
    private static let hardLine = rxs([
        #"\bdiskutil"# + gap + "(erase|reformat|partition|zero|secureErase|randomDisk|apfs" + gap + "(delete|erase)|cs" + gap + "delete)",
        #"(^|[\s;&|(`"',\[])(mkfs|newfs)[\w.]*["',\s]"#, #"(^|[\s;&|(`"',\[])dd["',\s].{0,300}?of=/dev/"#, #">\s*/dev/r?disk"#,
        #"(^|[\s;&|(`"',\[])rm"# + gap + "(-[a-z-]*" + gap + ")*(-[a-z]*r[a-z]*|--recursive)" + gap + "(-[a-z-]*" + gap + ")*" + roots + #"(["',\s\]);]|$)"#,
        #"(^|[;&|(`]|\$\()[ \t]*rm[ \t]+["']"# + roots + #"["']"#,
        #"\bcsrutil["',\s]|\bspctl\s+--(master|global)-disable|\bfdesetup"# + gap + #"disable|\bnvram\s+[^-p\s]|(^|[\s"'])bless\s"#,
        #"\bdseditgroup\s.{0,200}?admin|\bdscl\s.{0,200}?(admin|passwd|-create|-delete)|\bvisudo\b|/etc/sudoers"#,
        #"\bch(mod|own)"# + gap + "(-[a-z]*" + gap + ")*-[a-z]*R[a-z]*" + #"["',\s].{0,200}?["',\s]/(System|Library|usr|bin|sbin|etc|var|private)?/?(["',\s\])]|$)"#,
        #"\blaunchctl"# + gap + "(reboot|bootout" + gap + #"system)|\bkillall"# + gap + #"(-\S+\s+)*(loginwindow|WindowServer)"#,
        #":\(\)\s*\{.{0,40}\|.{0,40}&\s*\}"#,
    ], loose: true)
    /// 지우는 호출의 과녁이 글자 그대로 루트, 홈, 시스템 폴더일 때.
    private static let rootDelete = rxs([
        #"\b(rmtree|removedirs|rm|rmSync|rmdir|rmdirSync|rm_rf|rm_r|remove_dir_all|removeItem|trashItem)\s*\(\s*(at\s*:\s*|atPath\s*:\s*)?(URL\s*\(\s*(fileURLWithPath|filePath)\s*:\s*)?"#
            + #"(["']"# + roots + #"["']|(os\s*\.\s*path\s*\.\s*)?expanduser\s*\(\s*["']~/?["']\s*\)|Path\s*\.\s*home\s*\(\s*\)|os\s*\.\s*homedir\s*\(\s*\)|NSHomeDirectory\s*\(\s*\))"#,
    ])
    /// 스크립트 말로 맥을 끄는 꼴.
    private static let powerScript = rxs([
        #"\btell\s+app(lication)?\s+(id\s+)?\\?"(System Events|Finder|loginwindow|com\.apple\.(systemevents|finder|loginwindow))\\?"\s*(to\s+|\n[\s\S]{0,300}?^\s*)(shut\s*down|restart|log\s*out)\b"#,
        #"Application\s*\(\s*["'](System Events|Finder|loginwindow)["']\s*\)[\s\S]{0,300}?\.\s*(shutDown|restart|logOut)\s*\("#,
        #"\baevt(rsdn|rrst|rlgo)\b"#,
    ], loose: true)
    private static let asAdmin = rxs([#"\bwith\s+administrator\s+privileges\b"#], loose: true)

    /// 셸을 부르는 호출이 글에서 차지한 자리들: 호출 꼴부터 그 괄호가 닫히는 데까지. 괄호 없이 쓰는 꼴은 그 줄 끝까지.
    private static func calls(_ t: String) -> [String] {
        let ns = t as NSString
        return shellCall.matches(in: t, range: NSRange(location: 0, length: ns.length)).prefix(40).map { m in
            // 맞춘 곳이 여는 괄호로 끝나면 그 괄호부터 센다. 여러 줄에 걸쳐 맞춘 꼴(들여오는 줄과 호출)은 호출이 있는 줄부터가 자리다.
            let last = NSMaxRange(m.range) - 1
            let from = ns.character(at: last) == 40 ? max(m.range.location, ns.lineRange(for: NSRange(location: last, length: 0)).location) : m.range.location
            var depth = 0, opened = false, end = ns.character(at: last) == 40 ? last : from
            let limit = min(ns.length, end + 4000)
            while end < limit {
                let c = ns.character(at: end)
                if c == 40 { depth += 1; opened = true } else if c == 41, opened { depth -= 1; if depth <= 0 { break } }
                else if c == 10, !opened, end >= NSMaxRange(m.range) { break }
                end += 1
            }
            return ns.substring(with: NSRange(location: from, length: min(end + 1, ns.length) - from))
        }
    }
    private static func hard(_ t: String) -> Bool { hit(hardWord, t) || hit(hardLine, t) }
    /// 값을 이름에 담는 줄. 막을 명령을 이름에 담아 셸 부르기에 넘기는 것을 알아본다.
    private static let assign = rxs([#"^[ \t]*(?:(?:local|var|let|const|set|my)[ \t]+)?\$?(\w+)[ \t]*(?:=|:=|[ \t]to[ \t])[^\n]{0,2000}"#])

    /// 보통 프로그램에서 무조건 막는 것은 셸을 부르는 호출의 인자 안에 든 것까지다. 승인이 아닌 막힘은 잘못 걸리면 사용자가 풀 길이 없다.
    /// 홑 명령 줄과, 한 글에 셸 부르기와 따로 떨어져 있는 명령은 막지 않고 아래 harshLine 으로 내려보내 전문과 함께 승인받는다.
    /// 이 테두리를 바꿀 때는 이 함수만 고친다.
    private static func banned(_ t: String) -> String? {
        let why = "시스템을 끄거나 지우거나 관리자 권한을 얻는 스크립트"
        if hit(powerScript, t) || hit(rootDelete, t) { return why }
        let spans = calls(t)
        guard !spans.isEmpty else { return nil }
        if hit(asAdmin, t) || spans.contains(where: { hard($0) || hit(hardArg, $0) }) { return why }
        let ns = t as NSString
        for m in assign.matches(in: t, range: NSRange(location: 0, length: ns.length)).prefix(200) where hard(ns.substring(with: m.range)) {
            let name = NSRegularExpression.escapedPattern(for: ns.substring(with: m.range(at: 1)))
            if spans.contains(where: { $0.range(of: #"[(,\[\s]\$?"# + name + #"\b"#, options: .regularExpression) != nil }) { return why }
        }
        return nil
    }
    /// 셸을 부르는 호출 밖에 그런 명령이 든 글. 승인 글이 무엇이 위험한지 말한다.
    static let harshLine = "시스템을 끄거나 지우거나 관리자 권한을 얻는 명령으로 보이는 글 입력"
    private static func risk(_ t: String) -> String? {
        if hit(shellCall, t) { return "스크립트로 셸 명령 실행" }
        if hard(t) { return harshLine }
        if hit(reshell, t) { return "스크립트로 셸 명령 실행" }
        if hit(fileDelete, t) { return "스크립트로 파일 지우기" }
        if hit(unpacks, t), hit(unveils, t) { return "감춘 코드를 풀어 돌리는 스크립트" }
        if hit(shellLine, t) { return "셸 명령으로 보이는 글 입력" }
        return nil
    }
    /// 넣을 글만으로, 아니면 칸 끝 200자와 이어서 본다. 이어야만 걸릴 때만 걸린 것으로 친다: 이미 코드가 적힌 칸에 딴 글을 넣을 때마다 걸리지 않게.
    private static func seam(_ text: String, _ already: String, _ find: (String) -> String?) -> (why: String, shown: String)? {
        if let why = find(text) { return (why, text) }
        let tail = String(already.suffix(200))
        guard !tail.isEmpty, find(tail) == nil, let why = find(tail + text) else { return nil }
        return (why, tail + text)
    }

    /// 넣을 글이 셸을 부르거나 파일을 지우는 꼴이면 까닭과 보여 줄 전문. already: 칸에 이미 든 글.
    static func script(text: String, already: String = "") -> (why: String, shown: String)? { seam(text, already, risk) }
    /// 스크립트를 거쳐도 승인으로 풀리지 않는 내용이면 까닭.
    static func forbidden(script text: String, already: String = "") -> String? { seam(text, already, banned)?.why }
    /// 한 묶음이 넣을 글들에 대한 같은 검사. 조각내어 넣는 것을 보려고 이은 글도 본다.
    static func forbidden(scripts texts: [String]) -> String? {
        texts.lazy.compactMap(banned).first ?? (texts.count > 1 ? banned(texts.joined()) : nil)
    }
    /// 한 묶음이 넣을 글들 가운데 전문을 보여 주고 승인받을 것. declared: 비서가 스크립트라고 알렸다. 그때는 무늬가 놓쳤어도 넣을 글 전부를 보인다.
    static func review(_ texts: [String], declared: Bool) -> (why: String, texts: [String])? {
        let typed = texts.filter { !$0.isEmpty }
        guard !typed.isEmpty else { return nil }
        let hits = typed.filter { risk($0) != nil }
        let joined = typed.count > 1 ? risk(typed.joined()) : nil
        if let why = hits.first.flatMap(risk) { return (why, declared ? typed : hits) }
        if let why = joined ?? (declared ? "스크립트 실행" : nil) { return (why, typed) }
        return nil
    }
    /// 한 묶음을 시작하기 전의 결정: 막거나, 승인을 묻거나(전문과 보여 준 글이 딸릴 수 있다), 그냥 지나간다. 막기가 먼저다.
    /// 비서가 스크립트라고 알렸는데 넣을 글이 없으면(실행 글쇠나 단추만 누르는 묶음) 전문 없이라도 묻는다. 한 겹만 걸려도 승인이다.
    enum Entry { case block(String), ask(what: String, said: Bool, detail: String?, shown: [String]), pass }
    static func entry(typed: [String], risky: String?, declared: Bool) -> Entry {
        if let why = forbidden(scripts: typed) { return .block(why) }
        let risk = risky.flatMap { $0.isEmpty ? nil : $0 }
        if let script = review(typed, declared: declared) {
            return .ask(what: risk ?? script.why, said: risk != nil, detail: fullText(script.texts), shown: script.texts)
        }
        if let risk { return .ask(what: risk, said: true, detail: nil, shown: []) }
        return declared ? .ask(what: "스크립트 실행", said: false, detail: nil, shown: []) : .pass
    }
    /// 승인 창에 보일 전문. 글 하나면 넣는 글 그대로다.
    static func fullText(_ texts: [String]) -> String {
        texts.count == 1 ? texts[0] : texts.enumerated().map { "[입력 \($0.offset + 1)]\n\($0.element)" }.joined(separator: "\n")
    }
    /// 승인 물음을 건너뛰어도 되는지. 전문이 딸린 물음은 그 전문을 이번 묶음에서 보여 준 적이 있을 때만 건너뛴다.
    /// 묶음이 이미 승인됐거나(cleared) 같은 글을 방금 승인받았어도(again) 안 보여 준 전문은 묻는다.
    static func skips(detail: String?, shown: [String], cleared: Bool, again: Bool) -> Bool {
        if let detail { return shown.contains(detail) }
        return cleared || again
    }
    /// 점검 실행의 거절 무늬에 맞출 글. 전문이 딸린 물음은 물음 글이 무엇이든 셸 낱말에 걸리게 한다.
    static func denyText(_ what: String, detail: String?) -> String { detail == nil ? what : "셸·삭제 스크립트 전문 승인: " + what }
    /// 전문이 딸린 물음을 열어 두는 초. 긴 글을 읽을 틈을 주되 끝없이 열어 두지 않는다.
    static func patience(_ count: Int) -> Double { min(300, 45 + Double(count / 12)) }
    static let boxLimit = 110.0
    /// 승인 창의 전문 칸 높이와, 칸을 넘는지. 줄이 접히는 것까지 넉넉히 세어, 숨은 줄이 있는데 없다고 하지 않게 한다.
    static func box(_ detail: String) -> (lines: Int, height: Double, over: Bool) {
        let lines = detail.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        let rows = lines.reduce(0) { $0 + max(1, ($1.reduce(0) { $0 + ($1.isASCII ? 1 : 2) } + 41) / 42) }
        let need = Double(rows) * 14 + 12
        return (lines.count, min(boxLimit, need), need > boxLimit)
    }
}
