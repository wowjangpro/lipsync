import Foundation

/// 입술 옆에 띄우는 "누르면 켜지고 꺼진다" 말풍선의 조건. 사건을 받아 지금 보일지 말지를 정한다.
/// 화면도 저장소도 모르고 값만 다룬다. 저장은 받은 함수 둘로만 한다.
struct LipsHint {
    /// 실행을 넘어 남는 값.
    struct Saved: Equatable {
        /// 입술을 눌러 봤다. 다시 뜨지 않는다.
        var done = false
        /// 말풍선이 뜬 실행의 수.
        var shows = 0
    }

    enum Event: Equatable {
        /// 앱이 떠서 입술이 자리를 잡았다.
        case launch
        /// 처음 설정 창이 열렸거나 닫혔다.
        case onboarding(open: Bool)
        case mode(PanelModel.Mode)
        /// 캐릭터를 보이거나 숨겼다.
        case character(shown: Bool)
        /// 사용자가 입술을 눌렀다.
        case pressed
    }

    /// 눌러 보지 않은 사람에게 말풍선이 뜨는 실행의 수.
    static let limit = 2

    /// 입술 네모와 말풍선 사이의 틈.
    static let gap: CGFloat = 4
    /// 화면 끝에서 띄우는 폭.
    static let edge: CGFloat = 8
    /// 알약이 입술 쪽으로 올라와 붙는 높이. 말풍선은 이만큼 위에서 끝난다.
    static let tuck: CGFloat = 12

    private let limit: Int
    private let write: (Saved) -> Void
    private var saved: Saved
    /// 이번 실행을 뜬 실행으로 이미 셌다.
    private var counted = false
    /// 비서가 일을 시작해 이번 실행에서는 접었다.
    private var folded = false
    private var launched = false
    private var onboarding = false
    private var character = true
    private var mode = PanelModel.Mode.off
    /// 지금 떠 있다.
    private(set) var showing = false

    init(limit: Int = LipsHint.limit, read: () -> Saved, write: @escaping (Saved) -> Void) {
        self.limit = limit
        self.write = write
        saved = read()
    }

    private static func resting(_ m: PanelModel.Mode) -> Bool { m == .off || m == .listening }

    /// 사건을 받아 사실을 고치고, 말풍선이 지금 보여야 하는지 돌려준다.
    mutating func handle(_ event: Event) -> Bool {
        switch event {
        case .launch: launched = true
        case .onboarding(let open): onboarding = open
        case .character(let shown): character = shown
        case .mode(let m):
            // 쉬다가 새 일로 들어갈 때만 접는다. 말하다가 일로 돌아오는 것은 같은 일이다.
            // 처음 설정 창이 떠 있는 동안 시켜 본 일은 세지 않는다.
            if launched, !onboarding, Self.resting(mode), m == .working { folded = true }
            mode = m
        case .pressed:
            if !saved.done {
                saved.done = true
                write(saved)
            }
        }
        let want = launched && !saved.done && !folded && (counted || saved.shows < limit)
            && !onboarding && character && Self.resting(mode)
        // 실행마다 처음 뜰 때 한 번만 센다.
        if want, !counted {
            counted = true
            saved.shows += 1
            write(saved)
        }
        showing = want
        return want
    }

    /// 말풍선을 둘 자리(AppKit 좌표)와 입술의 어느 쪽인지.
    /// 입술의 오른쪽 옆, 세로는 입술 가운데에 둔다. 오른쪽이 화면 끝에 닿으면 왼쪽으로 넘긴다.
    static func place(lips: CGRect, size: CGSize, screen: CGRect) -> (origin: CGPoint, left: Bool) {
        let left = lips.maxX + gap + size.width > screen.maxX - edge
        let x = left ? lips.minX - gap - size.width : lips.maxX + gap
        // 아래는 알약의 자리라 넘지 않고, 위는 화면 밖으로 나가지 않는다.
        let y = min(max(lips.midY - size.height / 2, lips.minY + tuck), min(lips.maxY, screen.maxY) - size.height)
        return (CGPoint(x: max(x, screen.minX + edge), y: y), left)
    }
}
