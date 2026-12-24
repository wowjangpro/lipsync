import AppKit
import Carbon.HIToolbox
import SwiftUI

/// 단축키를 그림으로 보이는 데 쓰는 셈. 맥 키보드의 글쇠 자리와, 어떤 조합에서 어느 글쇠를 칠할지를 정한다. 화면은 모른다.
@MainActor
enum KeyPicture {
    struct Key: Identifiable {
        let id: String
        /// 글쇠의 폭. 보통 글쇠가 1 이다.
        var width: CGFloat = 1
        /// 조합 글쇠면 그 Carbon 값.
        var mod = 0
        /// 보통 글쇠면 Hands 가 부르는 이름.
        var name: String?
    }
    /// 한 줄의 폭. 모든 줄이 같아야 네모반듯하게 그려진다.
    static let span: CGFloat = 14.5

    private static func plain(_ names: [String]) -> [Key] { names.map { Key(id: $0, name: $0) } }
    private static func letters(_ s: String) -> [Key] { plain(s.map(String.init)) }

    static let rows: [[Key]] = [
        [Key(id: "esc", width: 1.5, name: "esc")] + plain((1...12).map { "f\($0)" }) + [Key(id: "power")],
        letters("`1234567890-=") + [Key(id: "delete", width: 1.5, name: "delete")],
        [Key(id: "tab", width: 1.5, name: "tab")] + letters("qwertyuiop[]\\"),
        [Key(id: "caps", width: 1.75)] + letters("asdfghjkl;'") + [Key(id: "return", width: 1.75, name: "return")],
        // 조합 글쇠는 왼쪽 것만 칠한다. 양쪽을 다 칠하면 둘 다 눌러야 하는 것처럼 보인다.
        [Key(id: "shift", width: 2.25, mod: shiftKey)] + letters("zxcvbnm,./") + [Key(id: "shift-right", width: 2.25)],
        // 맥의 데스크톱 키보드처럼 스페이스 왼쪽은 control, option, command 셋이다. 화살표는 따로 떨어져 있어 그리지 않는다.
        [Key(id: "control", width: 1.75, mod: controlKey), Key(id: "option", width: 1.25, mod: optionKey), Key(id: "command", width: 1.5, mod: cmdKey),
         Key(id: "space", width: 5.5, name: "space"),
         Key(id: "command-right", width: 1.5), Key(id: "option-right", width: 1.25), Key(id: "control-right", width: 1.75)],
    ]

    /// 글쇠 위에 적는 기호. 맥 키보드임을 알아보고 자리를 찾는 데 도움이 되는 것만 적는다.
    static func mark(_ id: String) -> String? {
        ["control": "⌃", "option": "⌥", "command": "⌘", "shift": "⇧", "return": "↩"][id.replacingOccurrences(of: "-right", with: "")]
    }

    /// 이 조합에서 칠할 글쇠들. 그림에 없는 글쇠(Home 같은 것)는 빠진다.
    static func lit(code: Int, mods: Int) -> Set<String> {
        let name = Hands.keyName(CGKeyCode(code))
        return Set(rows.joined().filter { ($0.mod != 0 && mods & $0.mod != 0) || ($0.name != nil && $0.name == name) }.map(\.id))
    }

    /// 그림 아래에 크게 적는 글쇠들. 기호와 글쇠에 적힌 이름을 함께 둔다.
    static func caps(code: Int, mods: Int) -> [(symbol: String, name: String)] {
        let m = [(controlKey, "⌃", "control"), (optionKey, "⌥", "option"), (shiftKey, "⇧", "shift"), (cmdKey, "⌘", "command")]
            .filter { mods & $0.0 != 0 }.map { (symbol: $0.1, name: $0.2) }
        let name = Hands.keyName(CGKeyCode(code)) ?? "글쇠 \(code)"
        let symbol = ["return": "↩", "delete": "⌫", "tab": "⇥", "up": "↑", "down": "↓", "left": "←", "right": "→"][name] ?? ""
        return m + [(symbol: symbol, name: name.count == 1 ? name.uppercased() : name)]
    }
}

/// 키보드 그림. 누를 글쇠만 분홍으로 칠한다. 눌렸을 때는 잠깐 더 밝게 빛난다.
struct KeyboardView: View {
    let code: Int, mods: Int
    var width: CGFloat = 264
    var pressed = false

    var body: some View {
        let gap: CGFloat = 2, unit = (width - 12) / KeyPicture.span
        let lit = KeyPicture.lit(code: code, mods: mods)
        VStack(spacing: gap) {
            ForEach(KeyPicture.rows.indices, id: \.self) { r in
                HStack(spacing: 0) {
                    ForEach(KeyPicture.rows[r]) { k in
                        let on = lit.contains(k.id)
                        RoundedRectangle(cornerRadius: 2.5)
                            .fill(on ? AnyShapeStyle(PhotoLips.pink) : AnyShapeStyle(Color.primary.opacity(0.14)))
                            .brightness(on && pressed ? 0.25 : 0)
                            .shadow(color: on ? PhotoLips.pink.opacity(pressed ? 1 : 0.5) : .clear, radius: pressed ? 6 : 2)
                            .frame(width: unit * k.width - gap, height: r == 0 ? unit * 0.55 : unit * 0.86)
                            .overlay {
                                if let mark = KeyPicture.mark(k.id) {
                                    Text(mark).font(.system(size: unit * 0.5, weight: .bold)).foregroundStyle(on ? .white : Color.primary.opacity(0.45))
                                }
                            }
                            .padding(.horizontal, gap / 2)
                    }
                }
            }
        }
        .padding(6)
        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.primary.opacity(0.14)))
        .animation(.easeOut(duration: 0.15), value: pressed)
        .accessibilityHidden(true)
    }
}

/// 누를 글쇠를 이름과 함께 크게 늘어놓은 줄.
struct KeyCaps: View {
    let code: Int, mods: Int
    var pressed = false

    var body: some View {
        let caps = KeyPicture.caps(code: code, mods: mods)
        HStack(spacing: 5) {
            ForEach(caps.indices, id: \.self) { i in
                if i > 0 { Text("+").font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary) }
                HStack(spacing: 4) {
                    if !caps[i].symbol.isEmpty { Text(caps[i].symbol).font(.system(size: 12, weight: .bold)) }
                    Text(caps[i].name).font(.system(size: 11, weight: .semibold))
                }
                .fixedSize()
                .padding(.horizontal, 7).frame(height: 24)
                .background(PhotoLips.pink.opacity(pressed ? 0.75 : 0.22), in: RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(PhotoLips.pink.opacity(0.8)))
            }
        }
        .animation(.easeOut(duration: 0.15), value: pressed)
        .accessibilityElement().accessibilityLabel("단축키 " + caps.map(\.name).joined(separator: ", "))
    }
}

/// 카드가 보이는 값.
@MainActor
final class PrimerModel: ObservableObject {
    enum Way { case talk, type }
    @Published var hot = Prefs.hotKey
    @Published var type = Prefs.typeKey
    /// 해 본 것.
    @Published var tried: Set<Way> = []
    /// 방금 단축키가 눌린 쪽.
    @Published var pressed: Way?
    /// 지금 듣고 있는지. 모르면 nil 이고, 그때는 어느 쪽도 짚지 않는다.
    @Published var hearing: Bool?
    var onClose: () -> Void = {}
    private var fade: Task<Void, Never>?

    func reload() { hot = Prefs.hotKey; type = Prefs.typeKey }

    func flash(_ way: Way) {
        pressed = way
        fade?.cancel()
        fade = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.7))
            if !Task.isCancelled { self?.pressed = nil }
        }
    }
}

/// 말로 시키기와 글로 시키기를 나란히 보이는 그림. 카드, 처음 설정, 설정의 안내가 같은 것을 쓴다.
struct PrimerView: View {
    @ObservedObject var model: PrimerModel
    var column: CGFloat = 272

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            way(.talk, icon: "mic.fill", title: Guide.talkTitle, rule: Guide.talkRule, on: "들음", off: "못 들음", offWorks: false, key: model.hot, other: Guide.talkOther)
            way(.type, icon: "keyboard.fill", title: Guide.typeTitle, rule: Guide.typeRule, on: "글 입력됨", off: "글 입력됨", offWorks: true, key: model.type, other: Guide.typeOther)
        }
    }

    private func way(_ way: PrimerModel.Way, icon: String, title: String, rule: String, on: String, off: String, offWorks: Bool,
                     key: (code: Int, mods: Int), other: String) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 13)).foregroundStyle(PhotoLips.pink)
                Text(title).font(.system(size: 14, weight: .bold))
                Spacer(minLength: 0)
                if model.tried.contains(way) {
                    Label("됐어요", systemImage: "checkmark.circle.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(.green)
                }
            }
            Text(rule).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                lips(lit: true, word: on, works: true)
                lips(lit: false, word: off, works: offWorks)
            }
            KeyboardView(code: key.code, mods: key.mods, width: column, pressed: model.pressed == way)
            KeyCaps(code: key.code, mods: key.mods, pressed: model.pressed == way)
            Text(other).font(.system(size: 11.5)).foregroundStyle(.secondary)
        }
        .frame(width: column, alignment: .leading)
    }

    /// 입술이 켜졌을 때와 꺼졌을 때 되는지. 색만으로 가르지 않게 글과 표시를 함께 둔다.
    private func lips(lit: Bool, word: String, works: Bool) -> some View {
        let w: CGFloat = 34
        return HStack(spacing: 7) {
            Color.clear.frame(width: w, height: w * PhotoLips.aspect * 1.32).overlay {
                PhotoLips(open: 0, lit: lit).frame(width: w + PhotoLips.margin * 2, height: w * PhotoLips.aspect * 1.32 + PhotoLips.margin * 2)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(lit ? "켜짐" : "꺼짐").font(.system(size: 10.5)).foregroundStyle(.secondary)
                HStack(spacing: 3) {
                    Image(systemName: works ? "checkmark" : "xmark").font(.system(size: 9, weight: .black)).foregroundStyle(works ? .green : .red)
                    Text(word).font(.system(size: 11.5, weight: .semibold))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).padding(.vertical, 6).frame(maxWidth: .infinity)
        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(model.hearing == lit ? PhotoLips.pink.opacity(0.9) : .clear, lineWidth: 1.5))
        .accessibilityElement().accessibilityLabel("입술이 \(lit ? "켜졌을" : "꺼졌을") 때: \(word)")
    }
}

/// 입술 아래에 뜨는 카드의 그림. 알약과 같은 결로 늘 어둡게 둔다.
struct PrimerCardView: View {
    @ObservedObject var model: PrimerModel
    static let margin: CGFloat = 14

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(Guide.primerTitle).font(.system(size: 16, weight: .bold))
            PrimerView(model: model)
            HStack {
                Text(model.tried.count == 2 ? "둘 다 해 보셨어요. 이제 편하게 시키세요." : Guide.primerTry)
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer()
                Button { model.onClose() } label: {
                    Text("알겠어요").font(.system(size: 12.5, weight: .bold)).foregroundStyle(.white)
                        .padding(.horizontal, 16).frame(height: 28)
                        .background(LinearGradient(colors: [PhotoLips.pink, Color(red: 0.55, green: 0.30, blue: 1.0)], startPoint: .leading, endPoint: .trailing), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .foregroundStyle(.white)
        .padding(18)
        // 읽는 글이 많아 알약보다 진하게 둔다.
        .background(.black.opacity(0.80), in: RoundedRectangle(cornerRadius: 16))
        .background { if PillLook.blur { BehindBlur().clipShape(RoundedRectangle(cornerRadius: 16)) } }
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.14)))
        .shadow(color: .black.opacity(0.4), radius: 7, y: 3)
        .padding(Self.margin)
        .fixedSize()
        .environment(\.colorScheme, .dark)
    }
}

/// 카드 창. 상태 바의 자식 창으로 붙어 함께 옮겨지고 숨는다. 글쇠는 받지 않으므로 글 칸의 초점을 뺏지 않는다.
@MainActor
final class PrimerCard {
    let model = PrimerModel()
    private let window: NSPanel
    private let panel: StatusPanel
    private var watch: NSObjectProtocol?
    private(set) var isShown = false
    /// 상태 바의 위 끝에서 카드까지. 그 사이에 입술과, 단축키로 열리는 글 칸이 들어간다.
    static let drop: CGFloat = 104

    init(panel: StatusPanel) {
        self.panel = panel
        window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.level = panel.level
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.collectionBehavior = panel.collectionBehavior
        window.becomesKeyOnlyIfNeeded = true
        window.contentView = NSHostingView(rootView: PrimerCardView(model: model))
        watch = NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if self?.isShown == true { self?.place() } }
        }
    }

    /// 눈에 보이는 카드의 네모(AppKit 좌표).
    var frame: CGRect { window.frame.insetBy(dx: PrimerCardView.margin, dy: PrimerCardView.margin) }
    var windowNumber: Int { window.windowNumber }

    /// 카드를 둘 자리. 입술 밑 가운데에 두고, 화면 옆으로 넘치면 안으로 당긴다.
    static func spot(panel: CGRect, size: CGSize, screen: CGRect) -> CGPoint {
        let x = min(max(panel.midX - size.width / 2, screen.minX + LipsHint.edge), screen.maxX - LipsHint.edge - size.width)
        return CGPoint(x: x, y: panel.maxY - drop - size.height)
    }

    private func place() {
        guard let view = window.contentView else { return }
        window.setContentSize(view.fittingSize)
        let mid = CGPoint(x: panel.frame.midX, y: panel.frame.maxY - 10)
        guard let screen = (NSScreen.screens.first { $0.frame.contains(mid) } ?? panel.screen ?? NSScreen.screens.first)?.visibleFrame else { return }
        let at = Self.spot(panel: panel.frame, size: frame.size, screen: screen)
        window.setFrameOrigin(CGPoint(x: at.x - PrimerCardView.margin, y: at.y - PrimerCardView.margin))
    }

    func set(_ shown: Bool) {
        guard shown != isShown else { return }
        isShown = shown
        if shown {
            model.reload()
            place()
            panel.addChildWindow(window, ordered: .above)
        } else {
            panel.removeChildWindow(window)
            window.orderOut(nil)
        }
    }
}
