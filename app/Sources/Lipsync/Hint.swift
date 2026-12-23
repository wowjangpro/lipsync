import AppKit
import SwiftUI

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
        /// 입술 옆에 말풍선을 겹치지 않게 놓을 자리가 있거나 없다.
        case room(enough: Bool)
        /// 새 일이 시작됐다. 하던 일 도중의 덧말은 넘어오지 않는다.
        case task
    }

    /// 눌러 보지 않은 사람에게 말풍선이 뜨는 실행의 수.
    static let limit = 2

    /// 입술 네모와 말풍선 사이의 틈.
    static let gap: CGFloat = 4
    /// 화면 끝에서 띄우는 폭.
    static let edge: CGFloat = 8
    /// 말풍선의 아래 끝이 입술 그림의 아래 끝보다 이만큼은 위에 있게 한다. 알약이 입술 바로 밑까지 올라와 붙기 때문이다.
    /// 입술 그림의 세로 가운데에 놓은 한 줄 말풍선은 이 한계에 걸리지 않는다.
    static let tuck: CGFloat = 4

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
    /// 입술 옆에 겹치지 않게 놓을 자리가 있다. 알려 오지 않으면 있는 것으로 본다.
    private var room = true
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
            // 일 시작 사건이 주된 길이다. 사건 없이 상태만 올 때는 쉬다가 일로 들어갈 때만 접는다. 말하다가 일로 돌아오는 것은 같은 일이다.
            // 처음 설정 창이 떠 있는 동안 시켜 본 일은 세지 않는다.
            if launched, !onboarding, Self.resting(mode), m == .working { folded = true }
            mode = m
        case .room(let enough): room = enough
        case .task:
            // 일을 시작하면 그 실행에서는 접는다. 답을 읽는 중에 시작한 일도 같다.
            // 처음 설정 창이 떠 있는 동안 시켜 본 일은 세지 않는다.
            if launched, !onboarding { folded = true }
        case .pressed:
            if !saved.done {
                saved.done = true
                write(saved)
            }
        }
        let want = launched && !saved.done && !folded && (counted || saved.shows < limit)
            && !onboarding && character && room && Self.resting(mode)
        // 실행마다 처음 뜰 때 한 번만 센다.
        if want, !counted {
            counted = true
            saved.shows += 1
            write(saved)
        }
        showing = want
        return want
    }

    /// 입술의 오른쪽이나 왼쪽에 말풍선을 겹치지 않게 놓을 자리가 있는지.
    static func fits(lips: CGRect, size: CGSize, screen: CGRect) -> Bool {
        lips.maxX + gap + size.width <= screen.maxX - edge || lips.minX - gap - size.width >= screen.minX + edge
    }

    /// 말풍선을 둘 자리(AppKit 좌표)와 입술의 어느 쪽인지.
    /// 입술의 오른쪽 옆, 세로는 입술 가운데에 둔다. 오른쪽이 화면 끝에 닿으면 왼쪽으로 넘긴다.
    /// 어느 쪽에도 자리가 없으면 입술과 겹친다. 그때는 띄우지 않으므로 fits 가 참일 때만 부른다.
    static func place(lips: CGRect, size: CGSize, screen: CGRect) -> (origin: CGPoint, left: Bool) {
        let left = lips.maxX + gap + size.width > screen.maxX - edge
        let x = left ? lips.minX - gap - size.width : lips.maxX + gap
        // 아래는 알약의 자리라 넘지 않고, 위는 화면 밖으로 나가지 않는다.
        let y = min(max(lips.midY - size.height / 2, lips.minY + tuck), min(lips.maxY, screen.maxY) - size.height)
        return (CGPoint(x: max(x, screen.minX + edge), y: y), left)
    }
}

/// 말풍선의 테두리. 둥근 네모에 입술 쪽으로 작은 꼬리가 달린다.
struct HintShape: Shape {
    /// 말풍선이 입술의 왼쪽에 있다. 꼬리는 오른쪽에 달린다.
    var left = false
    static let tail: CGFloat = 6

    func path(in r: CGRect) -> Path {
        let body = CGRect(x: left ? r.minX : r.minX + Self.tail, y: r.minY, width: r.width - Self.tail, height: r.height)
        let tip = left ? r.maxX : r.minX, base = left ? body.maxX : body.minX
        var tail = Path()
        tail.move(to: CGPoint(x: base, y: r.midY - 5))
        tail.addLine(to: CGPoint(x: tip, y: r.midY))
        tail.addLine(to: CGPoint(x: base, y: r.midY + 5))
        tail.closeSubpath()
        return Path(roundedRect: body, cornerRadius: min(body.height / 2, 12)).union(tail)
    }
}

/// 입술 옆 말풍선의 그림. 알약과 같은 결로 둔다: 검은 반투명 바탕에 흰 글자, 늘 어두운 모양.
struct HintView: View {
    let text: String
    var left = false
    /// 말풍선 둘레에 비워 두는 폭. 그림자가 이 안에서 다 사라진다.
    static let margin: CGFloat = 10

    var body: some View {
        Text(text).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white).lineLimit(1).fixedSize()
            .padding(.vertical, 6)
            .padding(.leading, left ? 12 : 12 + HintShape.tail).padding(.trailing, left ? 12 + HintShape.tail : 12)
            .background(.black.opacity(PillLook.alpha), in: HintShape(left: left))
            .background { if PillLook.blur { BehindBlur().clipShape(HintShape(left: left)) } }
            .overlay(HintShape(left: left).stroke(.white.opacity(0.12)))
            .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
            .padding(Self.margin)
            .fixedSize()
            .environment(\.colorScheme, .dark)
            .accessibilityHidden(true)
    }
}

/// 입술 옆에 띄우는 말풍선 창. 마우스를 받지 않아 입술도 그 밑의 창도 그대로 눌린다.
/// 상태 바의 자식 창으로 붙어 상태 바가 옮겨지거나 숨겨지면 함께 간다. 뜨고 사라지는 때는 LipsHint 가 정한다.
@MainActor
final class HintBubble {
    private let window: NSWindow
    private let panel: StatusPanel
    private let text: String
    private var left = false
    private var watches: [NSObjectProtocol] = []
    private var announced = false
    private(set) var isShown = false
    /// 상태 바가 옮겨지거나 화면이 바뀔 때마다 자리가 있는지를 알린다. 말풍선이 감춰져 있어도 알린다.
    var onRoom: ((Bool) -> Void)?

    init(panel: StatusPanel, text: String = Guide.hint) {
        self.panel = panel
        self.text = text
        window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        window.level = panel.level
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.collectionBehavior = panel.collectionBehavior
        fill()
        // 상태 바가 비키거나 다른 모니터로 가면 다시 놓는다. 화면 끝에서는 반대쪽으로 넘어간다.
        for name in [NSWindow.didMoveNotification, NSWindow.didChangeScreenNotification] {
            watches.append(NotificationCenter.default.addObserver(forName: name, object: panel, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    // 자리가 없어 감춘 뒤 입술이 비켜 자리가 생기면 다시 떠야 하므로 감춰져 있어도 알린다.
                    self.onRoom?(self.hasRoom)
                    if self.isShown { self.place() }
                }
            })
        }
    }

    private func fill() {
        let host = NSHostingView(rootView: HintView(text: text, left: left))
        window.contentView = host
        window.setContentSize(host.fittingSize)
    }

    /// 눈에 보이는 말풍선의 네모(AppKit 좌표). 창은 그림자 여백만큼 더 크다.
    var frame: CGRect { window.frame.insetBy(dx: HintView.margin, dy: HintView.margin) }
    /// 입술의 왼쪽에 놓였는지.
    var isLeft: Bool { left }
    /// 말풍선 창의 번호. 점검에서 창 목록과 맞대 본다.
    var windowNumber: Int { window.windowNumber }

    /// 입술 가운데가 든 화면의 쓸 수 있는 네모.
    private func screen(of lips: CGRect) -> CGRect? {
        let mid = CGPoint(x: lips.midX, y: lips.midY)
        return (NSScreen.screens.first { $0.frame.contains(mid) } ?? panel.screen ?? NSScreen.screens.first)?.visibleFrame
    }

    /// 지금 입술 옆에 겹치지 않게 놓을 자리가 있는지. 놓을 때와 같은 화면으로 셈한다. 화면을 모르면 있는 것으로 본다.
    var hasRoom: Bool {
        let lips = StatusPanel.lips(in: panel.frame)
        guard let screen = screen(of: lips) else { return true }
        return LipsHint.fits(lips: lips, size: frame.size, screen: screen)
    }

    private func place() {
        let lips = StatusPanel.lips(in: panel.frame)
        guard let screen = screen(of: lips) else { return }
        let spot = LipsHint.place(lips: lips, size: frame.size, screen: screen)
        if spot.left != left {
            left = spot.left
            fill()
        }
        let origin = CGPoint(x: spot.origin.x - HintView.margin, y: spot.origin.y - HintView.margin)
        if window.frame.origin != origin { window.setFrameOrigin(origin) }
    }

    /// 보이거나 감춘다. 감출 때는 상태 바에서 뗀 뒤 감춘다. 자식 창인 채로 감추면 상태 바의 차례까지 건드릴 수 있다.
    func set(_ shown: Bool) {
        guard shown != isShown else { return }
        isShown = shown
        if shown {
            place()
            panel.addChildWindow(window, ordered: .above)
            // 화면을 읽어 주는 기능을 쓰는 사람에게는 같은 글을 한 번 읽어 준다.
            if !announced {
                announced = true
                NSAccessibility.post(element: panel, notification: .announcementRequested,
                                     userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
            }
        } else {
            panel.removeChildWindow(window)
            window.orderOut(nil)
        }
    }
}
