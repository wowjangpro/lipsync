import AVFoundation
import Foundation

/// 목소리 구분의 정확도를 재는 점검 도구 둘(--voice-record, --voice-bench)의 들머리.
/// 보통 실행과 갈린 길이다. 조작도 두뇌도 돌리지 않고, 어떤 길로든 exit 으로 끝난다.
@MainActor
enum VoiceTools {
    static let usage = """
    쓰는 법
      녹음: Lipsync --voice-record <녹음 폴더> --set <묶음 이름> --kind owner|ambient|mixed [--echo on|off] [--from <소리 파일이나 폴더>]...
        owner 는 주인만 말하는 묶음, ambient 는 주인은 말하지 않고 주변 소리만 있는 묶음, mixed 는 섞인 묶음.
        --from 이 없으면 마이크로 듣고 Ctrl-C 로 끝낸다. --echo 는 앱 설정의 스피커 소리 걸러내기와 같게 준다(기본 on).
        --from 을 주면 마이크와 스피커를 쓰지 않고 그 소리 파일을 차례로 흘려 넣는다(폴더면 그 안의 소리 파일을 이름순으로).
      분석: Lipsync --voice-bench <녹음 폴더> [--seed <수>] [--rounds <무작위 나눔 횟수>] [--self-check]
        결과는 <녹음 폴더>/bench-<시각> 폴더에 쓰고 같은 글을 찍는다.
        --self-check 는 분석하지 않고 셈을 점검한다. LIPSYNC_GUIDES 를 <녹음 폴더> 아래의 빈 폴더로 주면 앱의 실제 판정과도 견준다.
      녹음 폴더는 git 저장소 밖에 둔다. 녹음과 결과는 그 폴더에만 남기고 어디로도 보내지 않는다.
    """

    struct Options {
        var record: String?, bench: String?, set: String?, kind: String?, echo: String?
        var from: [String] = []
        var seed: UInt64 = 1
        var rounds = 200
        var selfCheck = false
    }

    /// 쓰는 법을 찍고 2 로 끝낸다.
    static func refuse(_ why: String) -> Never {
        print("할 수 없음: \(why)")
        print(usage)
        exit(2)
    }

    static func fail(_ why: String) -> Never {
        print("실패: \(why)")
        exit(1)
    }

    static func parse(_ args: [String]) -> Options {
        var o = Options()
        var seen: Set<String> = []
        var i = 0
        while i < args.count {
            let flag = args[i]
            if flag == "--self-check" { o.selfCheck = true; i += 1; continue }
            guard ["--voice-record", "--voice-bench", "--set", "--kind", "--from", "--echo", "--seed", "--rounds"].contains(flag) else { refuse("모르는 인자 \(flag)") }
            // 값이 있어야 할 자리에 다른 옵션 이름이 오면 값이 빠진 것이다.
            guard i + 1 < args.count, !args[i + 1].hasPrefix("--") else { refuse("\(flag) 뒤에 값이 없음") }
            if flag != "--from", !seen.insert(flag).inserted { refuse("\(flag) 를 두 번 줌") }
            let v = args[i + 1]
            switch flag {
            case "--voice-record": o.record = v
            case "--voice-bench": o.bench = v
            case "--set": o.set = v
            case "--kind": o.kind = v
            case "--from": o.from.append(v)
            case "--echo": o.echo = v
            case "--seed":
                guard let n = UInt64(v) else { refuse("--seed 는 0 이상의 정수") }
                o.seed = n
            default:
                guard let n = Int(v), n >= 0, n <= 100_000 else { refuse("--rounds 는 0 이상 100000 이하의 정수") }
                o.rounds = n
            }
            i += 2
        }
        return o
    }

    /// 이 자리나 그 위에 git 저장소가 있으면 그 폴더. worktree 에서는 .git 이 폴더가 아니라 파일이다.
    static func repo(above url: URL) -> URL? {
        var u = real(url)
        while true {
            if FileManager.default.fileExists(atPath: u.appending(path: ".git").path) { return u }
            let up = u.deletingLastPathComponent()
            if up.path == u.path { return nil }
            u = up
        }
    }

    /// 상대 경로는 지금 폴더에 붙여 절대 경로로 바꾼 뒤 푼다. 그래야 위로 올라가는 되풀이가 뿌리(/)에서 끝난다.
    static func real(_ url: URL) -> URL { url.absoluteURL.standardizedFileURL.resolvingSymlinksInPath() }

    static func run(_ args: [String]) async -> Never {
        let o = parse(args)
        // 녹음과 결과에는 다른 사람의 말이 들어갈 수 있다. 이 실행이 만드는 것은 모두 주인만 읽게 한다.
        umask(0o077)
        if o.record != nil, o.bench != nil { refuse("--voice-record 와 --voice-bench 는 함께 쓰지 않음") }
        let root = URL(filePath: o.record ?? o.bench ?? "")
        if let r = repo(above: root) { refuse("녹음 폴더가 git 저장소(\(r.path)) 안에 있음. 저장소 밖의 폴더를 준다") }
        if o.record != nil {
            if o.selfCheck || seen(args, ["--seed", "--rounds"]) { refuse("--seed, --rounds, --self-check 는 분석(--voice-bench)의 옵션") }
            await VoiceRecorder.run(root: root, o)
        }
        if seen(args, ["--set", "--kind", "--from", "--echo"]) { refuse("--set, --kind, --from, --echo 는 녹음(--voice-record)의 옵션") }
        await VoiceBench.run(root: root, o)
    }

    private static func seen(_ args: [String], _ flags: [String]) -> Bool { flags.contains(where: args.contains) }
}

/// 녹음 폴더에 남기는 글의 꼴. 녹음 도구가 쓰고 분석 도구가 읽는다.
enum ClipStore {
    /// 묶음의 종류. 묶음 폴더의 set.json.
    struct SetInfo: Codable { var kind: String }
    /// 실행 한 번(판). sessions.jsonl 의 한 줄.
    struct Session: Codable {
        var session: String
        var started: Double
        /// mic 또는 file.
        var mode: String
        /// 스피커 소리 걸러내기를 켜 달라고 했는지와 실제로 켜졌는지. 파일 방식에는 없다.
        var echoAsked: Bool?
        var echoOn: Bool?
        var sources: [String]
    }
    /// 말 덩어리 하나. clips.jsonl 의 한 줄.
    struct Clip: Codable {
        var file: String
        var session: String
        var index: Int
        var text: String
        var samples: Int
        var seconds: Double
        /// 덩어리를 넘겨받은 시각과 그때 마지막으로 목소리가 들린 시각(1970년부터의 초).
        var at: Double
        var lastVoice: Double
        /// 앞 마디 뒤 쉰 시간(초).
        var rest: Double?
        /// 파일 방식이면 흘려 넣은 원본 파일 이름.
        var source: String?
    }

    static let kinds = ["owner", "ambient", "mixed"]

    /// Ears.isFiller(Ears.swift, "말이 아닌 소리와 추임새") 의 사본. 그 함수가 private 이라 다시 적었다. 바뀌면 같이 고친다.
    /// 파일 끝에 남은 중간 글이 추임새였는지 가르는 데만 쓴다.
    static func looksFiller(_ s: String) -> Bool {
        let t = s.filter { $0.isLetter || $0.isNumber }
        return t.isEmpty || t.allSatisfy { "어음아흠으".contains($0) }
    }

    /// 묶음 이름으로 쓸 수 없는 까닭. 쓸 수 있으면 nil.
    static func setNameProblem(_ name: String) -> String? {
        if name.isEmpty { return "빈 이름" }
        if name.hasPrefix(".") { return "점으로 시작하는 이름(숨은 폴더가 됨)" }
        if name.hasPrefix("bench-") { return "bench- 로 시작하는 이름(분석 결과 폴더와 겹침)" }
        if name.contains(where: { $0 == "/" || $0 == ":" }) { return "폴더 구분 글자(/ 나 :)가 있음" }
        if name.contains(where: \.isWhitespace) { return "빈칸이나 탭이 있음(exclude.txt 와 clips.tsv 를 깨뜨림)" }
        return nil
    }

    private static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return e
    }

    static func write<T: Encodable>(_ value: T, to url: URL) throws {
        try encoder().encode(value).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// 한 줄을 파일 끝에 덧붙인다.
    static func append<T: Encodable>(_ value: T, to url: URL) throws {
        var line = try encoder().encode(value)
        line.append(0x0A)
        if !FileManager.default.fileExists(atPath: url.path) {
            guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw Failure("\(url.path) 을 만들지 못함") }
        }
        let h = try FileHandle(forWritingTo: url)
        defer { try? h.close() }
        try h.seekToEnd()
        try h.write(contentsOf: line)
    }

    /// 줄마다 하나씩 읽는다. 읽지 못한 줄의 수도 함께 준다.
    static func lines<T: Decodable>(_ type: T.Type, at url: URL) -> (rows: [T], broken: Int) {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return ([], 0) }
        var rows: [T] = [], broken = 0
        for line in text.split(separator: "\n") where !line.trimmingCharacters(in: .whitespaces).isEmpty {
            if let row = try? JSONDecoder().decode(T.self, from: Data(line.utf8)) { rows.append(row) } else { broken += 1 }
        }
        return (rows, broken)
    }

    static func makeFolder(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    /// 16kHz 한 채널 32비트 Float WAV 로 쓴다. 표본을 바꾸지 않고 담는다.
    static func writeSound(_ samples: [Float], to url: URL) throws {
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000.0, AVNumberOfChannelsKey: 1,
                                       AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
                                       AVLinearPCMIsNonInterleaved: false]
        let f = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        if !samples.isEmpty {
            guard let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(samples.count)), let to = b.floatChannelData else {
                throw Failure("소리를 담을 자리를 만들지 못함")
            }
            b.frameLength = AVAudioFrameCount(samples.count)
            samples.withUnsafeBufferPointer { to[0].update(from: $0.baseAddress!, count: samples.count) }
            try f.write(from: b)
        }
        f.close()
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// 녹음 도구가 남긴 소리를 그대로 읽는다. 16kHz 한 채널이 아니면 거절하고, 표본 속도를 바꾸는 변환기를 거치지 않는다.
    static func readSound(_ url: URL) throws -> [Float] {
        let f = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard f.fileFormat.sampleRate == 16000, f.fileFormat.channelCount == 1 else { throw Failure("16kHz 한 채널이 아닌 소리 파일: \(url.lastPathComponent)") }
        guard let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: 16384), let data = b.floatChannelData else { throw Failure("소리를 읽을 자리를 만들지 못함") }
        var samples: [Float] = []
        samples.reserveCapacity(Int(f.length))
        // 한 번의 읽기가 달라는 만큼 다 주지 않을 때가 있어, 끝에 닿을 때까지 읽는다.
        while f.framePosition < f.length {
            try f.read(into: b)
            guard b.frameLength > 0 else { break }
            samples.append(contentsOf: UnsafeBufferPointer(start: data[0], count: Int(b.frameLength)))
        }
        return samples
    }
}

/// 앱과 같은 듣기 경로(Ears)로 들은 말 덩어리마다 소리와 받아쓴 글을 묶음 폴더에 남긴다.
/// 자르는 규칙을 다시 짜지 않는다. Ears 가 onUtterance 로 넘길 때의 lastClip 을 읽기만 한다.
@MainActor
final class VoiceRecorder {
    private let folder: URL
    private let session: String
    private var index = 0
    /// 이 묶음에 쌓인 덩어리 수(예전 판 것 포함). 1초 이상과 1.5초 이상. 얼마나 모였는지 보이려는 것이고 판정에는 쓰이지 않는다.
    private var decidable = 0, enrollable = 0
    /// 지금 흘려 넣는 원본 파일.
    private var source: String?
    private var fromSource = 0
    /// 마지막으로 넘어온 덩어리 뒤에 받아쓰기가 낸 중간 글. 파일이 끝났는데 남아 있으면 마지막 말이 덩어리로 넘어오지 않은 것이다.
    private var leftover: String?
    /// 그 중간 글이 왔을 때의 lastClip. 그 뒤 lastClip 이 바뀌었는데 덩어리가 넘어오지 않았으면, Ears 가 마디를 잘라 놓고 추임새라 넘기지 않은 것이다(앱도 같다).
    private var clipAtLeftover: [Float] = []

    private init(folder: URL, session: String) {
        self.folder = folder
        self.session = session
    }

    private static var interrupt: DispatchSourceSignal?

    static func run(root: URL, _ o: VoiceTools.Options) async -> Never {
        guard let name = o.set, let kind = o.kind else { VoiceTools.refuse("--voice-record 에는 --set 과 --kind 가 있어야 함") }
        guard ClipStore.kinds.contains(kind) else { VoiceTools.refuse("--kind 는 owner, ambient, mixed 가운데 하나") }
        if let why = ClipStore.setNameProblem(name) { VoiceTools.refuse("묶음 이름 \"\(name)\": \(why)") }
        let echo: Bool
        switch o.echo {
        case nil, "on": echo = true
        case "off": echo = false
        default: VoiceTools.refuse("--echo 는 on 이나 off")
        }
        // 흘려 넣을 파일을 먼저 모두 정한다. 하나라도 없으면 아무것도 남기지 않고 끝낸다.
        var files: [URL] = []
        for path in o.from {
            let url = URL(filePath: path)
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else { VoiceTools.refuse("--from 의 \(path) 이 없음") }
            guard isFolder.boolValue else { files.append(url); continue }
            let inside = ((try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? [])
                .filter { ["wav", "aiff", "aif", "caf", "m4a", "mp3", "flac"].contains($0.pathExtension.lowercased()) }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            guard !inside.isEmpty else { VoiceTools.refuse("--from 의 폴더 \(path) 에 소리 파일이 없음") }
            files += inside
        }
        let folder = root.appending(path: name)
        let info = folder.appending(path: "set.json")
        do {
            if let data = try? Data(contentsOf: info) {
                guard let old = try? JSONDecoder().decode(ClipStore.SetInfo.self, from: data) else { VoiceTools.refuse("\(info.path) 을 읽지 못함") }
                guard old.kind == kind else { VoiceTools.refuse("묶음 \(name) 은 이미 \(old.kind) 로 녹음돼 있음. 종류가 다르면 다른 묶음 이름을 쓴다") }
            } else {
                try ClipStore.makeFolder(folder)
                try ClipStore.write(ClipStore.SetInfo(kind: kind), to: info)
            }
        } catch { VoiceTools.refuse("폴더를 만들지 못함: \(error.localizedDescription)") }

        let began = Date()
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyyMMdd-HHmmss-SSS"
        stamp.locale = Locale(identifier: "en_US_POSIX")
        let me = VoiceRecorder(folder: folder, session: stamp.string(from: began))
        for old in ClipStore.lines(ClipStore.Clip.self, at: folder.appending(path: "clips.jsonl")).rows {
            if old.samples >= 16000 { me.decidable += 1 }
            if old.samples >= 24000 { me.enrollable += 1 }
        }
        let ears = Ears()
        ears.onPartial = {
            me.leftover = $0
            me.clipAtLeftover = ears.lastClip
        }
        ears.onUtterance = { text, rest in me.keep(ears.lastClip, text: text, rest: rest, lastVoice: ears.lastVoice) }
        print("묶음 \(name) (\(kind)), 판 \(me.session), 폴더 \(folder.path)")
        print("이 묶음에 이미 있는 덩어리: 1초 이상 \(me.decidable)개, 1.5초 이상 \(me.enrollable)개")

        if files.isEmpty {
            ears.wantsEchoCancelling = echo
            do { try await ears.start() } catch { VoiceTools.fail("마이크를 켜지 못함: \(error.localizedDescription)") }
            do {
                try ClipStore.append(ClipStore.Session(session: me.session, started: began.timeIntervalSince1970, mode: "mic", echoAsked: echo, echoOn: ears.cancelsEcho, sources: []),
                                     to: folder.appending(path: "sessions.jsonl"))
            } catch { VoiceTools.fail("판의 기록을 남기지 못함: \(error.localizedDescription)") }
            print("마이크로 듣는 중. 스피커 소리 걸러내기: 요청 \(echo ? "켬" : "끔"), 실제 \(ears.cancelsEcho ? "켬" : "끔"). 끝내려면 Ctrl-C.")
            // 덩어리는 넘어올 때마다 파일로 남기므로 그냥 죽어도 잃는 것이 없다. Ctrl-C 는 요약을 찍고 마이크를 닫는다.
            signal(SIGINT, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
            source.setEventHandler {
                Task { @MainActor in
                    await ears.stop()
                    print("\n끝. 이 판에 남긴 덩어리 \(me.index)개. 이 묶음: 1초 이상 \(me.decidable)개, 1.5초 이상 \(me.enrollable)개")
                    exit(0)
                }
            }
            source.resume()
            interrupt = source
            while true { try? await Task.sleep(for: .seconds(3600)) }
        }

        if o.echo != nil { print("알림: 파일을 흘려 넣을 때는 마이크를 쓰지 않아 --echo 가 쓰이지 않음") }
        do {
            try ClipStore.append(ClipStore.Session(session: me.session, started: began.timeIntervalSince1970, mode: "file", echoAsked: nil, echoOn: nil, sources: files.map(\.lastPathComponent)),
                                 to: folder.appending(path: "sessions.jsonl"))
        } catch { VoiceTools.fail("판의 기록을 남기지 못함: \(error.localizedDescription)") }
        var empty: [String] = [], cut: [String] = [], filler: [String] = []
        for file in files {
            me.source = file.lastPathComponent
            me.fromSource = 0
            me.leftover = nil
            me.clipAtLeftover = ears.lastClip
            do { try await ears.play(file: file) } catch { VoiceTools.fail("\(file.lastPathComponent) 을 흘려 넣지 못함: \(error.localizedDescription)") }
            print("  \(file.lastPathComponent): 덩어리 \(me.fromSource)개")
            if me.fromSource == 0 { empty.append(file.lastPathComponent) }
            if let rest = me.leftover, !rest.isEmpty {
                // Ears 가 마디를 잘랐는데 onUtterance 를 부르지 않은 까닭은 둘이다. 추임새(앱도 넘기지 않음)이거나,
                // 파일이 끝나 듣기를 닫으며 마디를 넘기기 전에 멈춘 것(파일 방식에서만 생기는 빠짐). 남은 글로 가른다.
                if ears.lastClip != me.clipAtLeftover, ClipStore.looksFiller(rest) {
                    filler.append(file.lastPathComponent)
                    print("  알림: \(file.lastPathComponent) 의 마지막 소리는 Ears 가 추임새로 보고 넘기지 않음(앱도 같음): \"\(rest)\"")
                } else {
                    cut.append(file.lastPathComponent)
                    print("  알림: \(file.lastPathComponent) 의 마지막 말이 덩어리로 넘어오지 않음: \"\(rest)\"")
                }
            }
        }
        print("끝. 넣은 파일 \(files.count)개, 이 판에 남긴 덩어리 \(me.index)개. 이 묶음: 1초 이상 \(me.decidable)개, 1.5초 이상 \(me.enrollable)개")
        print("덩어리가 하나도 나오지 않은 파일: \(empty.isEmpty ? "없음" : empty.joined(separator: ", "))")
        print("마지막 말이 덩어리로 넘어오지 않은 파일: \(cut.isEmpty ? "없음" : cut.joined(separator: ", "))")
        print("마지막 소리를 Ears 가 추임새로 보고 넘기지 않은 파일: \(filler.isEmpty ? "없음" : filler.joined(separator: ", "))")
        exit(0)
    }

    /// 넘어온 덩어리 하나를 곧바로 남긴다. 특징은 여기서 뽑지 않는다(듣는 쪽의 순회를 막지 않으려고).
    private func keep(_ clip: [Float], text: String, rest: TimeInterval?, lastVoice: Date) {
        let took = Date()
        leftover = nil
        index += 1
        fromSource += 1
        let name = "\(session)-\(String(format: "%04d", index)).wav"
        let url = folder.appending(path: name)
        guard !FileManager.default.fileExists(atPath: url.path) else { VoiceTools.fail("\(url.path) 이 이미 있음. 덮어쓰지 않고 끝냄") }
        do {
            try ClipStore.writeSound(clip, to: url)
            // 분석 도구가 읽는 것과 같은 함수로 다시 읽어, 앱이 메모리에서 쓰던 값과 같은지 본다.
            let back = try ClipStore.readSound(url)
            guard back.count == clip.count, zip(back, clip).allSatisfy({ $0.bitPattern == $1.bitPattern }) else {
                VoiceTools.fail("\(name): 남긴 소리를 다시 읽으니 들은 소리와 다름 (표본 \(clip.count)개, 읽은 것 \(back.count)개)")
            }
            try ClipStore.append(ClipStore.Clip(file: name, session: session, index: index, text: text, samples: clip.count, seconds: Double(clip.count) / 16000,
                                                at: took.timeIntervalSince1970, lastVoice: lastVoice.timeIntervalSince1970, rest: rest, source: source),
                                 to: folder.appending(path: "clips.jsonl"))
        } catch { VoiceTools.fail("\(name) 을 남기지 못함: \(error.localizedDescription)") }
        if clip.count >= 16000 { decidable += 1 }
        if clip.count >= 24000 { enrollable += 1 }
        print(String(format: "#%04d %.2f초 \"%@\" | 이 묶음: 1초 이상 %d개, 1.5초 이상 %d개 (남기는 데 %.0fms)", index, Double(clip.count) / 16000, text, decidable, enrollable,
                     Date().timeIntervalSince(took) * 1000))
    }
}
