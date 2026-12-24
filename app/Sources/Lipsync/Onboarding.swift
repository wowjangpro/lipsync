import AppKit
import AVFoundation
import SwiftUI

/// 처음 설정의 상태. 첫 명령이 성공할 때까지 꼭 필요한 것만 다룬다.
@MainActor
final class OnboardingModel: ObservableObject {
    enum Step: Int, CaseIterable { case welcome, node, connect, permissions, tryIt, guide }
    /// 두뇌를 돌릴 Node.js 를 찾았는지.
    enum Node: Equatable { case looking, missing, found(String) }
    enum Link { case waiting, running, connected, failed(String) }
    enum Permission: String, CaseIterable, Identifiable {
        case touch = "손쉬운 사용", screen = "화면 및 시스템 오디오 녹음", mic = "마이크"
        var id: String { rawValue }
        var why: String {
            switch self {
            case .touch: "마우스와 키보드를 대신 움직이고, 화면의 단추와 글자를 읽는 데 씁니다."
            case .screen: "지금 화면이 어떤 모습인지 보는 데 씁니다. 켠 뒤에는 앱을 한 번 다시 시작해야 합니다."
            case .mic: Guide.micWhy
            }
        }
        var pane: String {
            switch self {
            case .touch: "Privacy_Accessibility"
            case .screen: "Privacy_ScreenCapture"
            case .mic: "Privacy_Microphone"
            }
        }
        /// 시스템 설정에서 이 권한을 켜는 화면을 연다.
        func openSettings() {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
        }
        var granted: Bool {
            switch self {
            case .touch: AXIsProcessTrusted()
            case .screen: CGPreflightScreenCaptureAccess()
            case .mic: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
            }
        }
    }

    @Published var step = Step.welcome
    @Published var link = Link.waiting
    @Published private(set) var node = Node.looking
    /// 설치 명령이 어디까지 갔는지.
    @Published private(set) var install = Link.waiting
    /// 이번 설정에서 Node.js 가 없었던 적이 있다. 그때만 Node.js 단계를 보인다.
    @Published private(set) var lackedNode = false
    @Published var granted: [Permission: Bool] = [:]
    /// 화면 기록은 켜도 다시 시작하기 전에는 켜진 것으로 보이지 않는다.
    @Published var askedScreen = false
    @Published var tried = false
    /// 글 칸을 열어 봤다.
    @Published var typed = false
    @Published var heard = ""

    /// 로그인에 쓸 명령.
    var command: (path: String, args: [String]) = ("", [])
    /// Node.js 를 설치하는 명령.
    var nodeCommand: (path: String, args: [String]) = ("", [])
    var autostart = false
    var onToken: (String) -> Bool = { _ in false }
    var onPaste: () -> Void = {}
    var onListen: () -> Void = {}
    /// Node.js 를 찾았다.
    var onNode: () -> Void = {}
    var onRestart: () -> Void = {}
    var onFinish: () -> Void = {}
    private var poll: Timer?

    var allGranted: Bool { Permission.allCases.allSatisfy { granted[$0] == true } }

    func watchPermissions() {
        refresh()
        poll?.invalidate()
        poll = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
    }
    func stopWatching() { poll?.invalidate(); nodeWatch?.cancel() }

    private var nodeWatch: Task<Void, Never>?
    /// Node.js 를 찾을 때까지 2초마다 본다. 설치가 끝나면 사용자가 아무것도 누르지 않아도 알아차린다.
    func watchNode() {
        nodeWatch?.cancel()
        nodeWatch = Task { [weak self] in
            while !Task.isCancelled {
                // 설치된 것마다 판을 물어보느라 잠깐 걸린다. 화면을 멈추지 않게 따로 돌린다.
                let path = await Task.detached { Brain.node() }.value
                guard !Task.isCancelled, let self else { return }
                self.looked(path)
                if path != nil { return }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
    /// 찾아본 결과를 받는다. 없으면 nil.
    func looked(_ path: String?) {
        guard let path else {
            lackedNode = true
            if node != .missing { node = .missing }
            return
        }
        node = .found(path)
        onNode()
    }
    /// 진행 막대에 보일 단계. Node.js 가 처음부터 있으면 그 단계는 없다.
    var steps: [Step] { Step.allCases.filter { $0 != .node || lackedNode || step == .node } }
    /// 지나칠 단계. 아직 찾는 중이면 지나치지 않고 기다린다.
    private func skips(_ s: Step) -> Bool { if s == .node, case .found = node { true } else { false } }
    private func refresh() { for p in Permission.allCases where granted[p] != p.granted { granted[p] = p.granted } }

    func ask(_ p: Permission) {
        switch p {
        case .touch:
            _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        case .screen:
            askedScreen = true
            if !CGRequestScreenCaptureAccess() { open(p) }
        case .mic:
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                AVCaptureDevice.requestAccess(for: .audio) { _ in }
            } else {
                open(p)
            }
        }
    }
    func open(_ p: Permission) {
        p.openSettings()
    }

    /// 설치 터미널의 결과. 설치하다 다음 단계로 넘어가면 그 뒤에 끊긴 결과가 오므로, 지금 단계로 가리지 않고 로그인과 따로 받는다.
    func installed(_ o: LoginTerminal.Outcome) {
        switch o {
        case .started: install = .running
        // 정말 쓸 수 있는지는 찾아보고 정한다.
        case .installed: install = .connected; watchNode()
        case .failed(let why): install = .failed(why)
        case .token: break
        }
    }

    func outcome(_ o: LoginTerminal.Outcome) {
        switch o {
        case .started: link = .running
        case .token(let t): link = onToken(t) ? .connected : .failed("키체인에 저장하지 못했습니다.")
        case .failed(let why): link = .failed(why)
        case .installed: break
        }
    }

    func next() {
        guard let n = Step.allCases.first(where: { $0.rawValue > step.rawValue && !skips($0) }) else { return onFinish() }
        step = n
        if n == .permissions { watchPermissions() }
        if n == .tryIt { onListen() }
    }
    func back() { if let b = Step.allCases.last(where: { $0.rawValue < step.rawValue && !skips($0) }) { step = b } }
}

struct OnboardingView: View {
    @ObservedObject var model: OnboardingModel
    private let accent = Color(red: 0.93, green: 0.25, blue: 0.62)

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(model.steps, id: \.self) { s in
                    Capsule().fill(s.rawValue <= model.step.rawValue ? accent : Color.secondary.opacity(0.25)).frame(height: 4)
                }
            }
            .padding(.horizontal, 28).padding(.top, 20)
            Group {
                switch model.step {
                case .welcome: welcome
                case .node: node
                case .connect: connect
                case .permissions: permissions
                case .tryIt: tryIt
                case .guide: guide
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 28).padding(.top, 22)
            Divider()
            HStack {
                if model.step != .welcome { Button("이전") { model.back() } }
                Spacer()
                if let skip { Button(skip) { model.next() }.buttonStyle(.link) }
                Button(model.step == .guide ? "시작하기" : "다음") { model.next() }
                    .buttonStyle(.borderedProminent).tint(accent).disabled(!ready).keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 28).padding(.vertical, 14)
        }
        .frame(width: 720, height: 540)
    }

    /// 다음으로 넘어가도 되는지.
    private var ready: Bool {
        switch model.step {
        case .node: if case .found = model.node { true } else { false }
        case .connect: if case .connected = model.link { true } else { false }
        case .permissions: model.allGranted
        case .tryIt: model.tried
        default: true
        }
    }
    /// 막힌 단계에서 건너뛰는 길.
    private var skip: String? {
        switch model.step {
        case .node where model.node == .missing: "나중에 설치하기"
        case .permissions where !model.allGranted: "나중에 켜기"
        case .tryIt where !model.tried: "건너뛰기"
        default: nil
        }
    }

    private func title(_ t: String, _ sub: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(t).font(.system(size: 24, weight: .bold))
            Text(sub).font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 16)
    }

    private func row(_ icon: String, _ head: String, _ body: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.system(size: 18)).foregroundStyle(accent).frame(width: 26)
            VStack(alignment: .leading, spacing: 3) {
                Text(head).font(.system(size: 14, weight: .semibold))
                Text(body).font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 6)
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 16) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 84, height: 84)
                VStack(alignment: .leading, spacing: 4) {
                    Text("립싱크").font(.system(size: 30, weight: .bold))
                    Text("말하면 화면이 따라 움직입니다").font(.system(size: 14)).foregroundStyle(.secondary)
                }
            }
            .padding(.bottom, 20)
            row("mouth", "말로 시킵니다", "한국어로 말하면 화면을 보고 마우스와 키보드를 대신 움직입니다. 처음 보는 프로그램은 사용법을 찾아 익힙니다.")
            row("eye", "화면을 봅니다", "일하는 동안의 화면 그림과 글자가 Claude 로 전송됩니다. 보이고 싶지 않은 창은 \"이 창은 보지 마\"라고 하면 가립니다.")
            row("hand.raised", "위험한 일은 먼저 묻습니다", "보내기, 지우기, 결제처럼 되돌릴 수 없는 일은 승인을 받은 뒤에만 합니다.")
            row("lock", Guide.recordsHead, Guide.recordsBody)
        }
    }

    private var node: some View {
        VStack(alignment: .leading, spacing: 0) {
            title("Node.js 설치", Guide.nodeWhy)
            LoginTerminal(job: .node, command: model.nodeCommand, autostart: model.autostart) { model.installed($0) }
                .frame(height: 270)
                .padding(10)
                .background(Color(red: 0.07, green: 0.06, blue: 0.10))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.3)))
            HStack(spacing: 8) {
                switch (model.node, model.install) {
                case (.found, _):
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("Node.js 를 찾았습니다. 다음으로 넘어가세요.")
                case (.looking, _):
                    ProgressView().controlSize(.small)
                    Text("Node.js 를 찾는 중…").foregroundStyle(.secondary)
                case (.missing, .running), (.missing, .connected):
                    ProgressView().controlSize(.small)
                    Text("설치하는 중입니다.").foregroundStyle(.secondary)
                case (.missing, .failed(let why)):
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(why)
                case (.missing, .waiting):
                    Image(systemName: "return").foregroundStyle(.secondary)
                    Text("엔터를 눌러 시작하세요.").foregroundStyle(.secondary)
                }
                Spacer()
                // 직접 설치해도 앱이 알아차린다.
                Button("직접 내려받기…") { NSWorkspace.shared.open(Brain.nodePage) }.buttonStyle(.link).font(.system(size: 12))
            }
            .font(.system(size: 12.5)).padding(.top, 12)
        }
    }

    private var connect: some View {
        VStack(alignment: .leading, spacing: 0) {
            title("Claude 연결", "Claude 구독 계정으로 로그인합니다. 아래 창을 누르고 엔터를 치면 브라우저가 열립니다.")
            LoginTerminal(command: model.command, autostart: model.autostart) { model.outcome($0) }
                .frame(height: 290)
                .padding(10)
                .background(Color(red: 0.07, green: 0.06, blue: 0.10))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.3)))
            HStack(spacing: 8) {
                switch model.link {
                case .waiting:
                    Image(systemName: "return").foregroundStyle(.secondary)
                    Text("엔터를 눌러 시작하세요.").foregroundStyle(.secondary)
                case .running:
                    ProgressView().controlSize(.small)
                    Text("브라우저에서 로그인을 마치면 자동으로 이어집니다.").foregroundStyle(.secondary)
                case .connected:
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("토큰을 키체인에 저장했습니다.")
                case .failed(let why):
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(why)
                }
                Spacer()
                Button("직접 붙여 넣기…") { model.onPaste() }.buttonStyle(.link).font(.system(size: 12))
            }
            .font(.system(size: 12.5)).padding(.top, 12)
        }
    }

    private var permissions: some View {
        VStack(alignment: .leading, spacing: 0) {
            title("권한 켜기", "맥이 세 가지를 허락해야 일할 수 있습니다. 켜지면 초록색으로 바뀝니다.")
            ForEach(OnboardingModel.Permission.allCases) { p in
                let on = model.granted[p] == true
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 20))
                        .foregroundStyle(on ? Color.green : Color.secondary.opacity(0.5)).frame(width: 26)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(p.rawValue).font(.system(size: 14, weight: .semibold))
                        Text(p.why).font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if !on {
                        if p == .screen, model.askedScreen {
                            Button("다시 시작") { model.onRestart() }
                        }
                        Button(p == .screen && model.askedScreen ? "설정 열기" : "켜기") {
                            if p == .screen, model.askedScreen { model.open(p) } else { model.ask(p) }
                        }
                    }
                }
                .padding(.vertical, 10)
                Divider()
            }
        }
    }

    private var tryIt: some View {
        VStack(alignment: .leading, spacing: 0) {
            title("한번 말해 보세요", "지금 듣고 있습니다. 아래처럼 말하면 됩니다. 부르는 말은 필요 없습니다.")
            VStack(alignment: .leading, spacing: 10) {
                ForEach(["계산기 열어 줘", "12 곱하기 7 계산해 줘", "지금 화면에 뭐가 보여?"], id: \.self) { s in
                    HStack(spacing: 10) {
                        Image(systemName: "quote.opening").foregroundStyle(accent)
                        Text(s).font(.system(size: 16, weight: .medium))
                    }
                }
            }
            .padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.secondary.opacity(0.1)))
            HStack(spacing: 8) {
                if model.tried {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("잘 됩니다. 다음으로 넘어가세요.")
                } else {
                    Image(systemName: "waveform").foregroundStyle(accent)
                    Text(model.heard.isEmpty ? "듣는 중…" : "들은 말: \(model.heard)").foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .font(.system(size: 13)).padding(.top, 16)
            Text(Guide.lips)
                .font(.system(size: 12)).foregroundStyle(.secondary).padding(.top, 10)
            Divider().padding(.vertical, 14)
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("글로도 시켜 보세요").font(.system(size: 15, weight: .bold))
                    Text("이 단축키를 누르면 입술 아래에 글 칸이 열립니다. \(Guide.typeRule)")
                        .font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    KeyCaps(code: Prefs.typeKey.code, mods: Prefs.typeKey.mods, pressed: model.typed)
                    if model.typed {
                        Label("글 칸이 열렸습니다. 시킬 일을 쓰고 Return 을 누르세요.", systemImage: "checkmark.circle.fill")
                            .font(.system(size: 12.5)).foregroundStyle(.green)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                KeyboardView(code: Prefs.typeKey.code, mods: Prefs.typeKey.mods, width: 272, pressed: model.typed)
            }
        }
    }

    /// 마지막 단계는 안내 페이지다. 설정 창의 안내 칸과 같은 것을 그린다.
    private var guide: some View {
        VStack(alignment: .leading, spacing: 0) {
            title(Guide.title, Guide.revisit)
            ScrollView {
                GuideView().padding(.trailing, 14).padding(.bottom, 14)
            }
        }
    }
}

@MainActor
final class OnboardingWindow: NSWindow {
    let model: OnboardingModel
    init(model: OnboardingModel) {
        self.model = model
        super.init(contentRect: .init(x: 0, y: 0, width: 720, height: 540), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        title = "립싱크 처음 설정"
        titlebarAppearsTransparent = true
        isReleasedWhenClosed = false
        contentView = NSHostingView(rootView: OnboardingView(model: model))
        center()
    }

    /// 창을 닫는 것도 처음 설정을 마친 것으로 본다. 다음에 다시 뜨지 않는다.
    private var closed = false
    override func close() {
        super.close()
        guard !closed else { return }
        closed = true
        model.stopWatching()
        model.onFinish()
    }

    /// 화면을 그림으로 남긴다(점검용).
    func snapshot(to url: URL) {
        let p = Process()
        p.executableURL = URL(filePath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-o", "-l", String(windowNumber), url.path]
        try? p.run()
        p.waitUntilExit()
        // 화면이 잠겨 있으면 창을 찍지 못한다. 그때는 창이 스스로 그린 것을 남긴다.
        guard p.terminationStatus != 0, let v = contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
