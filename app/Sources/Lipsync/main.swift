import AVFoundation
import AppKit
import Carbon.HIToolbox
import SwiftUI

setvbuf(stdout, nil, _IOLBF, 0)
let arguments = Array(CommandLine.arguments.dropFirst())
func value(_ flag: String) -> String? {
    arguments.firstIndex(of: flag).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

if let path = value("--transcribe") {
    // 소리 파일을 마이크처럼 흘려 넣어 문장 나누기까지 확인한다.
    Task { @MainActor in
        let ears = Ears()
        let model = PanelModel()
        model.mode = .listening
        model.hearing = true
        let panel = StatusPanel(model: model, wave: ears.wave)
        panel.orderFrontRegardless()
        panel.place()
        let begin = Date()
        func at() -> String { String(format: "[%5.2f]", Date().timeIntervalSince(begin)) }
        ears.onPartial = { model.heard = $0; print(at(), "듣는 중:", $0) }
        ears.onUtterance = { text, rest in print(at(), "한 마디:", text, rest.map { String(format: "(앞 마디 뒤 %.1f초)", $0) } ?? "") }
        do { try await ears.play(file: URL(filePath: path)); exit(0) } catch { print(error.localizedDescription); exit(1) }
    }
    app.run()
} else if arguments.first == "--voice-check", arguments.count >= 5 {
    // 점검: 앞의 소리 파일 세 개로 목소리를 등록하고, 나머지 파일이 주인 목소리로 들리는지와 가리는 데 걸린 시간을 적는다.
    Task { @MainActor in
        let voice = Voice()
        voice.onLog = { print("  \($0)") }
        voice.start()
        for _ in 0..<600 where !voice.summary.ready { try? await Task.sleep(for: .milliseconds(100)) }
        guard voice.summary.ready else { print("목소리 구분 모델 준비 안 됨"); exit(1) }
        let files = Array(arguments.dropFirst())
        voice.enroll(true)
        do {
            for f in files.prefix(3) {
                let done = voice.enroll(try CheckSound.samples(f))
                print("등록 \(URL(filePath: f).lastPathComponent): 끝남 \(done), 받은 문장 \(voice.summary.enrolled.map(String.init) ?? "-"), 안내 '\(voice.summary.enrollNote)', 상태 \(voice.summary.mode)")
            }
            for f in files.dropFirst(3) {
                let all = try CheckSound.samples(f)
                // 말이 시작되고 1.5초까지만 들은 것으로 미리 가린다.
                let head = Array(all.prefix(24000))
                let t = Date()
                let who = voice.glance(head)
                let took = Date().timeIntervalSince(t) * 1000
                try? await Task.sleep(for: .milliseconds(450))
                print("\(URL(filePath: f).lastPathComponent): 미리 가림 \(who) (\(String(format: "%.0f", took))ms), 다 듣고 받아들임 \(voice.accepts(all, text: "시험"))")
            }
            // 같은 파일을 마이크처럼 실제 속도로 흘려 넣어, 말이 시작되고 얼마 만에 누구 목소리인지 가리는지 본다.
            let ears = Ears()
            for f in files.dropFirst(3) {
                var began: Date?, first: (Double, Voice.Who)?, verdicts: [String] = []
                let started = Date()
                ears.onPartial = { _ in
                    let b = began ?? Date()
                    began = b
                    let who = voice.glance(ears.recent(min(3, Date().timeIntervalSince(b) + 0.5)))
                    verdicts.append("\(who)")
                    if first == nil, who == .owner || who == .other { first = (Date().timeIntervalSince(started), who) }
                }
                ears.onUtterance = { _, _ in began = nil }
                try await ears.play(file: URL(filePath: f))
                let hold = verdicts.filter { $0 == "owner" || $0 == "undecided" }.count
                print("흘려 넣기 \(URL(filePath: f).lastPathComponent): 처음 가린 때 \(first.map { String(format: "%.1f초에 \($0.1)", $0.0) } ?? "가리지 못함"), 손을 멈추게 한 횟수 \(hold) / 들린 조각 \(verdicts.count) [\(verdicts.joined(separator: " "))]")
            }
        } catch { print("실패: \(error.localizedDescription)"); exit(1) }
        exit(0)
    }
    RunLoop.main.run()
} else if arguments.first == "--mix-check", arguments.count >= 3 {
    // 점검: 한 덩어리 안에서 목소리가 바뀌는 소리 파일을 마이크처럼 흘려 넣어, 조각과 조각별 판정, 두뇌로 넘어갈 글, 늘어난 시간을 적는다.
    // 인자: 상태(locked, boss, none, short), 기준 파일들, "--", 시험 파일들. 시험 파일 이름 끝에 "+"를 붙이면 그 말이 받아들여진 것으로 알린다.
    // "+" 뒤에 수를 붙이면 두뇌가 그 차례의 목소리를 지목한 것으로 알린다. 받아들임 없이 수만 알리려면 "-" 뒤에 수를 붙인다.
    // 맨 끝에 "~"를 붙이면 그 말의 판정을 다음 말이 들린 뒤에 알린다. 판정이 늦게 와도 그 말의 목소리에 묶이는지 본다.
    // short 는 첫 파일을 쉬는 중의 말로, 나머지를 일하는 중의 말로 넣으며 모두 받아들여진 것으로 알린다. 이름 끝에 "@"를 붙이면 비서의 이름을 부른 말로 넣는다("@+"처럼 받아들임 표시와 함께 쓸 수 있다).
    // none 과 short 의 기준 파일은 끝에 일을 시킨 목소리와의 거리를 찍는 데만 쓴다.
    // 시험 파일 자리에 "정지" 를 두면 거기서 일을 멈춘 것으로 친다: 멈출 때 묶일 기준 번호를 찍고, 앱과 같은 차례로 일하는 중을 끄고 일을 시킨 목소리를 잊는다(멈춘 일의 기준 표는 남음).
    // 되풀이: 시험 파일을 흘려 넣는 길은 마디 끊기가 벽시계와 받아쓰기의 때를 따라 판마다 달라질 수 있다. 목소리 모델은 같은 표본에 같은 값을 낸다.
    // 잰 폭: 사이에 0.3초 쉼이 든 섞임 파일이 5판 가운데 3판은 한 마디, 2판은 두 마디로 갈렸고, 마디 수가 같은 판끼리는 거리가 0.01~0.02 움직였다.
    // 시험 파일 옆에 .cuts 를 두면 받아쓰기와 벽시계를 건너뛰어 되풀이해도 같다. 폴더에 앞 판의 목소리 기록이 남아 있으면 그 기준에서 시작하므로 알린다.
    // 정지 뒤의 말마다 승인 확인 값(lastSpeaker), 멈춘 일의 기준마다의 목소리 사실, 두뇌로 실릴 지금 일의 기준 번호를 함께 찍는다(정지가 없으면 찍지 않아 앞의 줄은 그대로다).
    Task { @MainActor in
        guard let guides = ProcessInfo.processInfo.environment["LIPSYNC_GUIDES"], !guides.isEmpty else {
            // 주지 않으면 사용자의 목소리 설정을 덮어쓴다.
            print("LIPSYNC_GUIDES 로 시험용 폴더를 줘야 함"); exit(1)
        }
        let state = arguments[1]
        let rest = Array(arguments.dropFirst(2))
        let split = rest.firstIndex(of: "--") ?? rest.count
        let refs = Array(rest[..<split]), tests = Array(rest[min(split + 1, rest.count)...])
        guard ["locked", "boss", "none", "short"].contains(state), !tests.isEmpty else { print("상태는 locked, boss, none, short 가운데 하나, 시험 파일은 \"--\" 뒤에"); exit(1) }
        print("알림: 흘려 넣는 길은 마디 끊기가 벽시계와 받아쓰기의 때를 따라 판마다 달라질 수 있다(쉼 0.3초인 섞임 파일이 5판 가운데 한 마디 3판, 두 마디 2판). 시험 파일 옆에 .cuts 를 두면 되풀이해도 같다.")
        // 기록은 목소리 상태를 만들 때 읽히므로 그 전에 본다. 폴더는 지우지 않는다.
        if Voice.kept(in: URL(filePath: guides)) { print("알림: 이 폴더에 앞 판의 목소리 기록이 있어 그 기준이 남아 있다. 판마다 같은 데서 시작하려면 빈 폴더를 준다.") }
        let voice = Voice()
        voice.onLog = { print("    목소리: \($0)") }
        voice.start()
        for _ in 0..<600 where !voice.summary.ready { try? await Task.sleep(for: .milliseconds(100)) }
        guard voice.summary.ready else { print("목소리 구분 모델 준비 안 됨"); exit(1) }
        var uid = 0
        // 일이 시작됐는지. 받아들여진 말이 있은 뒤의 말은 일하는 중에 들린 것으로 넣는다.
        var working = false
        do {
            switch state {
            case "locked":
                guard refs.count >= 3 else { print("locked 는 기준 파일 셋이 필요함"); exit(1) }
                voice.enroll(true)
                for f in refs.prefix(3) { _ = voice.enroll(try CheckSound.samples(f)) }
                guard voice.summary.mode == "locked" else { print("등록 실패: \(voice.summary.enrollNote)"); exit(1) }
            case "boss":
                guard let f = refs.first else { print("boss 는 기준 파일 하나가 필요함"); exit(1) }
                // 쉬는 중의 말로 넣고 받아들여졌다고 알려 일을 시킨 목소리를 세운다.
                let ok = voice.accepts(try CheckSound.samples(f), text: "시험")
                uid += 1
                voice.mark(uid)
                voice.verdict(uid, heeded: true)
                working = true
                print("기준 세우기 \(URL(filePath: f).lastPathComponent): 넘김 \(ok)")
            default: break
            }
            print("상태 \(state) (\(voice.summary.mode)), 조각 설정 \(ProcessInfo.processInfo.environment["LIPSYNC_VOICE_PIECES"] ?? "켬")")
            let ears = Ears()
            // 다음 말이 들린 뒤로 미뤄 둔 판정.
            var held: [() -> Void] = []
            var stopped = false
            for name in tests {
                if name == "정지" {
                    let bound = voice.taskBase()
                    voice.taskEnded()
                    working = false
                    stopped = true
                    print("\n== 정지 (멈춘 일에 묶일 기준 번호 \(bound.map(String.init) ?? "없음"), 일하는 중을 끄고 일을 시킨 목소리를 잊음)")
                    continue
                }
                // 끝의 표시: "@"(이름을 부른 말) 뒤에 "+", "+수", "-수"가 올 수 있다.
                let tail = name.range(of: "@?(\\+[0-9]*|-[0-9]+)?~?$", options: .regularExpression).map { String(name[$0]) } ?? ""
                let named = tail.hasPrefix("@")
                let later = tail.hasSuffix("~")
                let sign = String(tail.dropFirst(named ? 1 : 0).dropLast(later ? 1 : 0))
                let heed = sign.hasPrefix("+") || state == "short"
                let picked = Int(sign.dropFirst())
                let path = String(name.dropLast(tail.count))
                print("\n== \(URL(filePath: path).lastPathComponent)\(heed ? " (받아들임 알림)" : "")\(picked.map { " (지목 \($0))" } ?? "")\(named ? " (이름을 부른 말)" : "")")
                @MainActor func hear(_ heard: String, clip: [Float], pieces: [Ears.Piece], late: Double) {
                    let text = named ? Prefs.callName + " " + heard : heard
                    print(String(format: "  한 마디 (소리 끝난 뒤 %.2f초, 소리 %.2f초, 말소리 %.2f초): %@", late, Double(clip.count) / 16000, Double(Voice.voiced(clip[...]).count) / 16000, text))
                    for p in pieces {
                        print(String(format: "    조각 %.2f~%.2f초: %@", Double(p.from) / 16000, Double(p.to) / 16000, p.text))
                    }
                    let began = Date()
                    let ok = voice.accepts(clip, text: text, working: working, pieces: pieces)
                    let took = Date().timeIntervalSince(began) * 1000
                    for p in voice.heardParts {
                        print(String(format: "    판정 %@ (말소리 %.1f초, 거리 %@): %@", p.label, p.seconds, p.distance.map { String(format: "%.2f", $0) } ?? "-", p.text))
                    }
                    let t = voice.heardTally
                    print(String(format: "    통짜 거리 %@, 추출 통짜 %d번 조각 %d번, accepts %.0fms 가운데 조각 분석 %.0fms", t.whole.map { String(format: "%.2f", $0) } ?? "-", t.wholes, t.parts, took, t.ms))
                    print("    넘김 \(ok), 섞임 \(voice.heardMixed)")
                    if stopped {
                        let speaker = voice.lastSpeaker()
                        let facts = voice.stopFacts().sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value == .known ? "같음" : $0.value == .other ? "다름" : "가릴 수 없음")" }
                        print("    승인 확인 \(speaker == .known ? "known" : speaker == .other ? "other" : "unsure"), 멈춘 일 기준별 사실 [\(facts.joined(separator: " "))], 지금 일의 기준 번호 \(voice.taskBase().map(String.init) ?? "없음")")
                    }
                    print("    표기: \(voice.heardNote ?? "없음")")
                    print("    두뇌로 넘어갈 글: \(ok ? text + (voice.heardNote.map { "\n      voices: " + $0 } ?? "") : "(넘기지 않음)")")
                    guard ok else { return }
                    uid += 1
                    voice.mark(uid)
                    // 앞 말에서 미뤄 둔 판정은 이 말이 들린 뒤인 지금 알린다.
                    let due = held
                    held = []
                    due.forEach { $0() }
                    // 표시가 없는 말은 듣는 담당이 무시한 것으로 알린다.
                    let mine = uid
                    let tell = {
                        if later { print("    (말 \(mine) 의 판정을 지금 알림)") }
                        voice.verdict(mine, heeded: heed, picked: picked)
                        let v = voice.verdictTally
                        if v.parts > 0 { print(String(format: "    판정 알림에서 짧은 조각 추출 %d번, %.0fms", v.parts, v.ms)) }
                        if heed, state != "locked" { working = true }
                    }
                    if later { held.append(tell) } else { tell() }
                }
                // 시험 파일 옆에 "파일.cuts"(줄마다 "시작초|글")가 있으면 받아쓰기 대신 그 경계로 조각을 지어 파일 전체를 한 마디로 넣는다.
                // 받아쓰기가 만들어 주지 않는 조각 꼴을 점검하려는 것이다. 제품 경로는 이 길을 쓰지 않는다.
                if let cuts = try? String(contentsOfFile: path + ".cuts", encoding: .utf8) {
                    let clip = try CheckSound.samples(path)
                    let marks = cuts.split(separator: "\n").compactMap { line -> (Int, String)? in
                        let f = line.split(separator: "|", maxSplits: 1)
                        guard f.count == 2, let at = Double(f[0].trimmingCharacters(in: .whitespaces)) else { return nil }
                        return (min(clip.count, Int(at * 16000)), String(f[1]))
                    }
                    let pieces = marks.indices.map { Ears.Piece(text: marks[$0].1, from: marks[$0].0, to: $0 + 1 < marks.count ? marks[$0 + 1].0 : clip.count) }
                    print("  (받아쓰기 대신 주어진 경계로 조각을 지음)")
                    hear(marks.map(\.1).joined(), clip: clip, pieces: pieces, late: 0)
                } else {
                    ears.onUtterance = { heard, _ in hear(heard, clip: ears.lastClip, pieces: ears.lastPieces, late: Date().timeIntervalSince(ears.lastVoice)) }
                    try await ears.play(file: URL(filePath: path))
                }
            }
            held.forEach { $0() }
        } catch { print("실패: \(error.localizedDescription)"); exit(1) }
        // 일을 시킨 목소리가 누구인지를 기준 파일과의 거리로 보인다.
        if state != "locked" {
            for f in refs {
                let d = (try? CheckSound.samples(f)).flatMap { voice.bossDistance($0) }
                print("일을 시킨 목소리와 \(URL(filePath: f).lastPathComponent) 의 거리: \(d.map { String(format: "%.2f", $0) } ?? "기준 없음")")
            }
        }
        // 끝난 뒤 저장된 목소리 상태. 벡터 값은 찍지 않는다.
        let file = URL(filePath: guides).appending(path: "voice.json")
        if let d = try? Data(contentsOf: file), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            let groups = (j["groups"] as? [[String: Any]] ?? []).map { "들음 \($0["heard"] ?? 0) 시킴 \($0["asked"] ?? 0)" }
            print("\n저장된 상태: \(j["mode"] ?? "?"), 주인 \(j["owner"] == nil ? "없음" : "있음"), 무리 \(groups.count)가지 [\(groups.joined(separator: " / "))]")
        } else { print("\n저장된 상태: 파일 없음") }
        exit(0)
    }
    RunLoop.main.run()
} else if arguments.first == "--approve-check" {
    // 점검: 승인을 기다리는 중에 들린 말의 살림과 목소리 확인을 화면·마이크·스피커·두뇌 없이 몬다.
    // 소리 파일을 주면 앞의 세 개는 기준 목소리(주인 역)로 쓰고, 나머지를 상태마다 하나씩 넣어 목소리 판정과 승인 결과를 적는다.
    // 나머지 파일 앞에 known: other: unsure: 를 붙이면 기준 목소리가 선 상태에서 그 판정이 나오는지도 본다.
    // 파일 옆에 "파일.cuts"(줄마다 "시작초|글")가 있으면 그 경계로 조각을 지어 넘긴다. 한 덩어리 안에서 목소리가 바뀌는 말을 넣는 길이다.
    // mixed: 를 붙이면 섞인 덩어리로 보고, 어느 상태에서도 확인된 목소리가 되지 않는지(말로 승인되지 않는지) 본다.
    // heard: 를 붙이면 그 파일을 받아쓰기에 흘려 넣어, 나온 마디마다 받아쓰기가 지은 조각과 함께 넣는다(기준이 선 두 상태에서만). 받아쓴 글은 찍지 않는다.
    // 파일 자리에 "가.wav+나.wav" 처럼 + 로 이으면 0.4초 무음을 끼워 한 덩어리로 잇고, 이은 자리를 조각 경계로 삼는다. 소리 파일을 미리 이어 둘 필요가 없다.
    Task { @MainActor in
        var failed = 0, checked = 0
        func check(_ name: String, _ got: String, _ want: String) {
            checked += 1
            if got != want { failed += 1 }
            print("\(got == want ? "통과" : "실패") | \(name) | 기대 \(want) | 나온 것 \(got)")
        }
        func show(_ s: Approval.Step) -> String {
            switch s {
            case .drop: "버림"
            case .approve: "승인함"
            case .reject: "거절함"
            case .leave: "그대로 둠"
            case .guide(let first): first ? "안내하며 그대로 둠(처음)" : "안내하며 그대로 둠(또)"
            }
        }
        /// 할 일이 받는 쪽에 내주는 값 전부.
        func values(_ s: Approval.Step) -> String {
            "답 \(s.answer.map { $0 ? "승인" : "거절" } ?? "없음"), 비서에게 넘김 \(s.handsOver ? "예" : "아니오"), 안내 \(s.note == nil ? "없음" : s.note == Approval.guide ? "있음" : "다른 글"), 소리로 읽음 \(s.speaksNote ? "예" : "아니오"), 기록 \(s.log == nil ? "없음" : "있음")"
        }
        func word(_ ok: Bool?) -> String { ok.map { $0 ? "승인" : "거절" } ?? "모름" }
        /// 이 목소리의 말 하나가 들리고 감독의 판정이 이렇게 왔을 때 일어나는 일.
        func outcome(_ voice: Voice.Speaker, _ ok: Bool?) -> String {
            var a = Approval()
            a.opened()
            guard let t = a.heard(typed: false, spoken: true, mixed: { false }, last: { voice }) else { return "보내지 않음" }
            return show(a.judged(question: t.question, utterance: t.utterance, ok: ok))
        }

        print("== 할 일마다 받는 쪽이 하게 되는 것")
        for (step, want) in [(Approval.Step.approve, "답 승인, 비서에게 넘김 아니오, 안내 없음, 소리로 읽음 아니오, 기록 없음"),
                             (.reject, "답 거절, 비서에게 넘김 예, 안내 없음, 소리로 읽음 아니오, 기록 없음"),
                             (.leave, "답 없음, 비서에게 넘김 아니오, 안내 없음, 소리로 읽음 아니오, 기록 없음"),
                             (.drop, "답 없음, 비서에게 넘김 아니오, 안내 없음, 소리로 읽음 아니오, 기록 있음"),
                             (.guide(first: true), "답 없음, 비서에게 넘김 아니오, 안내 있음, 소리로 읽음 예, 기록 있음"),
                             (.guide(first: false), "답 없음, 비서에게 넘김 아니오, 안내 있음, 소리로 읽음 아니오, 기록 있음")] {
            check(show(step), values(step), want)
        }
        // 문(0.51)과 승인 확인(0.45) 사이의 거리로 말한 주인의 대답은 문은 지나도 승인 대답으로 보내지 않는다.
        do {
            // 특징을 받는 자리 판정에 합성 특징(2차원 단위 벡터, 거리 = 1 - cos)을 넣는다.
            let owner: [Float] = [1, 0], heard: [Float] = [0.52, (1 - 0.52 * 0.52).squareRoot()]
            check("승인을 기다리는 중 기준과 0.48 인 말", "\(Voice.ownerVerdict(owner: owner, print: heard, seconds: 2).take ? "문을 지남" : "문에서 버림"), \(outcome(Voice.heardSpeaker(base: owner, print: heard, mixed: false, unconfirmed: false), true))", "문을 지남, 보내지 않음")
        }
        do {
            // 승인 확인 자리를 그대로 부른다(점검 손잡이 checkHeard, 합성 특징). 2차원 단위 벡터라 거리 = 1 - cos.
            func unit(_ d: Float) -> [Float] { [1 - d, (1 - (1 - d) * (1 - d)).squareRoot()] }
            @MainActor func said(_ heard: Float, _ pieces: [Float] = []) -> String {
                let v = Voice(reading: false)
                v.checkHeard(owner: [1, 0], heard: unit(heard), pieces: pieces.map(unit))
                return "\(v.lastSpeaker())"
            }
            check("승인 확인 자리: 기준과 0.48 인 말", said(0.48), "other")
            check("승인 확인 자리: 기준과 0.30 인 말", said(0.30), "known")
            check("승인 확인 자리: 덩어리는 0.30, 조각 둘이 0.30 과 0.48", said(0.30, [0.30, 0.48]), "unsure")
            check("승인 확인 자리: 덩어리는 0.30, 조각 둘이 모두 0.30", said(0.30, [0.30, 0.30]), "known")
        }
        do {
            // 정지 뒤 목소리 사실(멈춘 일의 기준 표). 점검 손잡이와 합성 특징(2차원 단위 벡터, 거리 = 1 - cos)으로 본다.
            func unit(_ d: Float) -> [Float] { [1 - d, (1 - (1 - d) * (1 - d)).squareRoot()] }
            func word(_ s: Voice.Speaker?) -> String { s.map { $0 == .known ? "같음" : $0 == .other ? "다름" : "가릴 수 없음" } ?? "없음" }
            let base: [Float] = [1, 0]
            check("정지 뒤 사실: 일을 시킨 목소리 기준과 0.40·0.48", "\(word(Voice.stopFact(base: base, owner: false, print: unit(0.40), mixed: false))), \(word(Voice.stopFact(base: base, owner: false, print: unit(0.48), mixed: false)))", "같음, 다름")
            check("정지 뒤 사실: 주인 기준과 0.48·0.55", "\(word(Voice.stopFact(base: base, owner: true, print: unit(0.48), mixed: false))), \(word(Voice.stopFact(base: base, owner: true, print: unit(0.55), mixed: false)))", "같음, 다름")
            check("정지 뒤 사실: 특징 없음(짧음)과 섞인 덩어리", "\(word(Voice.stopFact(base: base, owner: false, print: nil, mixed: false))), \(word(Voice.stopFact(base: base, owner: false, print: unit(0.1), mixed: true)))", "가릴 수 없음, 가릴 수 없음")
            check("정지 뒤 사실을 싣는 꼴: 마이크 말의 빈 표, 글 칸", "\(Voice.heardField(spoken: true, facts: [:]) as? [String: String] == [:] ? "빈 표" : "다른 것"), \(Voice.heardField(spoken: false, facts: [1: .other]) as? String ?? "다른 것")", "빈 표, typed")
            @MainActor func table() -> String {
                let v = Voice(reading: false)
                v.checkWorking(boss: base, heard: unit(0.48))
                let k = v.taskBase()
                let held = v.checkHeld
                let first = v.stopFacts()
                let same = v.checkHeld.elementsEqual(held) { $0 == $1 }
                v.taskEnded()
                let after = v.stopFacts()
                let cleared = v.taskBase() == nil
                let soft = Voice(reading: false)
                soft.checkWorking(boss: base, soft: true, heard: nil)
                var keys: [Int] = []
                for _ in 0..<9 { v.checkWorking(boss: base, heard: nil); if let n = v.taskBase() { keys.append(n) } }
                let kept = v.stopFacts().keys.sorted()
                v.checkAge(2 * 60 * 60 + 1)
                let aged = v.stopFacts().isEmpty
                return "번호 \(k.map(String.init) ?? "없음") 사실 \(word(k.flatMap { first[$0] })), 바꾸지 않음 \(same), 일 끝난 뒤 표에 남음 \(k.map { after[$0] != nil } ?? false), 지금 기준 \(cleared ? "비움" : "남음"), 이름으로 선 기준 번호 \(soft.taskBase().map(String.init) ?? "없음"), 아홉째에 가장 오래된 것 빠짐 \(kept.count == 8 && !kept.contains(keys[0]) ? "예" : "아니오"), 2시간 지나 빠짐 \(aged ? "예" : "아니오")"
            }
            check("정지 뒤 기준 표", table(), "번호 1 사실 다름, 바꾸지 않음 true, 일 끝난 뒤 표에 남음 true, 지금 기준 비움, 이름으로 선 기준 번호 없음, 아홉째에 가장 오래된 것 빠짐 예, 2시간 지나 빠짐 예")
        }
        print("== 승인 살림 (값만 넣음)")
        for (voice, want) in [(Voice.Speaker.known, ["승인함", "거절함", "그대로 둠"]), (.unsure, ["안내하며 그대로 둠(처음)", "거절함", "그대로 둠"]), (.other, ["보내지 않음", "보내지 않음", "보내지 않음"])] {
            for (ok, w) in zip([true, false, nil] as [Bool?], want) { check("\(Approval.name(voice)) 의 말에 감독이 \(word(ok))", outcome(voice, ok), w) }
        }
        do {
            // 확인된 목소리가 되는 길: 글 칸에 넣은 말과, 마이크로 들은 말의 목소리가 기준과 가까울 때뿐이다.
            var a = Approval(), read = 0
            let last: () -> Voice.Speaker = { read += 1; return .known }
            check("물음이 없을 때 들린 말", a.heard(typed: true, spoken: false, mixed: { false }, last: last) == nil ? "보내지 않음" : "보냄", "보내지 않음")
            a.opened()
            let typed = a.heard(typed: true, spoken: false, mixed: { false }, last: last)
            check("글 칸에 넣은 말의 목소리", "\(typed.map { Approval.name($0.voice) } ?? "보내지 않음"), 목소리 읽음 \(read)번", "확인됨, 목소리 읽음 0번")
            let bare = a.heard(typed: false, spoken: false, mixed: { false }, last: last)
            check("표시 없이 넣은 말의 목소리", "\(bare.map { Approval.name($0.voice) } ?? "보내지 않음"), 목소리 읽음 \(read)번", "가릴 수 없음, 목소리 읽음 0번")
            let said = a.heard(typed: false, spoken: true, mixed: { false }, last: last)
            check("마이크로 들은 말의 목소리", "\(said.map { Approval.name($0.voice) } ?? "보내지 않음"), 목소리 읽음 \(read)번", "확인됨, 목소리 읽음 1번")
            check("표시 없이 넣은 말에 감독이 승인", bare.map { show(a.judged(question: $0.question, utterance: $0.utterance, ok: true)) } ?? "보내지 않음", "안내하며 그대로 둠(처음)")
            check("글 칸에 넣은 말에 감독이 승인", typed.map { show(a.judged(question: $0.question, utterance: $0.utterance, ok: true)) } ?? "보내지 않음", "승인함")
        }
        do {
            // 한 덩어리 안에서 목소리가 바뀐 말은 주인 목소리 조각이 있어도 가릴 수 없음이다. 섞임은 마이크로 들은 말일 때만 읽는다.
            var a = Approval(), looked = 0
            let mixed: () -> Bool = { looked += 1; return true }
            a.opened()
            let said = a.heard(typed: false, spoken: true, mixed: mixed, last: { .known })
            check("섞인 덩어리로 들린 말의 목소리(기준과 가까운 조각이 있음)", "\(said.map { Approval.name($0.voice) } ?? "보내지 않음"), 섞임 읽음 \(looked)번", "가릴 수 없음, 섞임 읽음 1번")
            check("섞인 덩어리로 들린 말에 감독이 승인", said.map { show(a.judged(question: $0.question, utterance: $0.utterance, ok: true)) } ?? "보내지 않음", "안내하며 그대로 둠(처음)")
            let other = a.heard(typed: false, spoken: true, mixed: mixed, last: { .other })
            check("섞인 덩어리로 들린 다른 목소리의 말은 그대로 보내지 않음(섞임을 읽지 않음)", "\(other.map { Approval.name($0.voice) } ?? "보내지 않음"), 섞임 읽음 \(looked)번", "보내지 않음, 섞임 읽음 1번")
            let unsure = a.heard(typed: false, spoken: true, mixed: mixed, last: { .unsure })
            check("섞인 덩어리로 들린 가릴 수 없는 말은 그대로(섞임을 읽지 않음)", "\(unsure.map { Approval.name($0.voice) } ?? "보내지 않음"), 섞임 읽음 \(looked)번", "가릴 수 없음, 섞임 읽음 1번")
            let typed = a.heard(typed: true, spoken: false, mixed: mixed, last: { .known })
            check("글 칸에 넣은 말은 섞임을 읽지 않음", "\(typed.map { Approval.name($0.voice) } ?? "보내지 않음"), 섞임 읽음 \(looked)번", "확인됨, 섞임 읽음 1번")
            let bare = a.heard(typed: false, spoken: false, mixed: mixed, last: { .known })
            check("표시 없이 넣은 말은 섞임을 읽지 않음", "\(bare.map { Approval.name($0.voice) } ?? "보내지 않음"), 섞임 읽음 \(looked)번", "가릴 수 없음, 섞임 읽음 1번")
            let plain = a.heard(typed: false, spoken: true, mixed: { false }, last: { .known })
            check("섞이지 않은 확인된 목소리의 승인", plain.map { show(a.judged(question: $0.question, utterance: $0.utterance, ok: true)) } ?? "보내지 않음", "승인함")
        }
        do {
            // 판정은 번호로 짝짓는다. 먼저 들린 말의 판정이 나중에 와도 섞이지 않는다.
            var a = Approval()
            a.opened()
            let first = a.heard(typed: false, spoken: true, mixed: { false }, last: { .unsure })!, second = a.heard(typed: false, spoken: true, mixed: { false }, last: { .known })!
            check("말 번호가 말마다 다름", first.utterance == second.utterance ? "같음" : "다름", "다름")
            check("뒤에 들린 확인된 목소리의 승인이 먼저 옴", show(a.judged(question: second.question, utterance: second.utterance, ok: true)), "승인함")
        }
        do {
            var a = Approval()
            a.opened()
            let first = a.heard(typed: false, spoken: true, mixed: { false }, last: { .unsure })!, second = a.heard(typed: false, spoken: true, mixed: { false }, last: { .known })!
            check("가릴 수 없는 목소리의 승인(이 물음에서 처음)", show(a.judged(question: first.question, utterance: first.utterance, ok: true)), "안내하며 그대로 둠(처음)")
            let third = a.heard(typed: false, spoken: true, mixed: { false }, last: { .unsure })!
            check("가릴 수 없는 목소리의 승인(같은 물음에서 또)", show(a.judged(question: third.question, utterance: third.utterance, ok: true)), "안내하며 그대로 둠(또)")
            check("같은 말의 판정이 한 번 더 옴", show(a.judged(question: first.question, utterance: first.utterance, ok: true)), "안내하며 그대로 둠(또)")
            check("확인된 목소리의 승인", show(a.judged(question: second.question, utterance: second.utterance, ok: true)), "승인함")
            check("이미 쓴 말 번호의 승인이 한 번 더 옴", show(a.judged(question: second.question, utterance: second.utterance, ok: true)), "안내하며 그대로 둠(또)")
            check("모르는 말 번호의 승인", show(a.judged(question: second.question, utterance: 9999, ok: true)), "안내하며 그대로 둠(또)")
            check("말 번호가 없는 승인", show(a.judged(question: second.question, utterance: nil, ok: true)), "안내하며 그대로 둠(또)")
            check("물음 번호가 없는 승인", show(a.judged(question: nil, utterance: second.utterance, ok: true)), "버림")
            check("물음 번호가 없는 거절", show(a.judged(question: nil, utterance: nil, ok: false)), "버림")
            check("없는 물음 번호의 승인", show(a.judged(question: second.question + 1, utterance: second.utterance, ok: true)), "버림")
        }
        do {
            // 앞 물음에서 확인된 목소리가 다음 물음에 남지 않는다.
            var a = Approval()
            a.opened()
            let old = a.heard(typed: false, spoken: true, mixed: { false }, last: { .known })!
            a.closed()
            check("물음이 닫힌 뒤에 온 승인", show(a.judged(question: old.question, utterance: old.utterance, ok: true)), "버림")
            check("물음이 닫힌 뒤에 온 거절", show(a.judged(question: old.question, utterance: old.utterance, ok: false)), "버림")
            a.opened()
            check("새 물음이 뜬 뒤 지난 물음 번호로 온 승인", show(a.judged(question: old.question, utterance: old.utterance, ok: true)), "버림")
            check("새 물음이 뜬 뒤 지난 물음 번호로 온 거절", show(a.judged(question: old.question, utterance: old.utterance, ok: false)), "버림")
            let fresh = a.heard(typed: false, spoken: true, mixed: { false }, last: { .unsure })!
            check("물음 번호가 물음마다 다름", fresh.question == old.question ? "같음" : "다름", "다름")
            check("말 번호를 물음이 바뀌어도 다시 쓰지 않음", fresh.utterance == old.utterance ? "다시 씀" : "다시 쓰지 않음", "다시 쓰지 않음")
            check("새 물음 번호에 앞 물음의 말 번호로 온 승인", show(a.judged(question: fresh.question, utterance: old.utterance, ok: true)), "안내하며 그대로 둠(처음)")
            a.closed()
            a.opened()
            let next = a.heard(typed: false, spoken: true, mixed: { false }, last: { .unsure })!
            check("다음 물음에서 가릴 수 없는 목소리의 승인(안내는 물음마다 처음부터)", show(a.judged(question: next.question, utterance: next.utterance, ok: true)), "안내하며 그대로 둠(처음)")
        }

        let files = Array(arguments.dropFirst())
        if files.count >= 4 {
            // 사용자의 목소리 설정을 덮어쓰지 않게, 시험용 폴더를 주었을 때만 소리 파일을 넣는다.
            let guides = ProcessInfo.processInfo.environment["LIPSYNC_GUIDES"] ?? ""
            guard !guides.isEmpty, URL(filePath: guides).standardizedFileURL.path != Brain.guides.standardizedFileURL.path else {
                print("LIPSYNC_GUIDES 에 시험용 빈 폴더를 주어야 소리 파일을 넣는다")
                exit(2)
            }
            let voice = Voice()
            voice.onLog = { print("  \($0)") }
            voice.start()
            for _ in 0..<600 where !voice.summary.ready { try? await Task.sleep(for: .milliseconds(100)) }
            guard voice.summary.ready else { print("목소리 구분 모델 준비 안 됨"); exit(1) }
            do {
                let base = try files.prefix(3).map { (URL(filePath: $0).lastPathComponent, try CheckSound.samples($0)) }
                let rest: [(name: String, want: Voice.Speaker?, mixed: Bool, clip: [Float], pieces: [Ears.Piece], heard: String?)] = try files.dropFirst(3).map { arg in
                    let want: Voice.Speaker? = arg.hasPrefix("known:") ? .known : arg.hasPrefix("other:") ? .other : arg.hasPrefix("unsure:") ? .unsure : nil
                    let mixed = arg.hasPrefix("mixed:")
                    let heard = arg.hasPrefix("heard:")
                    let path = want == nil && !mixed && !heard ? arg : String(arg[arg.index(after: arg.firstIndex(of: ":")!)...])
                    // + 로 이은 파일들은 무음을 끼워 한 덩어리로 잇고 이은 자리마다 조각을 짓는다.
                    let parts = path.split(separator: "+").map(String.init)
                    if parts.count > 1 {
                        var clip: [Float] = [], starts: [Int] = []
                        for (i, part) in parts.enumerated() {
                            if i > 0 { clip += Array(repeating: 0, count: 6400) }
                            let piece = try CheckSound.samples(part)
                            guard !piece.isEmpty else { throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: part]) }
                            starts.append(clip.count)
                            clip += piece
                        }
                        // 조각은 다음 조각이 시작하는 자리까지다(끼운 무음은 앞 조각에 든다. .cuts 와 같은 꼴).
                        let pieces = parts.indices.map { Ears.Piece(text: URL(filePath: parts[$0]).deletingPathExtension().lastPathComponent, from: starts[$0], to: $0 + 1 < starts.count ? starts[$0 + 1] : clip.count) }
                        return (parts.map { URL(filePath: $0).deletingPathExtension().lastPathComponent }.joined(separator: "+") + "(조각 \(pieces.count))", want, mixed, clip, pieces, nil)
                    }
                    let clip = try CheckSound.samples(path)
                    // 받아쓰기 대신 주어진 경계로 조각을 짓는다. --mix-check 와 같은 꼴이다.
                    var pieces: [Ears.Piece] = []
                    if let cuts = try? String(contentsOfFile: path + ".cuts", encoding: .utf8) {
                        let marks = cuts.split(separator: "\n").compactMap { line -> (Int, String)? in
                            let f = line.split(separator: "|", maxSplits: 1)
                            guard f.count == 2, let at = Double(f[0].trimmingCharacters(in: .whitespaces)) else { return nil }
                            return (min(clip.count, Int(at * 16000)), String(f[1]))
                        }
                        pieces = marks.indices.map { Ears.Piece(text: marks[$0].1, from: marks[$0].0, to: $0 + 1 < marks.count ? marks[$0 + 1].0 : clip.count) }
                    }
                    return (URL(filePath: path).lastPathComponent + (pieces.isEmpty ? "" : "(조각 \(pieces.count))"), want, mixed, clip, pieces, heard ? path : nil)
                }
                /// 승인을 기다리는 중에 이 소리가 들린 것처럼 넣고, 목소리 판정과 감독의 판정마다의 결과를 적는다. sure 면 기준이 선 상태라 붙여 준 기대와 견준다.
                @MainActor func hear(_ v: Voice, _ state: String, _ name: String, _ clip: [Float], pieces: [Ears.Piece] = [], want: Voice.Speaker?, mixed: Bool = false) {
                    // 승인을 기다리는 동안은 일하는 중으로 치지 않는다(Controller 의 working 은 물음이 떠 있으면 거짓). 승인을 기다리는 중으로 넣는다.
                    let heard = Date()
                    let passed = v.accepts(clip, text: pieces.isEmpty ? "시험" : pieces.map(\.text).joined(), working: false, pieces: pieces, asking: true)
                    let spent = Date().timeIntervalSince(heard) * 1000
                    let t = Date()
                    // Controller 와 같은 길로 목소리를 정한다.
                    var a = Approval()
                    a.opened()
                    let who = a.heard(typed: false, spoken: true, mixed: { v.heardMixed }, last: { v.lastSpeaker() })?.voice ?? .other
                    // 승인 대기 중의 조각 확인이 없었다면 어떻게 답했을지(점검용 비교).
                    var b = Approval()
                    b.opened()
                    let without = b.heard(typed: false, spoken: true, mixed: { v.heardMixed }, last: { v.lastSpeaker(pieces: false) })?.voice ?? .other
                    let took = Date().timeIntervalSince(t) * 1000
                    let results = ([true, false, nil] as [Bool?]).map { "\(word($0)) → \(outcome(who, $0))" }.joined(separator: ", ")
                    print(String(format: "%@ | %@ | %.2f초 | 넘겨받음 %@ | 섞임 %@ | 조각 확인 못함 %@ | 목소리 %@ (%.2fms) | accepts %.0fms 가운데 승인 대기 조각 확인 %.0fms | 조각 확인 없었으면 %@ | %@", state, name, Double(clip.count) / 16000, passed ? "예" : "아니오", v.heardMixed ? "예" : "아니오", v.heardUnconfirmed ? "예" : "아니오", Approval.name(who), took, spent, v.heardTally.ask, Approval.name(without), results))
                    // 조각을 따로 재느라 대답이 늦어지는 것은 1초 안이어야 한다.
                    check("\(state): \(name) 의 승인 대기 조각 확인이 1초 안", v.heardTally.ask < 1000 ? "1초 안" : String(format: "%.0fms", v.heardTally.ask), "1초 안")
                    if let want { check("\(state): \(name) 의 목소리", Approval.name(who), Approval.name(want)) }
                    if mixed { check("\(state): \(name) (섞인 덩어리) 의 목소리가 확인됨이 아님", who == .known ? "확인됨" : "확인되지 않음", "확인되지 않음") }
                    check("\(state): \(name) 은 확인된 목소리일 때만 승인", who != .known && outcome(who, true) == "승인함" ? "확인되지 않았는데 승인" : "맞음", "맞음")
                    // 한 덩어리 안에서 목소리가 바뀐 말은 주인 목소리 조각이 있어도 말로 승인하지 않는다.
                    check("\(state): \(name) 이 섞인 덩어리면 말로 승인하지 않음", v.heardMixed && outcome(who, true) == "승인함" ? "섞였는데 승인" : "맞음", "맞음")
                }
                /// heard: 파일이면 받아쓰기에 흘려 넣어 마디마다, 아니면 그대로 넣는다.
                @MainActor func feed(_ v: Voice, _ state: String, _ r: (name: String, want: Voice.Speaker?, mixed: Bool, clip: [Float], pieces: [Ears.Piece], heard: String?)) async throws {
                    guard let path = r.heard else { return hear(v, state, r.name, r.clip, pieces: r.pieces, want: r.want, mixed: r.mixed) }
                    let ears = Ears()
                    var got: [(clip: [Float], pieces: [Ears.Piece])] = []
                    ears.onUtterance = { _, _ in got.append((ears.lastClip, ears.lastPieces)) }
                    try await ears.play(file: URL(filePath: path))
                    for (i, g) in got.enumerated() { hear(v, state, "\(r.name)#\(i + 1)(조각 \(g.pieces.count))", g.clip, pieces: g.pieces, want: nil) }
                }
                var uid = 0
                @MainActor func began(_ v: Voice, _ clip: [Float], working: Bool, heeded: Bool?) {
                    _ = v.accepts(clip, text: "시험", working: working)
                    uid += 1
                    v.mark(uid)
                    if let heeded { v.verdict(uid, heeded: heeded) }
                }

                print("== 기준이 없는 상태 (익히는 중이고 일을 시킨 목소리가 없음)")
                _ = voice.handle(["action": "relearn"])
                voice.taskEnded()
                hear(voice, "기준 없음", base[0].0, base[0].1, want: .unsure)
                for r in rest where r.heard == nil { hear(voice, "기준 없음", r.name, r.clip, pieces: r.pieces, want: .unsure, mixed: r.mixed) }

                print("== 무른 기준만 있는 상태 (일하는 도중 받아들여진 말에서 선 기준)")
                // 앞 말이 가려지는 중에 일하는 도중 들린 말이 받아들여지면, 그 목소리가 무른 기준이 된다.
                began(voice, base[0].1, working: false, heeded: nil)
                began(voice, base[1].1, working: true, heeded: true)
                hear(voice, "무른 기준", base[2].0, base[2].1, want: .unsure)
                for r in rest where r.heard == nil { hear(voice, "무른 기준", r.name, r.clip, pieces: r.pieces, want: .unsure, mixed: r.mixed) }
                voice.verdict(uid - 1, heeded: false)
                voice.taskEnded()

                print("== 익히는 중이고 일을 시킨 목소리가 있는 상태 (\(base[0].0) 이 일을 시작한 말)")
                began(voice, base[0].1, working: false, heeded: true)
                hear(voice, "일을 시킨 목소리", base[1].0, base[1].1, want: nil)
                for r in rest { try await feed(voice, "일을 시킨 목소리", r) }
                _ = voice.accepts(base[1].1, text: "시험", working: false)
                voice.clear()
                check("일을 시킨 목소리: \(base[1].0) 을 넣은 뒤 목소리 없는 말이 들어옴", Approval.name(voice.lastSpeaker()), Approval.name(.unsure))
                voice.taskEnded()

                print("== 주인이 정해진 상태 (앞의 세 파일로 등록)")
                voice.enroll(true)
                for (n, c) in base { print("등록 \(n): 끝남 \(voice.enroll(c)), 상태 \(voice.summary.mode)") }
                check("주인 등록", voice.summary.mode, "locked")
                // 승인을 기다리는 중에 들린 말로 주인 목소리가 흐르는지 보인다. 등록 파일과 other: 파일의 주인 목소리와의 거리를 앞뒤로 찍는다(판정은 하지 않음).
                let watched = [(base[0].0, base[0].1)] + rest.filter { $0.want == .other && $0.heard == nil }.map { ($0.name, $0.clip) }
                let drift = { watched.map { w in "\(w.0) \(voice.ownerDistance(w.1).map { String(format: "%.2f", $0) } ?? "-")" }.joined(separator: ", ") }
                let before = drift()
                for r in rest { try await feed(voice, "주인 정해짐", r) }
                print("주인 목소리와의 거리, 이 상태의 말을 넣기 전: \(before)")
                print("주인 목소리와의 거리, 넣은 뒤: \(drift())")
                _ = voice.accepts(base[0].1, text: "시험", working: false)
                voice.clear()
                check("주인 정해짐: \(base[0].0) 을 넣은 뒤 목소리 없는 말이 들어옴", Approval.name(voice.lastSpeaker()), Approval.name(.unsure))

                print("== 목소리 구분 모델이 없는 상태 (주인은 남아 있음)")
                let cold = Voice()
                hear(cold, "모델 없음", base[0].0, base[0].1, want: .unsure)
                for r in rest where r.heard == nil { hear(cold, "모델 없음", r.name, r.clip, pieces: r.pieces, want: .unsure, mixed: r.mixed) }

                print("== 목소리 가리기를 꺼 둔 상태 (주인은 남아 있음)")
                _ = voice.handle(["action": "off"])
                hear(voice, "꺼 둠", base[0].0, base[0].1, want: .unsure)
                for r in rest where r.heard == nil { hear(voice, "꺼 둠", r.name, r.clip, pieces: r.pieces, want: .unsure, mixed: r.mixed) }
            } catch { print("실패: \(error.localizedDescription)"); exit(1) }
        } else if !files.isEmpty {
            print("소리 파일은 기준 목소리 셋과 넣어 볼 파일 하나 이상을 주어야 한다")
            exit(2)
        }
        print("점검 \(checked)개 가운데 실패 \(failed)개")
        exit(failed == 0 ? 0 : 1)
    }
    RunLoop.main.run()
} else if let path = value("--mic-test") {
    // 소리 파일을 스피커로 틀고, 마이크에 얼마나 남는지 소리 제거 전후로 비교한다. 녹음은 남기지 않는다.
    Task { @MainActor in
        do {
            for on in [false, true] {
                let ears = Ears()
                ears.wantsEchoCancelling = on
                var heard: [String] = []
                ears.onUtterance = { text, _ in heard.append(text) }
                try await ears.start()
                try await Task.sleep(for: .seconds(2))
                let quiet = await ears.measure(seconds: 1.5)
                let player = try Process.run(URL(filePath: "/usr/bin/afplay"), arguments: [path])
                try await Task.sleep(for: .seconds(1))
                let loud = await ears.measure(seconds: 6)
                while player.isRunning { try await Task.sleep(for: .milliseconds(100)) }
                try await Task.sleep(for: .seconds(2))
                await ears.stop()
                print(String(format: "소리 제거 %@(적용 %@): 조용할 때 %.1f dB, 재생 중 %.1f dB", on ? "켬" : "끔", ears.cancelsEcho ? "됨" : "안 됨", quiet, loud))
                print("  알아들은 말:", heard.isEmpty ? "없음" : heard.joined(separator: " | "))
            }
            exit(0)
        } catch { print(error.localizedDescription); exit(1) }
    }
    app.run()
} else if let dir = value("--onboarding-shots") {
    // 처음 설정의 화면을 단계마다 그림으로 남긴다. 로그인은 LIPSYNC_LOGIN_TEST 의 명령으로 대신하고, 아무것도 저장하지 않는다.
    Task { @MainActor in
        let m = OnboardingModel()
        m.command = (ProcessInfo.processInfo.environment["LIPSYNC_LOGIN_TEST"] ?? "", [])
        m.autostart = true
        // --no-node 를 주면 Node.js 가 없는 맥처럼 찍는다. 설치 명령은 LIPSYNC_NODE_TEST 의 것으로 대신한다.
        m.nodeCommand = (ProcessInfo.processInfo.environment["LIPSYNC_NODE_TEST"] ?? "", [ProcessInfo.processInfo.environment["LIPSYNC_NODE_TEST_DIR"] ?? ""])
        m.looked(arguments.contains("--no-node") ? nil : "/opt/homebrew/bin/node")
        m.onToken = { token in print("토큰을 읽음: 길이 \(token.count), 앞머리 \(token.prefix(13))"); return true }
        let w = OnboardingWindow(model: m)
        // --dark 를 주면 어두운 모양으로, 아니면 밝은 모양으로 찍는다. 시스템 설정은 건드리지 않는다.
        w.appearance = NSAppearance(named: arguments.contains("--dark") ? .darkAqua : .aqua)
        // 가려진 창은 터미널이 그리기를 쉰다. 찍는 동안에는 맨 앞에 둔다.
        w.level = .floating
        w.orderFrontRegardless()
        for step in m.steps {
            m.step = step
            if step == .permissions { m.watchPermissions() }
            if step == .tryIt { m.heard = "계산기 열어 줘" }
            try? await Task.sleep(for: .seconds(step == .connect || step == .node ? 5 : 0.8))
            if case .failed(let why) = m.link, step == .connect { print("로그인 실패:", why) }
            w.snapshot(to: URL(filePath: dir).appending(path: "\(step.rawValue + 1)-\(step).png"))
        }
        exit(0)
    }
    app.run()
} else if let dir = value("--settings-shots") {
    // 설정 창의 탭마다(안내 탭까지 일곱) 그림으로 남긴다. 자료는 LIPSYNC_GUIDES · LIPSYNC_HISTORY 의 것을 읽고, 아무것도 바꾸지 않는다.
    Task { @MainActor in
        let m = SettingsModel()
        m.readsToken = false
        let all = ["low", "medium", "high", "xhigh", "max"]
        let w = SettingsWindow(model: m)
        // --dark 를 주면 어두운 모양으로, 아니면 밝은 모양으로 찍는다. 시스템 설정은 건드리지 않는다.
        w.appearance = NSAppearance(named: arguments.contains("--dark") ? .darkAqua : .aqua)
        m.onReload = {
            m.choices = [.init(value: "claude-opus-5-6", name: "Default (recommended)", about: "Opus 5.6 · For complex work and everyday tasks", efforts: all),
                         .init(value: "claude-opus-5-6", name: "Opus 5.6", about: "For complex work and everyday tasks", efforts: all),
                         .init(value: "claude-fable-5-2", name: "Fable 5.2", about: "For your toughest challenges", efforts: all),
                         .init(value: "claude-sonnet-5-6", name: "Sonnet 5.6", about: "Most efficient for simpler tasks", efforts: all)]
            m.voice = .init(mode: "learning", asked: 12, need: 20, ready: true)
            m.skipped = [.init(id: 0, text: "그 보고서 파일 좀 지워 줘")]
            m.veils = [.init(key: "com.kakao.KakaoTalkMac", name: "카카오톡", whole: true)]
        }
        w.level = .floating
        w.orderFrontRegardless()
        m.reload()
        m.connected = true
        m.diagnose()
        try? await Task.sleep(for: .seconds(1.5))
        for (i, name) in ["general", "claude", "listening", "safety", "memory", "doctor", "guide"].enumerated() {
            m.tab = i
            try? await Task.sleep(for: .seconds(0.8))
            w.snapshot(to: URL(filePath: dir).appending(path: "\(i + 1)-\(name).png"))
        }
        exit(0)
    }
    app.run()
} else if arguments.first == "--follow-check", arguments.count >= 7 {
    // 움직이는 것 찾기 점검. 그림 a 의 (sx, sy) 둘레를 그림 b 의 (tx, ty) 에 옮겨 붙인 뒤, a 에서 본 것을 b 에서 찾는다.
    // tx 가 음수면 붙이지 않는다(사라진 경우).
    func load(_ path: String) -> CGImage? { NSImage(contentsOfFile: path)?.cgImage(forProposedRect: nil, context: nil, hints: nil) }
    let n = arguments[3...6].compactMap { Double($0) }.map { CGFloat($0) }
    guard let a = load(arguments[1]), let b = load(arguments[2]), n.count == 4 else { print("그림을 읽지 못함"); exit(1) }
    var target = b
    if n[2] >= 0, let sprite = a.cropping(to: CGRect(x: n[0] - 22, y: n[1] - 22, width: 44, height: 44)),
       let c = CGContext(data: nil, width: b.width, height: b.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
        c.draw(b, in: CGRect(x: 0, y: 0, width: b.width, height: b.height))
        c.draw(sprite, in: CGRect(x: n[2] - 22, y: CGFloat(b.height) - n[3] - 22, width: 44, height: 44))
        target = c.makeImage() ?? b
    }
    let began = Date()
    let hit = Lens.follow(a, target, from: CGPoint(x: n[0], y: n[1]), within: CGRect(x: 0, y: 0, width: b.width, height: b.height))
    let took = Date().timeIntervalSince(began) * 1000
    if let hit {
        let ok = Lens.trusts(hit)
        print(String(format: "찾은 자리 (%.0f, %.0f) 다름 %.1f 다른 곳 평균 %.1f 무늬 %.1f %@ %.0fms", hit.point.x, hit.point.y, hit.off, hit.rest, hit.detail, ok ? "누름" : "누르지 않음", took))
    } else { print("찾지 못함") }
    exit(0)
} else if arguments.first == "--takeover" {
    // 비서가 일하는 중에 사용자가 마우스를 가져가면 얼마나 기다리는지 잰다. 계산기 창의 숫자 표시 자리를 되풀이해 누른다.
    // 뒤에 move(옮기기만) · click(누르기) · reflex(빠른 반복 중에 옮기기) 를 준다. 기다릴 시간은 LIPSYNC_AWAY_SEC.
    let kind = arguments.count > 1 ? arguments[1] : "move"
    Task { @MainActor in
        let op = Operator()
        op.hands.watchUser()
        var steps: [String] = []
        op.onStep = { steps.append($0) }
        let calc = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.calculator")!
        _ = try? await NSWorkspace.shared.openApplication(at: calc, configuration: .init())
        try? await Task.sleep(for: .seconds(1.5))
        guard let win = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [])
            .first(where: { $0[kCGWindowOwnerName as String] as? String == "계산기" || $0[kCGWindowOwnerName as String] as? String == "Calculator" }),
              let b = win[kCGWindowBounds as String] as? [String: CGFloat] else { print("계산기 창을 찾지 못함"); exit(1) }
        // 숫자 표시 자리. 눌러도 아무 일도 일어나지 않는다.
        let target = CGPoint(x: b["X"]! + b["Width"]! / 2, y: b["Y"]! + 60)
        let k = Display.main.pointsPerPixel
        let was = CGEvent(source: nil)?.location ?? .zero
        let start = Date()
        func t() -> String { String(format: "%5.2f초", Date().timeIntervalSince(start)) }
        // 사용자 흉내: 표식 없는 입력을 보낸다. 마우스를 250pt 끌고 가서 멈춘다.
        var userDone = Date.distantFuture
        Task {
            try? await Task.sleep(for: .seconds(2.2))
            let src = CGEventSource(stateID: .hidSystemState)
            for i in 1...25 {
                let p = CGPoint(x: target.x + CGFloat(i) * 10, y: target.y + CGFloat(i) * 6)
                CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
                try? await Task.sleep(for: .milliseconds(16))
            }
            if kind == "click" {
                // 계산기 숫자 표시 자리의 다른 곳을 직접 누른다.
                let p = CGPoint(x: target.x + 70, y: target.y)
                for type in [CGEventType.leftMouseDown, .leftMouseUp] {
                    CGEvent(mouseEventSource: src, mouseType: type, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
                    try? await Task.sleep(for: .milliseconds(40))
                }
            }
            userDone = Date()
            print(t(), "사용자가 손을 멈춤")
        }
        // 마우스가 누를 자리로 되돌아간 때를 잰다.
        var back: Date?
        Task {
            while true {
                try? await Task.sleep(for: .milliseconds(15))
                guard userDone < Date(), back == nil, let at = CGEvent(source: nil)?.location else { continue }
                if hypot(at.x - target.x, at.y - target.y) < 12 { back = Date(); print(t(), "비서가 마우스를 도로 가져감") }
            }
        }
        for round in 1...40 where back == nil && Date().timeIntervalSince(start) < 40 {
            _ = try? await op.observe()
            do {
                let click: [String: Any] = ["action": "click", "x": target.x / k, "y": target.y / k]
                let r: Operator.Report
                if kind == "reflex" {
                    // 일어나지 않을 변화를 기다리게 해서 누르지는 않고 지켜보기만 하게 한다.
                    r = try await op.reflex(["seconds": 12, "rules": [["region": ["x": target.x / k - 20, "y": target.y / k - 10, "width": 40, "height": 20],
                                                                        "when": "change", "percent": 90, "click": ["x": target.x / k, "y": target.y / k]]]])
                } else {
                    r = try await op.act(["steps": [click, ["action": "wait", "ms": 500], click, ["action": "wait", "ms": 500]]])
                }
                print(t(), "묶음 \(round):", r.text.split(separator: "\n").prefix(4).joined(separator: " | ").prefix(260))
            } catch { print(t(), "묶음 \(round) 오류:", error.localizedDescription) }
        }
        let gap = back.map { $0.timeIntervalSince(userDone) }
        print(String(format: "결과: 손을 멈춘 뒤 %@ · 기다릴 시간 %.0f초", gap.map { String(format: "%.1f초 만에 도로 가져감", $0) } ?? "끝까지 가져가지 않음", Operator.awayLimit))
        print("알약 문구:", Set(steps).sorted().joined(separator: " / "))
        CGWarpMouseCursorPosition(was)
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.calculator").forEach { $0.terminate() }
        exit(0)
    }
    NSApplication.shared.setActivationPolicy(.accessory)
    NSApplication.shared.run()
} else if arguments.first == "--node" {
    // 어느 Node.js 를 고르는지 본다. 뒤에 폴더를 주면 그 폴더를 홈으로 여기고 찾는다.
    print(Brain.node(home: arguments.count > 1 ? URL(filePath: arguments[1]) : URL(filePath: NSHomeDirectory())) ?? "없음")
} else if arguments.first == "--guard" {
    // 막는 규칙만 확인한다: --guard click|text|key <글> <묶음 ID>
    // 지금 초점이 있는 칸의 역할과 이름을 찍는다: --guard focus <기다릴 초> [먼저 누를 글쇠 조합].
    if arguments[safe: 1] == "focus" {
        Task {
            try? await Task.sleep(for: .seconds(Double(arguments[safe: 2] ?? "") ?? 0))
            // 셋째 값으로 글쇠 조합을 주면 그것을 한 번 누른 뒤에 읽는다(검색 칸을 여는 단축키 등).
            if let keys = arguments[safe: 3] {
                try? await Hands().press(Hands.parse(keys))
                try? await Task.sleep(for: .seconds(1))
            }
            let labels = await Elements().focusLabels()
            print(labels.isEmpty ? "초점이 있는 칸을 읽지 못함" : labels.joined(separator: " | "))
            print(Guard.searching(labels) ? "검색 칸으로 봄" : "검색 칸으로 보지 않음")
            exit(0)
        }
        RunLoop.main.run()
    }
    let (kind, text, bundle) = (arguments[safe: 1] ?? "", arguments[safe: 2] ?? "", arguments[safe: 3] ?? "")
    func picked(_ i: Int) -> [String]? { arguments[safe: i] == "?" ? nil : [arguments[safe: i] ?? ""] }
    let why = switch kind {
    case "click": Guard.forbidden(click: [text], bundle: bundle)
    case "key": Guard.forbidden(key: Set(text.split(separator: "+").map(String.init)), bundle: bundle)
    // 승인을 묻는 글쇠인지: --guard ask-key <조합> <묶음> <초점 칸의 역할이나 이름>…
    case "ask-key": Guard.key(Set(text.split(separator: "+").map(String.init)), bundle: bundle, focus: Array(arguments.dropFirst(4)))
    // 비서를 부른 말로 보는지: --guard name <말> <이름>
    case "name": Phrases.callsMe(text, name: bundle) ? nil : "부른 말이 아님"
    // 명령과 코드 실행을 막는 규칙: 넷째 값은 그 자리를 품은 웹 영역의 주소("url:…")나 창의 제목("win:…").
    // 다섯째는 누르는 횟수(click) 또는 Finder 에서 골라 둔 항목 이름(key), 여섯째는 click 의 골라 둔 항목 이름. "?" 는 읽지 못한 것.
    case "code-click": Guard.code(click: [text], areas: [arguments[safe: 4] ?? ""], bundle: bundle, count: Int(arguments[safe: 5] ?? "") ?? 1, selection: picked(6))
    case "code-key": Guard.code(key: Set(text.split(separator: "+").map(String.init)), areas: [arguments[safe: 4] ?? ""], bundle: bundle, selection: picked(5))
    case "code-text": Guard.code(text: text, areas: [arguments[safe: 4] ?? ""], bundle: bundle)
    default: Guard.forbidden(text: text, bundle: bundle)
    }
    print(why.map { "차단: \($0)" } ?? "통과")
    exit(0)
} else if let path = value("--lips-shot") {
    // 입술이 벌어지는 단계와 꺼진 모습을 한 장에 그린다.
    MainActor.assumeIsolated {
        let row = HStack(spacing: 28) {
            ForEach([0, 0.5, 1] as [CGFloat], id: \.self) { LineLips(open: $0).frame(width: 150, height: 106) }
            LineLips(open: 0, orbit: 0.9).frame(width: 150, height: 106)
            LineLips(open: 0, off: true).frame(width: 150, height: 106)
            LineLips(open: 0).frame(width: 23, height: 16)
            LineLips(open: 0.7).frame(width: 23, height: 16)
            LineLips(open: 0, off: true).frame(width: 23, height: 16)
            ForEach([(0.0, true), (0.0, false), (0.55, false), (0.9, false)], id: \.0) { o, off in
                Image(nsImage: LipsOutline.menuImage(open: o, off: off)).renderingMode(.template).foregroundStyle(.white)
            }
        }
        .padding(40).background(Color(red: 0.10, green: 0.09, blue: 0.14))
        let r = ImageRenderer(content: row)
        r.scale = 2
        if let tiff = r.nsImage?.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(filePath: path))
        }
    }
    exit(0)
} else if let dir = value("--primer-live") {
    // 시키는 법 카드를 실제로 띄워 찍는다. 글 칸을 열어도 겹치지 않는지, 단추가 눌리는지 본다.
    Task { @MainActor in
        let m = PanelModel(), panel = StatusPanel(model: m, wave: Wave())
        m.onTyping = { panel.typing($0) }
        panel.place(); panel.orderFrontRegardless()
        let card = PrimerCard(panel: panel)
        card.model.hearing = false
        var closed = false
        card.model.onClose = { closed = true; card.set(false) }
        card.set(true)
        @MainActor func shot(_ name: String) async {
            try? await Task.sleep(for: .seconds(0.6))
            let f = card.frame.insetBy(dx: -20, dy: 0), top = NSScreen.screens.first?.frame.height ?? 0
            let t = Process()
            t.executableURL = URL(filePath: "/usr/sbin/screencapture")
            t.arguments = ["-x", "-R", "\(Int(f.minX)),\(Int(top - panel.frame.maxY)),\(Int(f.width)),\(Int(panel.frame.maxY - f.minY + 20))", "\(dir)/primer-\(name).png"]
            try? t.run(); t.waitUntilExit()
        }
        await shot("off")
        m.mode = .listening; m.hearing = true; card.model.hearing = true
        card.model.tried = [.talk, .type]; card.model.pressed = .type
        m.onTyping(true)
        await shot("typing")
        print("카드 \(card.frame), 입술과 글 칸 \(panel.solid), 겹침 \(card.frame.intersects(panel.solid)), 글쇠 받음 \(panel.isKeyWindow)")
        m.onTyping(false)
        // 단추의 자리: 카드의 오른쪽 아래.
        let top = NSScreen.screens.first?.frame.height ?? 0, was = CGEvent(source: nil)?.location ?? .zero
        let at = CGPoint(x: card.frame.maxX - 60, y: top - card.frame.minY - 32)
        let src = CGEventSource(stateID: .hidSystemState)
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            let e = CGEvent(mouseEventSource: src, mouseType: type, mouseCursorPosition: at, mouseButton: .left)
            e?.setIntegerValueField(.mouseEventClickState, value: 1)
            e?.post(tap: .cghidEventTap)
            try? await Task.sleep(for: .seconds(0.15))
        }
        try? await Task.sleep(for: .seconds(0.4))
        CGWarpMouseCursorPosition(was)
        print("알겠어요를 누름: \(closed), 카드 보임 \(card.isShown)")
        exit(closed ? 0 : 1)
    }
    NSApplication.shared.setActivationPolicy(.accessory)
    NSApplication.shared.run()
} else if let path = value("--guide-shot") {
    // 안내 페이지를 밝은 모양과 어두운 모양으로 나란히 그린다. 창을 띄우지 않고 글의 줄바꿈과 길이를 본다.
    // 윗줄은 설정 창의 안쪽 폭, 아랫줄은 처음 설정 창의 안쪽 폭이다.
    MainActor.assumeIsolated {
        @MainActor func page(_ width: CGFloat, dark: Bool) -> some View {
            GuideView().frame(width: width).padding(20)
                .background(dark ? Color(red: 0.13, green: 0.13, blue: 0.14) : Color(red: 0.94, green: 0.94, blue: 0.95))
                .environment(\.colorScheme, dark ? .dark : .light)
        }
        for width in [GuideView.settingsWidth, GuideView.onboardingWidth] {
            let h = NSHostingView(rootView: GuideView().frame(width: width)).fittingSize.height
            print("폭 \(Int(width)): 높이 \(Int(h))")
        }
        let sheet = VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 0) { page(GuideView.settingsWidth, dark: false); page(GuideView.settingsWidth, dark: true) }
            HStack(alignment: .top, spacing: 0) { page(GuideView.onboardingWidth, dark: false); page(GuideView.onboardingWidth, dark: true) }
        }
        let r = ImageRenderer(content: sheet)
        r.scale = 2
        if let tiff = r.nsImage?.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(filePath: path))
        }
    }
    exit(0)
} else if let path = value("--panel-shot") {
    // 캐릭터와 알약의 여러 상태, 그리고 답 말풍선을 한 장에 그린다.
    MainActor.assumeIsolated {
        @MainActor func panel(_ set: (PanelModel) -> Void) -> some View {
            let m = PanelModel()
            set(m)
            return PanelView(model: m, wave: Wave()).frame(width: 400, height: 250, alignment: .top)
        }
        /// 넓은 칸 가운데에 입술을 두고 옆에 말풍선을 놓는다. room 은 쓸 수 있는 화면의 오른쪽 끝 노릇을 한다.
        @MainActor func hinted(room: CGFloat, _ set: (PanelModel) -> Void) -> some View {
            let m = PanelModel()
            set(m)
            let cell = CGSize(width: 605, height: 120), margin = HintView.margin
            let full = NSHostingView(rootView: HintView(text: Guide.hint)).fittingSize
            let size = CGSize(width: full.width - margin * 2, height: full.height - margin * 2)
            let lips = StatusPanel.lips(in: CGRect(origin: .zero, size: cell))
            let spot = LipsHint.place(lips: lips, size: size, screen: CGRect(x: 0, y: 0, width: room, height: cell.height))
            return PanelView(model: m, wave: Wave()).frame(width: cell.width, height: cell.height, alignment: .top)
                .overlay(alignment: .topLeading) {
                    HintView(text: Guide.hint, left: spot.left)
                        .offset(x: spot.origin.x - margin, y: cell.height - spot.origin.y - size.height - margin)
                }
        }
        let grid = VStack(spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                panel { _ in }
                panel { $0.mode = .listening; $0.hearing = true }
                panel { $0.mode = .listening; $0.hearing = true; $0.heard = "크롬에서 오늘 날씨 찾아서 메모에 적어 줘" }
            }
            HStack(alignment: .top, spacing: 10) {
                panel { $0.mode = .working; $0.hearing = true; $0.task = "크롬에서 오늘 날씨 찾아서 메모에 적어 줘"; $0.step = "크롬 주소창에 검색어 입력" }
                panel {
                    $0.mode = .working; $0.hearing = true; $0.task = "이 메일 보내 줘"
                    $0.question = "Mail 에서 \"보내기\" 를 누릅니다. 받는 사람에게 바로 전송됩니다."
                }
                panel {
                    $0.mode = .working; $0.hearing = true; $0.step = "쿠키런 보상 받기 누름"
                    $0.todos = [("쿠키런 보상 받기", "now", ""), ("다운로드 끝나면 알려 주기", "watch", ""), ("메모 정리", "next", "")]
                }
            }
            HStack(alignment: .top, spacing: 10) {
                panel { $0.mode = .speaking; $0.hearing = true; $0.heard = "지금 몇 시야" }
                panel { $0.todos = [("표 정리", "paused", "")] }
                VStack(spacing: 4) {
                    AnswerView(text: "네, 불릿 정리까지 마쳤어요", typed: false) {}
                    AnswerView(text: "오늘 서울은 맑고 낮 최고 3도, 밤에는 영하 4도까지 내려갑니다. 메모 앱의 \"오늘 할 일\" 맨 아래에 적어 두었습니다.", typed: false) {}
                }
                .frame(width: 400, height: 250, alignment: .top)
            }
            // 켜는 법 말풍선. 오른쪽 꼴과, 화면 끝에 몰려 왼쪽으로 넘어간 꼴. 자리는 진짜 창과 같은 셈으로 놓는다.
            HStack(alignment: .top, spacing: 10) {
                hinted(room: 605) { $0.mode = .listening; $0.hearing = true; $0.heard = "크롬에서 오늘 날씨 찾아서 메모에 적어 줘" }
                hinted(room: 500) { _ in }
            }
            // 조작이 멈춘 구간의 활동: 하는 일 뒤에 곁들임, 긴 하는 일에서도 꼬리의 낱말이 남음, 계속하는 일의 차례 사이.
            HStack(alignment: .top, spacing: 10) {
                panel { $0.mode = .working; $0.hearing = true; $0.task = "이 메일 보내 줘"; $0.activityDelay = .zero; $0.doing = "review" }
                panel {
                    $0.mode = .working; $0.hearing = true; $0.task = "크롬에서 오늘 날씨를 찾아서 메모 앱의 오늘 할 일 맨 아래에 한 줄로 적어 줘"
                    $0.activityDelay = .zero; $0.doing = "think"
                }
                panel {
                    $0.mode = .listening; $0.hearing = true; $0.todos = [("받은 편지함을 계속 지켜보기", "keep", "")]
                    $0.activityDelay = .zero; $0.doing = "plan"
                }
            }
            HStack(alignment: .top, spacing: 10) {
                panel { $0.mode = .listening; $0.hearing = true; $0.todos = [("받은 편지함을 계속 지켜보기", "keep", "")]; $0.awaitingNext = true }
                panel {
                    $0.mode = .listening; $0.hearing = true; $0.todos = [("받은 편지함을 계속 지켜보기", "keep", "")]; $0.awaitingNext = true
                    $0.activityDelay = .zero; $0.doing = "plan"
                }
                panel { $0.starting = true }
            }
        }
        .padding(20)
        .background(LinearGradient(colors: [Color(red: 0.16, green: 0.45, blue: 0.62), Color(red: 0.86, green: 0.84, blue: 0.80)], startPoint: .top, endPoint: .bottom))
        let r = ImageRenderer(content: grid)
        r.scale = 2
        if let tiff = r.nsImage?.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(filePath: path))
        }
    }
    exit(0)
} else if arguments.first == "--type-check" {
    // 글로 시키는 칸에 글쇠를 넣어 본다. 글쇠는 이 프로세스에만 보내므로 다른 앱으로 새지 않는다. 지금 켜진 입력기를 그대로 거친다.
    Task { @MainActor in
        let m = PanelModel(), panel = StatusPanel(model: m, wave: Wave())
        var sent: [String] = [], count = 0, wrong = 0
        m.onTyping = { panel.typing($0) }
        m.onSubmit = { sent.append($0) }
        panel.place(); panel.orderFrontRegardless()
        func rest(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        @MainActor func press(_ keys: [CGKeyCode]) async {
            for k in keys {
                for down in [true, false] {
                    let e = CGEvent(keyboardEventSource: nil, virtualKey: k, keyDown: down)
                    e?.flags = []
                    e?.postToPid(getpid())
                    await rest(0.03)
                }
                await rest(0.05)
            }
            await rest(0.15)
        }
        @MainActor func expect(_ name: String, _ ok: Bool) {
            count += 1
            if !ok { wrong += 1 }
            print("\(ok ? "맞음" : "틀림") | \(name) | 글 '\(m.draft)' 초점 \(panel.firstResponder is NSTextView) 창 \(panel.isKeyWindow)")
        }
        // 두벌식이면 '한', 영문이면 'gks'.
        let word: [CGKeyCode] = [5, 40, 1], back: CGKeyCode = 51
        await rest(0.5)
        m.onTyping(true); await rest(0.4)
        await press(word)
        let one = m.draft
        expect("열고 침", !one.isEmpty)
        await press([back, back, back, back])
        expect("모두 지움", m.draft.isEmpty)
        await press(word)
        expect("지운 뒤 다시 침", m.draft == one)
        panel.makeFirstResponder(nil); await rest(0.2)
        await press(word)
        expect("초점이 풀린 뒤에도 이어서 침", m.draft == one + one)
        m.step = "다른 단계"; m.hearing.toggle(); await rest(0.2)
        await press(word)
        expect("다시 그린 뒤 침", m.draft == one + one + one)
        await press([53]); await rest(0.3)
        expect("Esc 로 닫아도 글이 남음", !m.typing && m.draft == one + one + one)
        m.onTyping(true); await rest(0.4)
        await press(word)
        expect("다시 열어 이어 씀", m.draft == one + one + one + one)
        await press([36]); await rest(0.3)
        expect("Return 으로 보냄", !m.typing && m.draft.isEmpty && sent == [one + one + one + one])
        m.onTyping(true); await rest(0.4)
        await press(word)
        expect("보낸 뒤 다시 열어 침", m.draft == one)
        print("\(count)개 가운데 틀림 \(wrong)개")
        exit(wrong == 0 ? 0 : 1)
    }
    NSApplication.shared.setActivationPolicy(.accessory)
    NSApplication.shared.run()
} else if let dir = value("--panel-live") {
    // 떠 있는 창을 실제로 띄워 상태를 바꿔 가며 찍는다. 입술이 제자리에 있는지, 잘리지 않는지, 빈 곳이 눌리는지 본다.
    Task { @MainActor in
        let m = PanelModel(), wave = Wave()
        // 단추는 그려질 때의 동작을 붙잡으므로 창을 만들기 전에 정해 둔다.
        var pressed = 0
        // --hint 가 누름을 말풍선에 알릴 때 쓴다.
        var onPress: () -> Void = {}
        m.onToggle = { pressed += 1; onPress() }
        let panel = StatusPanel(model: m, wave: wave)
        panel.place()
        // --white: 밝은 바탕에서 어떻게 보이는지 보려고 뒤에 흰 창을 깐다.
        var backdrop: NSWindow?
        if CommandLine.arguments.contains("--white") {
            let b = NSWindow(contentRect: panel.frame, styleMask: .borderless, backing: .buffered, defer: false)
            b.backgroundColor = .white
            b.level = .floating
            b.ignoresMouseEvents = true
            b.orderFrontRegardless()
            backdrop = b
        }
        _ = backdrop
        panel.orderFrontRegardless()
        let h = NSScreen.screens.first?.frame.height ?? 0
        let f = panel.frame
        @MainActor func shot(_ name: String) async {
            try? await Task.sleep(for: .seconds(0.5))
            let t = Process()
            t.executableURL = URL(filePath: "/usr/sbin/screencapture")
            t.arguments = ["-x", "-R", "\(Int(f.minX)),\(Int(h - f.maxY)),\(Int(f.width)),\(Int(140))", "\(dir)/\(name).png"]
            try? t.run()
            t.waitUntilExit()
        }
        /// 그 점에서 손쉬운 사용이 찾는 것이 우리 창인지.
        func ours(_ p: CGPoint) -> Bool {
            var e: AXUIElement?, pid: pid_t = 0
            AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &e)
            if let e { AXUIElementGetPid(e, &pid) }
            return pid == getpid()
        }
        @MainActor func talk(_ on: Bool) async {
            for _ in 0..<12 {
                wave.push(on ? 0.5 : 0, voiced: on)
                try? await Task.sleep(for: .seconds(0.03))
            }
        }
        // --hint: 켜는 법 말풍선을 진짜 창으로 띄워 자리와 누름을 본다. 조건 값은 메모리에만 적고 사용자 설정은 읽지도 쓰지도 않는다.
        if CommandLine.arguments.contains("--hint") {
            var saved = LipsHint.Saved()
            var hint = LipsHint(read: { saved }, write: { saved = $0 })
            let bubble = HintBubble(panel: panel)
            onPress = { bubble.set(hint.handle(.pressed)) }
            // 앱과 같은 배선: 자리가 있는지를 실행 시작보다 먼저, 그리고 창이 옮겨질 때마다 넘긴다.
            bubble.onRoom = { bubble.set(hint.handle(.room(enough: $0))) }
            bubble.set(hint.handle(.room(enough: bubble.hasRoom)))
            print("말풍선 폭 \(bubble.frame.width), 자리 \(bubble.hasRoom ? "있음" : "없음")")
            /// 입술과 말풍선이 함께 들어오게 창보다 양옆으로 넓게 찍는다.
            @MainActor func wide(_ name: String) async {
                try? await Task.sleep(for: .seconds(0.5))
                let g = panel.frame
                let t = Process()
                t.executableURL = URL(filePath: "/usr/sbin/screencapture")
                t.arguments = ["-x", "-R", "\(Int(g.minX) - 130),\(Int(h - g.maxY)),\(Int(g.width) + 260),140", "\(dir)/\(name).png"]
                try? t.run()
                t.waitUntilExit()
            }
            /// 말풍선과 입술, 알약 자리의 사실을 적는다.
            @MainActor func say(_ name: String) {
                let lips = StatusPanel.lips(in: panel.frame), b = bubble.frame, s = panel.solid
                // 알약과 그 아래 것들이 실제로 그려진 네모. 그려진 내용(solid)에는 양옆 12, 아래 10 의 여백이 들어 있어 뺀다.
                // 알약의 위 끝은 입술 아래 끝에서 6pt 위다(사이 6 에 위로 12 당김, Panel.swift 의 VStack 과 padding). 입술 아래에 아무것도 없으면 빈 네모다.
                let top = lips.minY + 6, bottom = s.minY + 10
                let below = top - bottom > 1 ? CGRect(x: s.minX + 12, y: bottom, width: s.width - 24, height: top - bottom) : .zero
                let screen = panel.screen?.visibleFrame ?? .zero
                let mid = CGPoint(x: b.midX, y: h - b.midY)
                print("\(name): 말풍선 \(bubble.isShown ? "보임" : "감춤"), \(bubble.isLeft ? "왼쪽" : "오른쪽"), 네모 x \(Int(b.minX))~\(Int(b.maxX)) y \(Int(b.minY))~\(Int(b.maxY)), 입술과 겹침 \(b.intersects(lips) ? "예" : "아니오"), 알약 자리와 겹침 \(b.intersects(below) ? "예" : "아니오"), 화면 안 \(screen.contains(b) ? "예" : "아니오"), 말풍선 자리가 우리 창으로 잡힘 \(ours(mid))")
            }
            @MainActor func click(_ p: CGPoint) async {
                CGWarpMouseCursorPosition(p)
                try? await Task.sleep(for: .seconds(0.4))
                let src = CGEventSource(stateID: .hidSystemState)
                for type in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
                    let e = CGEvent(mouseEventSource: src, mouseType: type, mouseCursorPosition: p, mouseButton: .left)
                    if type != .mouseMoved { e?.setIntegerValueField(.mouseEventClickState, value: 1) }
                    e?.post(tap: .cghidEventTap)
                    try? await Task.sleep(for: .seconds(0.15))
                }
                try? await Task.sleep(for: .seconds(0.3))
            }
            bubble.set(hint.handle(.launch))
            await wide("hint-1-off")
            say("꺼짐")
            m.mode = .listening; m.hearing = true
            bubble.set(hint.handle(.mode(.listening)))
            m.heard = "크롬에서 오늘 날씨 찾아서 메모에 적어 줘"
            await wide("hint-2-heard")
            say("듣는 중 + 들리는 말(알약 없음)")
            m.heard = ""
            // 화면 오른쪽 끝으로 밀면 왼쪽으로 넘어가는지, 가운데로 돌아오면 오른쪽으로 돌아오는지 본다.
            if let s = panel.screen?.visibleFrame {
                panel.setFrameOrigin(.init(x: s.maxX - panel.frame.width / 2 - 60, y: panel.frame.minY))
                await wide("hint-3-edge")
                say("오른쪽 끝으로 밂")
                panel.place()
                try? await Task.sleep(for: .seconds(0.3))
                say("가운데로 돌아옴")
            }
            // 캐릭터를 숨기면 함께 숨고, 보이면 함께 돌아오는지 본다.
            // 숨길 때는 앱의 설정 스위치와 메뉴처럼 숨김 사건을 넘긴다. 다시 보일 때는 알림이나 글 칸처럼 사건을 넘기지 않고 창이 알리는 것에만 맡긴다.
            panel.onShown = { bubble.set(hint.handle(.character(shown: $0))) }
            var wrong = 0
            @MainActor func back(_ name: String) {
                say(name)
                if !bubble.isShown { wrong += 1 }
                print("  \(bubble.isShown ? "맞음" : "틀림") | \(name) | 기대 말풍선 보임 | 나온 것 말풍선 \(bubble.isShown ? "보임" : "감춤")")
            }
            panel.orderOut(nil)
            bubble.set(hint.handle(.character(shown: false)))
            try? await Task.sleep(for: .seconds(0.3))
            print("캐릭터 숨김: 상태 바 \(panel.isVisible ? "보임" : "감춤"), 말풍선 \(bubble.isShown ? "보임" : "감춤")")
            panel.orderFrontRegardless()
            try? await Task.sleep(for: .seconds(0.3))
            back("캐릭터 다시 보임(앞으로 냄)")
            // 숨긴 채 글 칸을 열었다 닫아도 입술이 다시 보인다. 그때도 말풍선이 돌아와야 한다.
            panel.orderOut(nil)
            bubble.set(hint.handle(.character(shown: false)))
            try? await Task.sleep(for: .seconds(0.3))
            print("캐릭터 다시 숨김: 상태 바 \(panel.isVisible ? "보임" : "감춤"), 말풍선 \(bubble.isShown ? "보임" : "감춤")")
            panel.typing(true)
            panel.typing(false)
            try? await Task.sleep(for: .seconds(0.3))
            back("캐릭터 다시 보임(글 칸을 닫음)")
            print("다시 보임 두 대목 가운데 틀림 \(wrong)개")
            // 입술을 실제로 누른다. 말풍선은 사라지고 입술은 남아 다시 눌려야 한다.
            let was = CGEvent(source: nil)?.location ?? .zero
            let lips = CGPoint(x: panel.frame.midX, y: h - panel.frame.maxY + 30)
            await click(lips)
            await wide("hint-4-pressed")
            print("입술 누름: 눌린 횟수 \(pressed), 말풍선 \(bubble.isShown ? "보임" : "감춤"), 상태 바 \(panel.isVisible ? "보임" : "감춤"), 눌러 봄 \(saved.done ? "예" : "아니오"), 뜬 실행 \(saved.shows)")
            await click(lips)
            print("다시 누름: 눌린 횟수 \(pressed), 입술이 우리 창으로 잡힘 \(ours(lips))")
            CGWarpMouseCursorPosition(was)
            // 같은 저장 값으로 새 실행을 흉내 내도 뜨지 않아야 한다.
            var again = LipsHint(read: { saved }, write: { saved = $0 })
            print("같은 값으로 다시 평가: \(again.handle(.launch) ? "뜸" : "안 뜸")")
            exit(0)
        }
        // --avoid: 가리고 있는 점을 주면 옆으로 비키는지, 끝나면 가운데로 돌아오는지 본다.
        if CommandLine.arguments.contains("--avoid") {
            m.task = "크롬에서 주소 표시줄을 눌러 사이트를 여는 중"
            try? await Task.sleep(for: .seconds(1))
            let screenH = NSScreen.screens.first?.frame.height ?? 0
            func say(_ name: String) { let s = panel.solid; print("\(name): 내용 x \(Int(s.minX))~\(Int(s.maxX)), 위 끝 \(Int(screenH - s.maxY))") }
            say("처음")
            let s0 = panel.solid
            for (name, x) in [("왼쪽 끝 근처를 누름", s0.minX + 10), ("가운데 조금 오른쪽을 누름", s0.midX + 5), ("오른쪽 끝 근처를 누름", s0.maxX - 10)] {
                panel.home()
                let p = CGPoint(x: x, y: screenH - s0.midY)
                panel.avoid(p)
                let s = panel.solid
                say("\(name)(x \(Int(x)))")
                print("  가리나: \(s.insetBy(dx: -8, dy: -8).contains(CGPoint(x: p.x, y: screenH - p.y)) ? "가림" : "안 가림")")
            }
            if let out = CommandLine.arguments.last, out.hasSuffix(".jpg") {
                try? await Task.sleep(for: .seconds(0.5))
                let t = Process(); t.executableURL = URL(filePath: "/usr/sbin/screencapture"); t.arguments = ["-x", "-t", "jpg", out]; try? t.run(); t.waitUntilExit()
            }
            panel.avoid(CGPoint(x: 5, y: 500)); say("가리지 않는 곳을 누름")
            panel.home(); say("일이 끝남")
            exit(0)
        }
        // --heard: 일하는 중에 말이 이어져도 알약이 하는 일을 보여 주는지, 받아들인 말만 잠깐 적는지 본다. 켜져 있는 립싱크와 겹치지 않게 아래로 내려 찍는다.
        if CommandLine.arguments.contains("--heard") {
            panel.setFrameOrigin(NSPoint(x: f.minX, y: f.minY - 260))
            let g = panel.frame
            @MainActor func low(_ name: String) async {
                try? await Task.sleep(for: .seconds(0.4))
                let t = Process()
                t.executableURL = URL(filePath: "/usr/sbin/screencapture")
                t.arguments = ["-x", "-R", "\(Int(g.minX)),\(Int(h - g.maxY)),\(Int(g.width)),140", "\(dir)/\(name).png"]
                try? t.run()
                t.waitUntilExit()
            }
            m.mode = .working; m.hearing = true
            m.task = "시트의 합계 칸을 노랗게 칠해 줘"
            m.step = "B7 칸을 고르는 중"
            await low("1-일하는 중")
            for (i, t) in ["어제", "어제 회의에서", "어제 회의에서 나온 얘기 말인데", "어제 회의에서 나온 얘기 말인데 그건 다음 주에"].enumerated() {
                m.heard = t
                try? await Task.sleep(for: .seconds(0.7))
                if i == 2 { await low("2-말이 이어지는 중") }
            }
            m.taken = "굵게도 해 줘"
            await low("3-받아들인 말")
            try? await Task.sleep(for: .seconds(3))
            m.step = "글꼴을 굵게 바꾸는 중"
            await low("4-다시 하는 일")
            exit(0)
        }
        // 윗입술, 아랫입술, 입술 바로 아래 빈 곳을 실제로 눌러 듣기 단추가 눌리는지 본다.
        if CommandLine.arguments.contains("--press") {
            let was = CGEvent(source: nil)?.location ?? .zero
            for (name, dy) in [("윗입술", 22.0), ("아랫입술", 44.0), ("입술 아래 빈 곳", 70.0)] {
                let p = CGPoint(x: f.midX, y: h - f.maxY + dy)
                CGWarpMouseCursorPosition(p)
                try? await Task.sleep(for: .seconds(0.4))
                let before = pressed
                let src = CGEventSource(stateID: .hidSystemState)
                for type in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
                    let e = CGEvent(mouseEventSource: src, mouseType: type, mouseCursorPosition: p, mouseButton: .left)
                    if type != .mouseMoved { e?.setIntegerValueField(.mouseEventClickState, value: 1) }
                    e?.post(tap: .cghidEventTap)
                    try? await Task.sleep(for: .seconds(0.15))
                }
                try? await Task.sleep(for: .seconds(0.3))
                print("\(name): \(pressed > before ? "눌림" : "안 눌림") (마우스 무시 \(panel.ignoresMouseEvents), 내용 \(Int(panel.solid.width))x\(Int(panel.solid.height)), 마우스 \(NSEvent.mouseLocation), 창 \(panel.frame))")
            }
            CGWarpMouseCursorPosition(was)
            exit(0)
        }
        // --press-shot: 입술을 한 번 누른 뒤의 모습을 찍는다. 누른 뒤에 남는 표시가 있는지 본다.
        if CommandLine.arguments.contains("--press-shot") {
            let was = CGEvent(source: nil)?.location ?? .zero
            let p = CGPoint(x: f.midX, y: h - f.maxY + 36)
            CGWarpMouseCursorPosition(p)
            try? await Task.sleep(for: .seconds(0.4))
            let src = CGEventSource(stateID: .hidSystemState)
            for type in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
                let e = CGEvent(mouseEventSource: src, mouseType: type, mouseCursorPosition: p, mouseButton: .left)
                if type != .mouseMoved { e?.setIntegerValueField(.mouseEventClickState, value: 1) }
                e?.post(tap: .cghidEventTap)
                try? await Task.sleep(for: .seconds(0.15))
            }
            CGWarpMouseCursorPosition(was)
            print("눌린 횟수 \(pressed)")
            await shot("pressed-off")
            m.mode = .listening; m.hearing = true
            await shot("pressed-listening")
            exit(0)
        }
        // --answer <위에서부터의 거리>: 승인 카드를 띄워 그림으로 남기고, 취소와 승인 단추를 실제로 눌러 어느 쪽이 눌렸는지 본다.
        if let i = CommandLine.arguments.firstIndex(of: "--answer") {
            let down = CommandLine.arguments.indices.contains(i + 1) ? Double(CommandLine.arguments[i + 1]) ?? 0 : 0
            m.mode = .working; m.hearing = true; m.task = "메일 보내 줘"
            var got: [String] = []
            m.onAnswer = { got.append($0 ? "승인" : "취소") }
            m.favorsApprove = CommandLine.arguments.contains("--asked")
            m.questionTitle = Ask(what: "'보내기' 누르기", app: "Mail").question
            m.question = "'보내기' 누르기"
            try? await Task.sleep(for: .seconds(1))
            let t = Process()
            t.executableURL = URL(filePath: "/usr/sbin/screencapture")
            t.arguments = ["-x", "-R", "\(Int(f.minX)),\(Int(h - f.maxY)),\(Int(f.width)),200", "\(dir)/answer-\(m.favorsApprove ? "asked" : "unasked").png"]
            try? t.run(); t.waitUntilExit()
            let s = panel.solid
            print("내용 \(s), 창 위 끝 \(h - f.maxY)")
            guard down > 0 else { exit(0) }
            let was = CGEvent(source: nil)?.location ?? .zero
            let src = CGEventSource(stateID: .hidSystemState)
            for (name, x) in [("취소 자리", s.midX - 130), ("가운데 글", s.midX), ("승인 자리", s.midX + 130)] {
                let p = CGPoint(x: x, y: h - f.maxY + down)
                CGWarpMouseCursorPosition(p)
                try? await Task.sleep(for: .seconds(0.4))
                let before = got.count
                for type in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
                    let e = CGEvent(mouseEventSource: src, mouseType: type, mouseCursorPosition: p, mouseButton: .left)
                    if type != .mouseMoved { e?.setIntegerValueField(.mouseEventClickState, value: 1) }
                    e?.post(tap: .cghidEventTap)
                    try? await Task.sleep(for: .seconds(0.15))
                }
                try? await Task.sleep(for: .seconds(0.3))
                print("\(name): \(got.count > before ? got.last! : "아무 일 없음")")
            }
            CGWarpMouseCursorPosition(was)
            exit(0)
        }
        // --typing: 글로 시키는 칸을 열고 닫는 길을 하나씩 해 본다. Esc, 취소 단추, 말로 시킴(앱이 부르는 것과 같은 호출).
        if CommandLine.arguments.contains("--typing") {
            m.mode = .listening; m.hearing = true
            m.onTyping = { panel.typing($0) }
            let src = CGEventSource(stateID: .hidSystemState)
            func grab(_ name: String) {
                let t = Process()
                t.executableURL = URL(filePath: "/usr/sbin/screencapture")
                t.arguments = ["-x", "-R", "\(Int(f.minX)),\(Int(h - f.maxY)),\(Int(f.width)),140", "\(dir)/typing-\(name).png"]
                try? t.run(); t.waitUntilExit()
            }
            @MainActor func open() async { m.onTyping(true); try? await Task.sleep(for: .seconds(0.8)) }
            await open()
            print("열림: \(m.typing), 글쇠 받음: \(panel.isKeyWindow)")
            for ch in [CGKeyCode(0), 1] { for down in [true, false] { CGEvent(keyboardEventSource: src, virtualKey: ch, keyDown: down)?.post(tap: .cghidEventTap); try? await Task.sleep(for: .milliseconds(40)) } }
            try? await Task.sleep(for: .seconds(0.4))
            print("친 글: '\(m.draft)'")
            grab("open")
            for down in [true, false] { CGEvent(keyboardEventSource: src, virtualKey: 53, keyDown: down)?.post(tap: .cghidEventTap) }
            try? await Task.sleep(for: .seconds(0.6))
            print("Esc 뒤: 열림 \(m.typing), 남은 글 '\(m.draft)'")
            await open()
            // 취소 단추: 알약 오른쪽 끝.
            let s = panel.solid
            let x = CGPoint(x: s.maxX - 28, y: h - s.maxY + 62)
            let was = CGEvent(source: nil)?.location ?? .zero
            CGWarpMouseCursorPosition(x)
            CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: x, mouseButton: .left)?.post(tap: .cghidEventTap)
            try? await Task.sleep(for: .seconds(0.3))
            for type in [CGEventType.leftMouseDown, .leftMouseUp] {
                let e = CGEvent(mouseEventSource: src, mouseType: type, mouseCursorPosition: x, mouseButton: .left)
                e?.setIntegerValueField(.mouseEventClickState, value: 1)
                e?.post(tap: .cghidEventTap)
                try? await Task.sleep(for: .seconds(0.15))
            }
            try? await Task.sleep(for: .seconds(0.6))
            print("취소 단추 뒤: 열림 \(m.typing) (누른 자리 \(Int(x.x)),\(Int(x.y)), 내용 \(panel.solid), 마우스 무시 \(panel.ignoresMouseEvents))")
            CGWarpMouseCursorPosition(was)
            await open()
            panel.typing(false)
            try? await Task.sleep(for: .seconds(0.4))
            print("말로 시킨 뒤: 열림 \(m.typing), 글쇠 받음: \(panel.isKeyWindow)")
            grab("closed")
            exit(0)
        }
        // --hover-stop: 정지 단추 위에 마우스를 실제처럼 끌어다 올려 두고, 도움말 풍선 같은 창이 따로 뜨는지 본다.
        if CommandLine.arguments.contains("--hover-stop") {
            m.mode = .working; m.hearing = true; m.task = "크롬에서 오늘 날씨 찾아 줘"
            try? await Task.sleep(for: .seconds(0.6))
            let s = panel.solid
            let target = CGPoint(x: s.maxX - 28, y: h - f.maxY + 52)
            let was = CGEvent(source: nil)?.location ?? .zero
            let src = CGEventSource(stateID: .hidSystemState)
            for i in 0...40 {
                let p = CGPoint(x: target.x - 80 + Double(i) * 2, y: target.y + 40 - Double(i))
                let e = CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)
                e?.setIntegerValueField(.mouseEventDeltaX, value: 2); e?.setIntegerValueField(.mouseEventDeltaY, value: -1)
                e?.post(tap: .cghidEventTap)
                try? await Task.sleep(for: .seconds(0.012))
            }
            for wait in [0.3, 1.5, 2.0] {
                try? await Task.sleep(for: .seconds(wait))
                let mine = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [])
                    .filter { ($0[kCGWindowOwnerPID as String] as? Int32) == getpid() }
                print("창 \(mine.count)개:", mine.map { w -> String in
                    let b = w[kCGWindowBounds as String] as? [String: Any] ?? [:]
                    return "층 \(w[kCGWindowLayer as String] ?? "") \(b["Width"] ?? "")x\(b["Height"] ?? "")"
                }.joined(separator: " / "), "마우스 무시 \(panel.ignoresMouseEvents)")
            }
            let t = Process()
            t.executableURL = URL(filePath: "/usr/sbin/screencapture")
            t.arguments = ["-x", "-R", "\(Int(f.minX)),\(Int(h - f.maxY)),\(Int(f.width)),140", "\(dir)/hover-stop.png"]
            try? t.run(); t.waitUntilExit()
            CGWarpMouseCursorPosition(was)
            exit(0)
        }
        // --soak: 실제 앱처럼 화면 보기(우리 창을 뺀 캡처)를 켜고, 상태마다 시간을 두고 여러 장 찍는다.
        if CommandLine.arguments.contains("--soak") {
            @MainActor func burst(_ name: String, _ n: Int, noise: Bool = false) async {
                for i in 0..<n {
                    if noise { for _ in 0..<6 { wave.push(Float.random(in: 0.001...0.02), voiced: false); try? await Task.sleep(for: .seconds(0.04)) } }
                    else { try? await Task.sleep(for: .seconds(0.25)) }
                    let t = Process()
                    t.executableURL = URL(filePath: "/usr/sbin/screencapture")
                    t.arguments = ["-x", "-R", "\(Int(f.minX)),\(Int(h - f.maxY)),\(Int(f.width)),\(Int(140))", "\(dir)/\(name)-\(i).png"]
                    try? t.run()
                    t.waitUntilExit()
                }
            }
            await burst("a-off-nocapture", 3)
            let op = Operator()
            _ = try? await op.eyes.shot(.main)
            await burst("b-off-capture", 8)
            m.mode = .listening; m.hearing = true
            await burst("c-listening-silent", 8)
            await burst("d-listening-noise", 8, noise: true)
            m.mode = .working; m.task = "크롬에서 오늘 날씨 찾아 줘"
            await burst("e-working", 4)
            m.mode = .off; m.hearing = false; m.task = ""
            await burst("f-off-again", 6)
            exit(0)
        }
        await shot("1-off")
        m.mode = .listening; m.hearing = true
        await shot("2-listening")
        await talk(true)
        await shot("3-talking-no-pill")
        m.heard = "크롬에서 오늘 날씨 찾아 줘"
        await talk(true)
        await shot("4-talking-no-pill")
        await talk(false)
        try? await Task.sleep(for: .seconds(2.2))
        m.mode = .working; m.task = "크롬에서 오늘 날씨 찾아 줘"; m.step = "크롬 주소창에 검색어 입력"
        await shot("5-working-step")
        try? await Task.sleep(for: .seconds(2.6))
        await shot("6-working-task")
        m.heard = "아니 서울 말고 부산 날씨"
        await talk(true)
        await shot("6b-working-heard")
        await talk(false)
        m.step = PanelModel.yielding
        try? await Task.sleep(for: .seconds(3.2))
        await shot("6c-working-waiting")
        m.step = "검색 결과 읽는 중"
        try? await Task.sleep(for: .seconds(3))
        m.mode = .listening; m.task = ""; m.step = ""; m.todos = [("크롬에서 오늘 날씨 찾아 줘", "paused", "")]
        await shot("6d-paused")
        m.todos = [("쿠키런 크럼블 계속 하기", "keep", "")]
        await shot("6e-keep-rest")
        m.todos = []; m.mode = .working; m.task = "크롬에서 오늘 날씨 찾아 줘"
        m.questionTitle = Ask(what: "'보내기' 누르기", app: "Mail").question
        m.question = "'보내기' 누르기"
        await shot("7-question")
        let s = panel.solid
        print("내용 네모 \(Int(s.width))x\(Int(s.height)), 창 \(Int(f.width))x\(Int(f.height))")
        // 창 안의 빈 곳(왼쪽 아래 구석)과 입술 자리.
        let empty = CGPoint(x: f.minX + 12, y: h - f.minY - 12), lips = CGPoint(x: f.midX, y: h - f.maxY + 24)
        print("빈 곳이 우리 창으로 잡힘: \(ours(empty)), 입술이 우리 창으로 잡힘: \(ours(lips)), 마우스 무시: \(panel.ignoresMouseEvents)")
        // 마우스를 입술 위에 올리면 눌리는 상태로 바뀌는지 본다. 끝나면 제자리에 돌려놓는다.
        let was = CGEvent(source: nil)?.location ?? .zero
        CGWarpMouseCursorPosition(lips)
        try? await Task.sleep(for: .seconds(0.4))
        print("입술 위에 올렸을 때 마우스 무시: \(panel.ignoresMouseEvents), 우리 창으로 잡힘: \(ours(lips))")
        CGWarpMouseCursorPosition(empty)
        try? await Task.sleep(for: .seconds(0.4))
        print("빈 곳에 올렸을 때 마우스 무시: \(panel.ignoresMouseEvents)")
        CGWarpMouseCursorPosition(was)
        if let w = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]])?
            .first(where: { ($0[kCGWindowLayer as String] as? Int) == 0 }) { print("맨 앞 보통 창: \(w[kCGWindowOwnerName as String] ?? "")") }
        exit(0)
    }
    NSApplication.shared.setActivationPolicy(.accessory)
    NSApplication.shared.run()
} else if let out = value("--fix-bubble") {
    // 권한 알림 말풍선을 띄워 찍고, 단추와 글을 눌러 본다. 시스템 설정은 열지 않고 어느 화면을 열려 했는지만 적는다.
    Task { @MainActor in
        let bubble = Answer()
        var opened = "", dismissed = 0
        bubble.onDismiss = { dismissed += 1 }
        let p = OnboardingModel.Permission.mic
        // --plain "글": 단추 없이 그 글만 띄운다.
        let plain = value("--plain")
        let size = bubble.measure(plain ?? "마이크 권한이 꺼져 있습니다. 시스템 설정의 마이크 목록에서 Lipsync 를 켜 주세요.",
                                  action: plain == nil ? .init(label: Remedy.mic.label) { opened = p.pane } : nil)
        let at = CGPoint(x: 700, y: 300)
        // 밝은 바탕에서 가장자리가 어떻게 보이는지 보려고 뒤에 넉넉한 흰 창을 깐다.
        let sh = NSScreen.screens.first?.frame.height ?? 0
        let b = NSWindow(contentRect: NSRect(x: at.x - 60, y: sh - at.y - size.height - 60, width: size.width + 120, height: size.height + 120),
                         styleMask: .borderless, backing: .buffered, defer: false)
        b.backgroundColor = .white
        b.level = .floating
        b.ignoresMouseEvents = true
        b.orderFrontRegardless()
        bubble.show(at: at, size: size)
        try? await Task.sleep(for: .seconds(3.5))
        let t = Process()
        t.executableURL = URL(filePath: "/usr/sbin/screencapture")
        t.arguments = ["-x", "-R", "\(Int(at.x) - 60),\(Int(at.y) - 60),\(Int(size.width) + 120),\(Int(size.height) + 120)", out]
        try? t.run()
        t.waitUntilExit()
        func press(_ x: CGFloat, _ y: CGFloat) async {
            let was = CGEvent(source: nil)?.location ?? .zero
            for kind in [CGEventType.leftMouseDown, .leftMouseUp] {
                CGEvent(mouseEventSource: nil, mouseType: kind, mouseCursorPosition: CGPoint(x: x, y: y), mouseButton: .left)?.post(tap: .cghidEventTap)
                try? await Task.sleep(for: .seconds(0.08))
            }
            CGWarpMouseCursorPosition(was)
            try? await Task.sleep(for: .seconds(0.5))
        }
        print("크기 \(Int(size.width))x\(Int(size.height))")
        // 글 자리: 닫히기만 한다.
        await press(at.x + size.width / 2, at.y + AnswerView.margin + 20)
        // 그림자만 있는 둘레: 아무 일도 없어야 한다.
        let before = dismissed
        await press(at.x + 8, at.y + 8)
        print("둘레를 누름: 닫힘 \(dismissed - before)번 늘어남")
        print("글을 누름: 연 화면 '\(opened)', 닫힘 \(dismissed)")
        // 단추 자리: 왼쪽 아래.
        await press(at.x + AnswerView.margin + 60, at.y + size.height - AnswerView.margin - 24)
        print("단추를 누름: 연 화면 '\(opened)', 닫힘 \(dismissed)")
        exit(0)
    }
    NSApplication.shared.setActivationPolicy(.accessory)
    NSApplication.shared.run()
} else if let at = value("--quiet-spot") {
    // 답 말풍선을 둘 자리를 고르는 계산만 돌려 본다. 인자는 일한 자리 "x,y" 또는 "none".
    Task { @MainActor in
        let op = Operator()
        let n = at.split(separator: ",").compactMap { Double($0) }
        let near = n.count == 2 ? CGPoint(x: n[0], y: n[1]) : nil
        let size = CGSize(width: 380, height: 60)
        if CommandLine.arguments.contains("--front") { op.claimFront() }
        // --change-after 초: 지금 화면을 기억하고 그만큼 기다린다. 그 사이 화면을 바꾸면 바뀐 곳이 결과물로 잡힌다.
        if let wait = value("--change-after").flatMap(Double.init) {
            await op.remember()
            try? await Task.sleep(for: .seconds(wait))
        }
        let begin = Date()
        let spot = await op.quietSpot(for: size, near: near, avoiding: [])
        print(String(format: "자리 %.0f,%.0f (%.2f초)", spot.x, spot.y, Date().timeIntervalSince(begin)))
        if let out = value("--out") {
            let bubble = Answer()
            _ = bubble.measure("여기에 답이 뜹니다. 일한 자리 근처의 빈 곳입니다.")
            bubble.show(at: spot, size: size)
            try? await Task.sleep(for: .seconds(0.6))
            let t = Process()
            t.executableURL = URL(filePath: "/usr/sbin/screencapture")
            t.arguments = ["-x", out]
            try? t.run()
            t.waitUntilExit()
        }
        exit(0)
    }
    NSApplication.shared.setActivationPolicy(.accessory)
    NSApplication.shared.run()
} else if let path = value("--look") {
    Task { @MainActor in
        do {
            let begin = Date()
            let op = Operator()
            let display = Display.all.first { $0.number == value("--display").flatMap(Int.init) } ?? .main
            _ = try await op.eyes.shot(display)
            let ready = Date()
            let o = try await op.observe(display)
            print(String(format: "첫 화면 %.2f초, 관찰 %.3f초", ready.timeIntervalSince(begin), Date().timeIntervalSince(ready)))
            print(o.text)
            try Data(base64Encoded: o.image ?? "")?.write(to: URL(filePath: path))
            exit(0)
        } catch { print(error.localizedDescription); exit(1) }
    }
    app.run()
} else if arguments.contains("--voice-record") || arguments.contains("--voice-bench") {
    // 점검: 목소리 구분의 정확도를 재려고 들은 말 덩어리를 폴더에 남기거나(--voice-record), 남긴 폴더를 분석한다(--voice-bench).
    // 값이 빠졌거나 틀려도 이 갈래가 잡아 쓰는 법을 찍고 끝낸다. 어떤 길로든 exit 으로 끝나 아래의 보통 실행에 닿지 않는다.
    Task { @MainActor in await VoiceTools.run(arguments) }
    RunLoop.main.run()
} else if arguments.first == "--launch-check" {
    // 점검: 보통 실행이 받는 인자를 가리는 셈을 화면 없이 본다. 앱을 띄우지 않는다.
    var failed = 0, checked = 0
    func check(_ name: String, _ args: [String], _ want: String?) {
        checked += 1
        let got = Launch.unknown(in: args)
        if got != want { failed += 1 }
        print("\(got == want ? "통과" : "실패") | \(name) | 기대 \(want ?? "받아들임") | 나온 것 \(got ?? "받아들임")")
    }
    check("인자 없음", [], nil)
    check("--do 와 값", ["--do", "계산기 열어 줘"], nil)
    check("--do-audio 와 값", ["--do-audio", "/tmp/a.wav"], nil)
    check("--do 와 값, --dry-run, --approve, --stop-after 와 값", ["--do", "메모 열어 줘", "--dry-run", "--approve", "--stop-after", "30"], nil)
    check("홀로 쓰는 것이 앞에 와도", ["--approve", "--dry-run", "--do-audio", "/tmp/a.wav", "--stop-after", "5"], nil)
    check("--do 의 값이 줄표 둘로 시작해도 값", ["--do", "--approve"], nil)
    check("오타 난 옵션", ["--hint-chek"], "--hint-chek")
    check("아는 옵션 뒤의 오타", ["--do", "메모 열어 줘", "--aprove"], "--aprove")
    check("값이 빠진 그림 옵션", ["--guide-shot"], "--guide-shot")
    check("첫 자리가 아닌 점검 옵션", ["x", "--hint-check"], "--hint-check")
    check("--self-check 만", ["--self-check"], "--self-check")
    check("첫 자리가 아닌 --sound-check", ["--approve", "--sound-check"], "--sound-check")
    check("값 없는 --do", ["--do"], "--do")
    check("값 없는 --stop-after", ["--approve", "--stop-after"], "--stop-after")
    check("값 없는 --do-audio", ["--do-audio"], "--do-audio")
    check("시스템 인자: -NS 로 시작하는 것과 값", ["-NSDocumentRevisionsDebugMode", "YES"], nil)
    check("시스템 인자: -psn 으로 시작하는 것", ["-psn_0_123456"], nil)
    check("시스템 인자: -AppleLanguages 와 값", ["-AppleLanguages", "(ko)"], nil)
    check("시스템 인자와 아는 옵션이 섞임", ["-NSQuitAlwaysKeepsWindows", "NO", "--do", "메모 열어 줘", "-AppleLocale", "ko_KR"], nil)
    check("시스템 인자 뒤의 오타는 막음", ["-AppleLanguages", "(ko)", "--bogus"], "--bogus")
    check("값 없는 시스템 인자 뒤의 오타도 막음", ["-psn_0_123456", "--bogus"], "--bogus")
    // 통과해도 맺음 줄은 찍는다. 묶음 스크립트가 이 줄과 실패 줄만 걸러 본다.
    print("점검 \(checked)개 가운데 실패 \(failed)개")
    exit(failed == 0 ? 0 : 1)
} else if arguments.first == "--sound-check" {
    // 점검: 점검 옵션이 소리 파일을 끝까지 읽는지 본다. 소리는 임시 폴더에 지어 쓰고 지운다. 마이크도 화면도 쓰지 않는다.
    var failed = 0, checked = 0
    func check(_ name: String, _ ok: Bool, _ want: String, _ got: String) {
        checked += 1
        if !ok { failed += 1 }
        print("\(ok ? "통과" : "실패") | \(name) | 기대 \(want) | 나온 것 \(got)")
    }
    let dir = FileManager.default.temporaryDirectory.appending(path: "lipsync-sound-check-\(UUID().uuidString)")
    /// 낮은 음 하나를 그 꼴의 WAV 로 쓰고 점검의 읽기로 읽은 표본을 돌려준다.
    /// pair 가 참이면 두 채널로 쓰되 음은 첫 채널에만 담고 둘째 채널은 비운다.
    func sound(_ name: String, rate: Double, float: Bool, count: Int, pair: Bool = false) -> [Float]? {
        let url = dir.appending(path: name)
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: pair ? 2 : 1,
                                       AVLinearPCMBitDepthKey: float ? 32 : 16, AVLinearPCMIsFloatKey: float, AVLinearPCMIsBigEndianKey: false,
                                       AVLinearPCMIsNonInterleaved: false]
        do {
            // 쓰는 쪽은 블록을 나가며 닫힌다. 닫힌 뒤에 읽는다.
            do {
                let f = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
                guard let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(count)), let to = b.floatChannelData else { return nil }
                b.frameLength = AVAudioFrameCount(count)
                if pair { for i in 0..<count { to[1][i] = 0 } }
                for i in 0..<count { to[0][i] = 0.2 * sin(Float(i) * 2 * .pi * 220 / Float(rate)) }
                try f.write(from: b)
            }
            return try CheckSound.samples(url.path)
        } catch {
            print("소리를 쓰거나 읽지 못함: \(error.localizedDescription)")
            return nil
        }
    }
    func read(_ name: String, rate: Double, float: Bool, count: Int) -> Int? { sound(name, rate: rate, float: float, count: count)?.count }
    do {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    } catch {
        print("임시 폴더를 만들지 못함: \(error.localizedDescription)"); exit(1)
    }
    print("== 16kHz 32비트 Float: 쓴 만큼 읽힘")
    for n in [12085, 12800, 24486, 60042] {
        let got = read("f16-\(n).wav", rate: 16000, float: true, count: n)
        check("\(n) 표본", got == n, "\(n)", got.map(String.init) ?? "못 읽음")
        if n == 24486 { check("\(n) 표본은 1.5초 이상", (got ?? 0) >= 24000, "24000 이상", got.map(String.init) ?? "못 읽음") }
    }
    print("== 표본 속도가 다른 파일: 16kHz 로 바꾼 길이")
    let short = read("i48.wav", rate: 48000, float: false, count: 48000)
    check("48kHz 16비트 1초", short.map { abs($0 - 16000) <= 1 } ?? false, "16000 에서 1 안쪽", short.map(String.init) ?? "못 읽음")
    // 1024 의 배수가 아닌 긴 길이. 잘림과 변환이 함께 돈다.
    let long = read("f48.wav", rate: 48000, float: true, count: 180126)
    check("48kHz 32비트 Float 180126 표본", long.map { abs($0 - 60042) <= 1 } ?? false, "60042 에서 1 안쪽", long.map(String.init) ?? "못 읽음")
    print("== 두 채널: 길이와 뒤 덩이의 소리")
    // 한 채널로 바꾸는 변환은 첫 채널만 쓴다(둘째 채널에만 담은 음은 0 으로 나왔다). 그래서 둘째 채널을 옮기는지는 읽은 값으로 가릴 수 없다.
    // 길이가 맞는지, 그리고 뒤 절반에 소리가 있어 여러 덩이가 제자리에 이어 붙는지를 본다.
    let two = sound("f16-2.wav", rate: 16000, float: true, count: 60042, pair: true)
    check("두 채널 60042 표본", two?.count == 60042, "60042", two.map { String($0.count) } ?? "못 읽음")
    let loud = two.map { $0.suffix($0.count / 2).map(abs).max() ?? 0 } ?? 0
    check("두 채널의 뒤 절반에 소리가 있음", loud > 0.05, "0.05 넘음", String(format: "%.3f", loud))
    print("== 앞 판의 목소리 기록이 남았는지")
    check("빈 폴더", !Voice.kept(in: dir), "없음", Voice.kept(in: dir) ? "있음" : "없음")
    FileManager.default.createFile(atPath: dir.appending(path: "voice.json").path, contents: Data("{}".utf8))
    check("기록이 있는 폴더", Voice.kept(in: dir), "있음", Voice.kept(in: dir) ? "있음" : "없음")
    try? FileManager.default.removeItem(at: dir)
    check("임시 폴더를 지움", !FileManager.default.fileExists(atPath: dir.path), "없음", FileManager.default.fileExists(atPath: dir.path) ? "남음" : "없음")
    // 통과해도 맺음 줄은 찍는다. 묶음 스크립트가 이 줄과 실패 줄만 걸러 본다.
    print("점검 \(checked)개 가운데 실패 \(failed)개")
    exit(failed == 0 ? 0 : 1)
} else if arguments.first == "--ask-check" {
    // 점검: 승인 창이 무엇을 어디서 왜 하는지와 승인·취소의 결과를 빠짐없이 보이는지, 가장 길어도 창을 넘치지 않는지 센다. 창을 화면에 내놓지 않는다.
    MainActor.assumeIsolated {
        var failed = 0, checked = 0
        func check(_ name: String, _ got: String, _ want: String) {
            checked += 1
            if got != want { failed += 1 }
            print("\(got == want ? "통과" : "실패") | \(name) | 기대 \(want) | 나온 것 \(got)")
        }
        check("앱이 단추 이름을 보고 잡은 일", Ask(what: "'보내기' 누르기", app: "Mail").question, "Mail에서 '보내기' 버튼을 누를까요?")
        check("메신저에서 누르는 Return", Ask(what: "메시지 보내기", app: "Slack").question, "Slack에서 메시지를 보낼까요?")
        check("보내기 단축키", Ask(what: "보내기 단축키 누르기", app: "Mail").question, "Mail에서 보내기 단축키를 누를까요?")
        check("휴지통", Ask(what: "파일을 휴지통으로 옮기기", app: "Finder").question, "고른 파일을 휴지통으로 옮길까요?")
        check("값 치르기 단추", Ask(what: "'₩9,900 결제' 누르기").question, "'₩9,900 결제' 버튼을 누를까요?")
        check("비서가 물음으로 적은 글은 그대로", Ask(what: "김 대리에게 이 메일을 보낼까요?", app: "Mail").question, "김 대리에게 이 메일을 보낼까요?")
        check("물음이 아닌 글에는 물음만 붙임", Ask(what: "메모 1개를 지웁니다").question, "메모 1개를 지웁니다. 진행할까요?")
        check("이름으로 끝나는 글", Ask(what: "스크립트 실행").question, "스크립트 실행, 진행할까요?")
        check("보통 물음에는 덧붙는 줄이 없음", "\(Ask(what: "메시지 보내기", app: "Slack").rows.count)", "0")
        check("전문이 딸린 물음", Ask(what: "스크립트 실행", detail: "ls").rows.first?.body ?? "", "아래 글을 그대로 넣습니다. 그 안의 명령이 실제로 실행될 수 있습니다.")
        check("소리로 읽는 물음", Ask(what: "'보내기' 누르기", app: "Slack").spoken, "Slack에서 '보내기' 버튼을 누를까요?")

        // 메신저에서 누르는 Return: 검색 칸과 목록에서는 묻지 않고, 글을 써서 보내는 칸에서는 이름에 무엇이 들어 있든 묻는다.
        func enter(_ focus: String...) -> String { Guard.key(["return"], bundle: "com.tinyspeck.slackmacgap", focus: focus) == nil ? "묻지 않음" : "물음" }
        check("Slack 의 검색 칸", enter("AXComboBox", "질문"), "묻지 않음")
        check("카카오톡의 검색 칸", enter("AXTextField", "AXSearchField"), "묻지 않음")
        check("대화 목록", enter("AXTable"), "묻지 않음")
        check("메시지 칸", enter("AXTextArea", "공지에 메시지 보내기"), "물음")
        check("이름에 찾기가 든 대화방의 글 칸", enter("AXTextArea", "맛집 찾기 모임"), "물음")
        check("부모 이름이 검색인 글 칸", enter("AXTextArea", "AXScrollArea", "검색"), "물음")
        check("이름에 research 가 든 한 줄 칸", enter("AXTextField", "research"), "물음")
        check("초점을 읽지 못함", enter(), "물음")

        // 바로 시킨 일은 묻지 않는다. 잃는 일, 전문이 딸린 물음, 일정으로 시작한 일은 시킨 일이어도 묻는다.
        func ordered(_ what: String, asked: Bool = true, harmless: Bool = true, detail: String? = nil, scheduled: Bool = false) -> String {
            Guard.ordered(what, asked: asked, harmless: harmless, detail: detail, scheduled: scheduled) ? "묻지 않음" : "물음"
        }
        check("시킨 메시지 보내기", ordered("김민수 님에게 이 메시지를 보낼까요?"), "묻지 않음")
        check("시킨 등록", ordered("이 일정을 등록할까요?"), "묻지 않음")
        check("시킨 일의 보내기 단추", ordered("'보내기' 누르기"), "묻지 않음")
        check("시킨 일의 보내기 단축키", ordered("보내기 단축키 누르기"), "묻지 않음")
        check("시키지 않은 보내기", ordered("김민수 님에게 이 메시지를 보낼까요?", asked: false), "물음")
        check("비서가 잃는 것이 있다고 본 일", ordered("이 설정으로 바꿀까요?", harmless: false), "물음")
        check("일정으로 시작한 일", ordered("이 메시지를 보낼까요?", scheduled: true), "물음")
        check("전문이 딸린 일", ordered("이 글을 넣을까요?", detail: "ls"), "물음")
        for what in ["메모 3개를 지울까요?", "'삭제' 누르기", "기존 파일을 덮어쓸까요?", "9,900원을 보낼까요?", "'결제하기' 누르기", "'Delete' 누르기", "터미널 명령 실행", "파일을 휴지통으로 옮기기", "이 폴더의 권한을 바꿀까요?"] {
            check("시켰어도 묻는 일: \(what)", ordered(what), "물음")
        }
        check("보내기와 삭제가 함께 걸리면 삭제를 앞세움", Guard.click(names: ["보내기", "삭제"], bundle: "com.apple.mail") ?? "없음", "'삭제' 누르기")

        // 비서가 적을 수 있는 가장 긴 글(두뇌의 도구 뜻풀이가 막는 길이)과 전문, 안내까지 모두 붙은 창.
        func long(_ n: Int) -> String { String(String(repeating: "가나다라 마바사아 ", count: n).prefix(n)) }
        @MainActor func height(_ a: Ask, note: Bool, save: String? = nil) -> CGFloat {
            let m = PanelModel()
            m.mode = .working; m.hearing = true; m.task = "메일 보내 줘"
            m.questionRows = a.rows; m.questionTitle = a.question; m.questionDetail = a.detail; m.question = a.what
            if note { m.questionNote = Approval.guide }
            let v = NSHostingView(rootView: PanelView(model: m, wave: Wave()))
            let w = NSWindow(contentRect: CGRect(origin: .zero, size: StatusPanel.size), styleMask: .borderless, backing: .buffered, defer: false)
            w.contentView = v
            for _ in 0..<10 { v.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.03)) }
            if let save, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                // 흰 글씨라 바탕을 깔아야 읽힌다.
                w.backgroundColor = .darkGray
                v.wantsLayer = true
                v.layer?.backgroundColor = NSColor.darkGray.cgColor
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(filePath: save))
            }
            return m.solid.height
        }
        let dir = arguments.dropFirst().first
        let usual = height(Ask(what: "'보내기' 누르기", app: "Slack"), note: false, save: dir.map { $0 + "/ask-usual.png" })
        let most = height(Ask(what: long(120), detail: long(3000), app: "Google Chrome"), note: true, save: dir.map { $0 + "/ask-most.png" })
        print("높이: 보통 \(Int(usual)), 가장 긴 것 \(Int(most)), 창 \(Int(StatusPanel.size.height))")
        check("높이를 쟀음", usual > 60 && most > usual ? "예" : "아니오", "예")
        check("가장 길어도 창 안에 듦", most <= StatusPanel.size.height ? "예" : "아니오", "예")
        print("점검 \(checked)개 가운데 실패 \(failed)개")
        exit(failed == 0 ? 0 : 1)
    }
} else if arguments.first == "--setup-check" {
    // 점검: 처음 설정이 Node.js 가 있고 없음에 따라 어느 단계를 보이는지 화면 없이 센다. 이 맥에서 Node.js 를 찾거나 설치하지 않는다.
    MainActor.assumeIsolated {
        var failed = 0, checked = 0
        func check(_ name: String, _ got: String, _ want: String) {
            checked += 1
            if got != want { failed += 1 }
            print("\(got == want ? "통과" : "실패") | \(name) | 기대 \(want) | 나온 것 \(got)")
        }
        @MainActor func shown(_ m: OnboardingModel) -> String { m.steps.map { "\($0)" }.joined(separator: " ") }
        let four = "welcome connect permissions tryIt guide", five = "welcome node connect permissions tryIt guide"

        var m = OnboardingModel()
        m.looked("/x/node")
        check("처음부터 있으면 단계가 없음", shown(m), four)
        m.next()
        check("처음부터 있으면 바로 연결로", "\(m.step)", "connect")
        m.back()
        check("연결에서 이전은 처음으로", "\(m.step)", "welcome")

        m = OnboardingModel()
        var told = 0
        m.onNode = { told += 1 }
        m.looked(nil)
        check("없으면 단계가 생김", shown(m), five)
        m.next()
        check("없으면 Node.js 단계로", "\(m.step)", "node")
        m.installed(.started)
        m.installed(.failed("끊김"))
        check("설치에 실패해도 그 단계에 남음", "\(m.step) \(m.node)", "node missing")
        check("설치 실패가 로그인 상태를 바꾸지 않음", "\(m.link)", "waiting")
        m.looked(nil)
        check("없는 동안에는 알리지 않음", "\(told)", "0")
        m.looked("/x/node")
        check("설치되면 두뇌를 띄우라고 한 번 알림", "\(told)", "1")
        check("설치돼도 보던 단계에 그대로 있음", "\(m.step)", "node")
        m.next()
        check("설치 뒤 다음은 연결", "\(m.step)", "connect")

        m = OnboardingModel()
        m.looked(nil)
        m.next()
        m.installed(.started)
        m.next()
        m.installed(.failed("끊김"))
        check("설치하다 미루고 넘어가도 로그인 실패로 보이지 않음", "\(m.step) \(m.link)", "connect waiting")

        m = OnboardingModel()
        m.next()
        check("아직 찾는 중이면 지나치지 않고 기다림", "\(m.step)", "node")
        m.looked("/x/node")
        m.next()
        check("찾는 중에 있는 것으로 밝혀지면 연결로", "\(m.step)", "connect")
        check("그때는 진행 막대에서 단계가 빠짐", shown(m), four)

        print("점검 \(checked)개 가운데 실패 \(failed)개")
        exit(failed == 0 ? 0 : 1)
    }
} else if arguments.first == "--hint-check" {
    // 점검: 켜는 법 말풍선이 뜨고 사라지는 조건과 자리 셈을 화면 없이 몬다. 저장은 메모리 값에만 하고 사용자 설정은 읽지도 쓰지도 않는다.
    MainActor.assumeIsolated {
        var failed = 0, checked = 0
        func check(_ name: String, _ got: String, _ want: String) {
            checked += 1
            if got != want { failed += 1 }
            print("\(got == want ? "통과" : "실패") | \(name) | 기대 \(want) | 나온 것 \(got)")
        }
        /// 실행을 넘어 남는 값 노릇을 하는 메모리 저장소. 쓴 횟수도 센다.
        final class Box { var saved = LipsHint.Saved(); var writes = 0 }
        func run(_ box: Box, limit: Int = LipsHint.limit) -> LipsHint {
            LipsHint(limit: limit, read: { box.saved }, write: { box.saved = $0; box.writes += 1 })
        }
        /// 사건을 차례로 넣고 사건마다의 답을 적는다.
        func play(_ h: inout LipsHint, _ events: [LipsHint.Event]) -> String {
            events.map { h.handle($0) ? "뜸" : "감춤" }.joined(separator: " ")
        }
        func kept(_ box: Box) -> String { "눌러 봄 \(box.saved.done ? "예" : "아니오"), 뜬 실행 \(box.saved.shows)" }

        print("== 조건")
        var box = Box()
        var h = run(box)
        check("처음 실행: 처음 설정 없이 뜸", play(&h, [.launch]), "뜸")
        check("처음 실행: 한 번 셈", kept(box), "눌러 봄 아니오, 뜬 실행 1")
        check("누르면 사라짐", play(&h, [.pressed, .mode(.listening), .mode(.off)]), "감춤 감춤 감춤")
        check("누르면 눌러 봄으로 적음", kept(box), "눌러 봄 예, 뜬 실행 1")
        h = run(box)
        check("눌러 본 뒤의 실행: 안 뜸", play(&h, [.launch, .mode(.listening)]), "감춤 감춤")

        box = Box()
        h = run(box)
        check("안 누름, 첫 실행", play(&h, [.launch, .mode(.listening), .mode(.off)]), "뜸 뜸 뜸")
        h = run(box)
        check("안 누름, 둘째 실행", play(&h, [.launch]), "뜸")
        check("안 누름, 둘째 실행까지 셈", kept(box), "눌러 봄 아니오, 뜬 실행 2")
        check("한도를 채운 실행 안에서는 감췄다 다시 보여도 뜸", play(&h, [.character(shown: false), .character(shown: true)]), "감춤 뜸")
        h = run(box)
        check("안 누름, 셋째 실행: 안 뜸", play(&h, [.launch, .mode(.listening), .mode(.off)]), "감춤 감춤 감춤")
        check("안 누름, 셋째 실행: 더 세지 않음", kept(box), "눌러 봄 아니오, 뜬 실행 2")

        box = Box()
        h = run(box, limit: 3)
        _ = play(&h, [.launch]); h = run(box, limit: 3); _ = play(&h, [.launch]); h = run(box, limit: 3)
        check("한도를 3 으로 주면 셋째 실행에도 뜸", play(&h, [.launch]), "뜸")
        h = run(box, limit: 3)
        check("한도를 3 으로 주면 넷째 실행에는 안 뜸", play(&h, [.launch]), "감춤")

        box = Box()
        h = run(box)
        check("실행 시작 전에는 안 뜸", play(&h, [.mode(.off), .character(shown: true)]), "감춤 감춤")
        check("실행 시작 전에는 안 셈", kept(box), "눌러 봄 아니오, 뜬 실행 0")

        box = Box()
        h = run(box)
        check("처음 설정 창이 떠 있으면 안 뜸", play(&h, [.onboarding(open: true), .launch, .mode(.listening), .mode(.off)]), "감춤 감춤 감춤 감춤")
        check("처음 설정 창이 떠 있으면 안 셈", kept(box), "눌러 봄 아니오, 뜬 실행 0")
        check("처음 설정 창이 닫히면 뜸", play(&h, [.onboarding(open: false)]), "뜸")
        check("처음 설정을 다시 열면 그동안 감추고, 닫으면 다시 뜸", play(&h, [.onboarding(open: true), .onboarding(open: false)]), "감춤 뜸")

        box = Box()
        h = run(box)
        check("캐릭터가 숨겨져 있으면 안 뜸", play(&h, [.character(shown: false), .launch]), "감춤 감춤")
        check("캐릭터가 숨겨져 있으면 안 셈", kept(box), "눌러 봄 아니오, 뜬 실행 0")
        check("캐릭터를 보이면 뜸", play(&h, [.character(shown: true)]), "뜸")

        box = Box()
        h = run(box)
        check("한 실행에 여러 번 뜸", play(&h, [.launch, .character(shown: false), .character(shown: true), .onboarding(open: true), .onboarding(open: false), .mode(.speaking), .mode(.off)]), "뜸 감춤 뜸 감춤 뜸 감춤 뜸")
        check("한 실행에 여러 번 떠도 한 번만 셈", kept(box), "눌러 봄 아니오, 뜬 실행 1")
        check("한 실행에 여러 번 떠도 한 번만 씀", "\(box.writes)", "1")

        box = Box()
        h = run(box)
        check("처음 설정 중에 누른 것도 눌러 봄", play(&h, [.onboarding(open: true), .launch, .pressed, .onboarding(open: false)]), "감춤 감춤 감춤 감춤")
        check("처음 설정 중에 누르면 뜬 적 없이 끝", kept(box), "눌러 봄 예, 뜬 실행 0")

        print("== 실제 순서")
        box = Box()
        h = run(box)
        check("(가) 처음 설정을 끝까지: 창 열림, 실행, 듣는 중, 일하는 중, 말하는 중, 듣는 중, 창 닫힘",
              play(&h, [.onboarding(open: true), .launch, .mode(.listening), .mode(.working), .mode(.speaking), .mode(.listening), .onboarding(open: false)]),
              "감춤 감춤 감춤 감춤 감춤 감춤 뜸")
        check("(가) 한 번 셈", kept(box), "눌러 봄 아니오, 뜬 실행 1")

        box = Box()
        h = run(box)
        check("(나) 창 닫힘이 일하는 중에 옴: 쉬게 되면 뜸",
              play(&h, [.onboarding(open: true), .launch, .mode(.listening), .mode(.working), .onboarding(open: false), .mode(.listening)]),
              "감춤 감춤 감춤 감춤 감춤 뜸")
        check("(다) 그 뒤 새 일: 접히고 쉬어도 안 뜸", play(&h, [.mode(.working), .mode(.speaking), .mode(.listening), .mode(.off)]), "감춤 감춤 감춤 감춤")
        check("(다) 접어도 눌러 봄으로 적지 않음", kept(box), "눌러 봄 아니오, 뜬 실행 1")
        h = run(box)
        check("(다) 다음 실행에는 뜸", play(&h, [.launch]), "뜸")
        check("(다) 다음 실행까지 셈", kept(box), "눌러 봄 아니오, 뜬 실행 2")

        box = Box()
        h = run(box)
        _ = play(&h, [.launch, .mode(.listening), .mode(.working), .mode(.listening)])
        check("접은 뒤 같은 실행: 캐릭터를 숨겼다 보여도, 처음 설정을 다시 열었다 닫아도 안 뜸",
              play(&h, [.character(shown: false), .character(shown: true), .onboarding(open: true), .onboarding(open: false)]), "감춤 감춤 감춤 감춤")
        check("접은 뒤 같은 실행: 더 세지 않음", kept(box), "눌러 봄 아니오, 뜬 실행 1")
        check("접은 뒤 입술을 누름: 안 뜸", play(&h, [.pressed]), "감춤")
        check("접은 뒤 입술을 누름: 눌러 봄으로 적음", kept(box), "눌러 봄 예, 뜬 실행 1")
        h = run(box)
        check("접은 뒤 입술을 누름: 다음 실행에도 안 뜸", play(&h, [.launch]), "감춤")

        // 순서의 뜻을 적어 두는 판이다. LipsHint 의 성질을 볼 뿐이고, Controller 가 사건을 이 순서로 넘기는지는 보지 않는다.
        box = Box()
        h = run(box)
        check("실행 시작이 처음 설정 창 열림보다 먼저 오면 한순간 뜸", play(&h, [.launch, .onboarding(open: true)]), "뜸 감춤")
        check("실행 시작이 먼저 오면 창 뒤에서 세어짐(그래서 창 열림을 먼저 넘긴다)", kept(box), "눌러 봄 아니오, 뜬 실행 1")

        box = Box()
        h = run(box)
        check("(라) 창 닫힘(일하는 중), 말하는 중, 일하는 중, 듣는 중: 같은 일이라 접지 않음",
              play(&h, [.onboarding(open: true), .launch, .mode(.listening), .mode(.working), .onboarding(open: false), .mode(.speaking), .mode(.working), .mode(.listening)]),
              "감춤 감춤 감춤 감춤 감춤 감춤 감춤 뜸")

        box = Box()
        h = run(box)
        check("꺼진 채 일을 시작해도(글 칸) 접음", play(&h, [.launch, .mode(.working), .mode(.off)]), "뜸 감춤 감춤")
        box = Box()
        h = run(box)
        check("일 없이 말만 하고 쉬면 다시 뜸", play(&h, [.launch, .mode(.listening), .mode(.speaking), .mode(.listening)]), "뜸 뜸 감춤 뜸")
        box = Box()
        h = run(box)
        check("처음 설정 창이 떠 있는 동안의 일은 접음으로 세지 않음",
              play(&h, [.onboarding(open: true), .launch, .mode(.working), .mode(.listening), .mode(.working), .mode(.listening), .onboarding(open: false)]),
              "감춤 감춤 감춤 감춤 감춤 감춤 뜸")

        box = Box()
        h = run(box)
        check("(마) 답을 읽는 중에 새 일: 실행, 듣는 중, 말하는 중, 일 시작, 일하는 중, 듣는 중",
              play(&h, [.launch, .mode(.listening), .mode(.speaking), .task, .mode(.working), .mode(.listening)]),
              "뜸 뜸 감춤 감춤 감춤 감춤")
        check("(마) 한 번 셈", kept(box), "눌러 봄 아니오, 뜬 실행 1")
        box = Box()
        h = run(box)
        check("(바) 처음 설정 창이 열린 채 시작한 일은 접지 않음: 창 열림, 실행, 일 시작, 일하는 중, 듣는 중, 창 닫힘",
              play(&h, [.onboarding(open: true), .launch, .task, .mode(.working), .mode(.listening), .onboarding(open: false)]),
              "감춤 감춤 감춤 감춤 감춤 뜸")
        box = Box()
        h = run(box)
        check("실행 시작 전의 일 시작은 접지 않음", play(&h, [.task, .launch]), "감춤 뜸")

        box = Box()
        h = run(box)
        check("자리가 없으면 안 뜸", play(&h, [.room(enough: false), .launch]), "감춤 감춤")
        check("자리가 없어 안 띄운 것은 안 셈", kept(box), "눌러 봄 아니오, 뜬 실행 0")
        check("자리가 생기면 뜸", play(&h, [.room(enough: true)]), "뜸")
        check("자리가 생겨 뜨면 셈", kept(box), "눌러 봄 아니오, 뜬 실행 1")
        check("뜬 뒤 자리가 없어지면 감추고, 다시 생기면 뜸", play(&h, [.room(enough: false), .room(enough: true)]), "감춤 뜸")
        check("자리가 오가도 한 번만 셈", kept(box), "눌러 봄 아니오, 뜬 실행 1")

        print("== 자리")
        // 입술 네모는 실제와 같은 크기. 말풍선 크기는 본보기 값이다(진짜 창에서 잰 폭은 217). 화면은 메뉴 막대 아래의 쓸 수 있는 네모.
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let bubble = CGSize(width: 250, height: 30)
        func lips(midX: CGFloat) -> CGRect { CGRect(x: midX - 41, y: screen.maxY - 52, width: 82, height: 51) }
        func spot(_ name: String, _ l: CGRect, _ size: CGSize, in s: CGRect, left: Bool) {
            let p = LipsHint.place(lips: l, size: size, screen: s)
            let r = CGRect(origin: p.origin, size: size)
            check("\(name): 자리 있음", LipsHint.fits(lips: l, size: size, screen: s) ? "있음" : "없음", "있음")
            check("\(name): 쪽", p.left ? "왼쪽" : "오른쪽", left ? "왼쪽" : "오른쪽")
            check("\(name): 입술 네모와 안 겹침", r.intersects(l) ? "겹침" : "안 겹침", "안 겹침")
            check("\(name): 입술의 그쪽 옆에 있음", (left ? r.maxX <= l.minX : r.minX >= l.maxX) ? "예" : "아니오", "예")
            check("\(name): 화면 안", s.contains(r) ? "안" : "밖", "안")
            check("\(name): 화면 끝에서 8pt 안쪽", r.minX >= s.minX + 8 && r.maxX <= s.maxX - 8 ? "예" : "아니오", "예")
            check("\(name): 아래 끝이 입술 아래 끝에서 12pt 위를 넘지 않음", r.minY >= l.minY + LipsHint.tuck ? "예" : "아니오", "예")
            check("\(name): 위 끝이 입술 위 끝을 넘지 않음", r.maxY <= l.maxY ? "예" : "아니오", "예")
        }
        spot("가운데", lips(midX: screen.midX), bubble, in: screen, left: false)
        spot("오른쪽 끝으로 비킴", lips(midX: screen.maxX - 8 - 41 - 12), bubble, in: screen, left: true)
        spot("오른쪽이 1pt 모자람", lips(midX: screen.maxX - 41 - LipsHint.gap - 250 - LipsHint.edge + 1), bubble, in: screen, left: true)
        spot("오른쪽이 꼭 맞음", lips(midX: screen.maxX - 41 - LipsHint.gap - 250 - LipsHint.edge), bubble, in: screen, left: false)
        spot("왼쪽 끝으로 비킴", lips(midX: screen.minX + 8 + 41 + 12), bubble, in: screen, left: false)
        spot("키가 큰 말풍선", lips(midX: screen.midX), CGSize(width: 250, height: 38), in: screen, left: false)
        // 둘째 모니터: 원점이 0 이 아니다.
        let second = CGRect(x: 1440, y: 200, width: 1920, height: 1055)
        func lips2(midX: CGFloat) -> CGRect { CGRect(x: midX - 41, y: second.maxY - 52, width: 82, height: 51) }
        spot("둘째 모니터 가운데", lips2(midX: second.midX), bubble, in: second, left: false)
        spot("둘째 모니터 오른쪽 끝", lips2(midX: second.maxX - 60), bubble, in: second, left: true)
        spot("둘째 모니터 왼쪽 끝", lips2(midX: second.minX + 60), bubble, in: second, left: false)

        // 좁은 화면: 입술이 가운데면 양쪽에 말풍선 폭과 틈, 끝 여백이 다 남아야 자리가 있다. 화면 폭이 말풍선 폭의 두 배에 106 을 더한 것부터다.
        // 말풍선 폭 250 은 셈을 보려는 본보기 값이고 그때는 606 부터다. 지금 글로 진짜 창에서 잰 폭은 217 이고 그때는 540 부터다. 폭은 글과 글꼴을 따라 달라진다.
        /// midX 는 화면 왼쪽 끝에서 잰 입술 가운데. origin 은 화면 왼쪽 끝의 자리(둘째 모니터는 0 이 아니다).
        func room(_ name: String, width: CGFloat, origin: CGFloat = 0, midX: CGFloat? = nil, bubble: CGSize = bubble, _ want: Bool) {
            let s = CGRect(x: origin, y: 0, width: width, height: 875)
            let x = midX.map { s.minX + $0 } ?? s.midX
            let l = CGRect(x: x - 41, y: s.maxY - 52, width: 82, height: 51)
            check(name, LipsHint.fits(lips: l, size: bubble, screen: s) ? "있음" : "없음", want ? "있음" : "없음")
        }
        room("폭 606 가운데: 꼭 맞음", width: 606, true)
        room("폭 605 가운데: 1pt 모자람", width: 605, false)
        room("폭 600 가운데", width: 600, false)
        room("폭 600, 입술이 왼쪽 끝으로 비킴", width: 600, midX: 8 + 41 + 12, true)
        room("폭 600, 입술이 오른쪽 끝으로 비킴", width: 600, midX: 600 - 8 - 41 - 12, true)
        room("폭 300: 어디에 둬도 없음", width: 300, midX: 8 + 41, false)
        // 원점이 0 이 아닌 좁은 화면. 화면의 끝 자리 대신 폭을 쓰거나 왼쪽 끝을 빼먹은 셈을 잡는다.
        room("오른쪽 모니터(원점 1440) 폭 600, 입술이 왼쪽 끝: 오른쪽에 자리", width: 600, origin: 1440, midX: 8 + 41 + 12, true)
        room("오른쪽 모니터(원점 1440) 폭 300: 어디에 둬도 없음", width: 300, origin: 1440, midX: 300 - 8 - 41, false)
        room("왼쪽 모니터(원점 -600) 폭 600, 입술이 오른쪽 끝: 왼쪽에 자리", width: 600, origin: -600, midX: 600 - 8 - 41 - 12, true)
        room("왼쪽 모니터(원점 -300) 폭 300: 어디에 둬도 없음", width: 300, origin: -300, midX: 8 + 41, false)
        room("오른쪽 모니터(원점 1440) 폭 605 가운데: 1pt 모자람", width: 605, origin: 1440, false)
        let real = CGSize(width: 217, height: 30)
        room("잰 폭 217: 폭 540 가운데는 꼭 맞음", width: 540, bubble: real, true)
        room("잰 폭 217: 폭 539 가운데는 1pt 모자람", width: 539, bubble: real, false)

        print("== 키보드 그림")
        for (i, row) in KeyPicture.rows.enumerated() { check("줄 \(i + 1) 폭", "\(row.reduce(0) { $0 + $1.width })", "\(KeyPicture.span)") }
        let ids = KeyPicture.rows.joined().map(\.id)
        check("글쇠 이름이 겹치지 않음", "\(Set(ids).count)", "\(ids.count)")
        @MainActor func lit(_ code: Int, _ mods: Int) -> String { KeyPicture.lit(code: code, mods: mods).sorted().joined(separator: " ") }
        check("듣기 ⌃⌥Space", lit(kVK_Space, controlKey | optionKey), "control option space")
        check("글 ⌃⌥Return", lit(kVK_Return, controlKey | optionKey), "control option return")
        check("바꾼 조합 ⇧⌘K", lit(kVK_ANSI_K, shiftKey | cmdKey), "command k shift")
        check("그림에 없는 글쇠는 조합 글쇠만", lit(kVK_Home, controlKey), "control")
        check("그림에 없는 글쇠도 이름은 적음", KeyPicture.caps(code: kVK_Home, mods: controlKey).map(\.name).joined(separator: " "), "control home")
        check("글 단축키 기본값", "\(Prefs.usualTypeKey(hot: (kVK_Space, controlKey | optionKey)) == (kVK_Return, controlKey | optionKey))", "true")
        check("듣기가 ⌃⌥Return 이면 겹치지 않음", "\(Prefs.usualTypeKey(hot: (kVK_Return, controlKey | optionKey)) == (kVK_Return, controlKey | optionKey | shiftKey))", "true")

        // 통과해도 맺음 줄은 찍는다. 묶음 스크립트가 이 줄과 실패 줄만 걸러 본다.
        print("점검 \(checked)개 가운데 실패 \(failed)개")
        exit(failed == 0 ? 0 : 1)
    }
} else if arguments.first == "--script-check" {
    // 점검: 넣을 글의 내용 검사(셸 부르기, 파일 지우기, 무조건 막기)와 전문 승인의 판정을 화면 없이 센다.
    ScriptCheck.run()
} else if arguments.first == "--heard-check" {
    // 점검: 들은 말 가운데 비서에게 한 말만 알약에 나오는지를 화면에 띄우지 않고 센다.
    Task { @MainActor in await HeardCheck.run() }
    app.run()
} else {
    // 보통 실행. 이 갈래가 아는 옵션 밖의 것이 있으면 뜨지 않고 끝낸다.
    if let bad = Launch.unknown(in: arguments) {
        print("모르는 옵션이거나 값이 빠졌다: \(bad). 앱을 띄우지 않고 끝낸다.")
        exit(2)
    }
    let controller = MainActor.assumeIsolated {
        let probe = (value("--do") ?? value("--do-audio").map { _ in "" }).map { Probe(text: $0, dryRun: arguments.contains("--dry-run"), approve: arguments.contains("--approve"),
                                              stopAfter: value("--stop-after").flatMap(Double.init),
                                              audio: value("--do-audio").map { URL(filePath: $0) }) }
        return Controller(probe: probe)
    }
    app.delegate = controller
    // delegate 는 약한 참조라 실행 내내 붙잡아 둔다.
    withExtendedLifetime(controller) { app.run() }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
