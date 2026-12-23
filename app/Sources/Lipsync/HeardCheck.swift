import SwiftUI

/// 점검: 들은 말 가운데 비서에게 한 말로 가려진 것만 알약에 나오는지를 화면 없이 본다.
@MainActor
enum HeardCheck {
    static func run() async -> Never {
        var failed = 0, checked = 0
        func check(_ name: String, _ got: String?, _ want: String?) {
            checked += 1
            if got != want { failed += 1 }
            print("\(got == want ? "통과" : "실패") | \(name) | 기대 \(want ?? "없음") | 나온 것 \(got ?? "없음")")
        }
        func check(_ name: String, _ got: Bool, _ want: Bool) { check(name, got ? "예" : "아니오", want ? "예" : "아니오") }

        // 쉬던 중에 마이크로 들린 말
        var w = HeardWords()
        check("쉬던 중의 말: 가리기 전에는 적지 않음", w.came(1, "어제 회의가", gated: true, fresh: true), nil)
        check("쉬던 중의 말: 가리는 중", w.judging, true)
        check("무시한 말은 적지 않음", w.judged(1, heeded: false), nil)
        check("무시한 말은 하는 일이 되지 않음", w.began(), nil)
        w.ended()
        _ = w.came(2, "계산기 열어 줘", gated: true, fresh: true)
        check("받아들인 말은 적음", w.judged(2, heeded: true), "계산기 열어 줘")
        check("받아들이면 가리는 중이 아님", w.judging, false)
        check("같은 말의 판정이 또 와도 다시 적지 않음", w.judged(2, heeded: true), nil)
        check("받아들인 말이 하는 일이 됨", w.began(), "계산기 열어 줘")
        check("하는 일로 올리는 것은 한 번", w.began(), nil)

        // 일하는 중에 들린 말
        check("일하는 중의 말: 가리기 전에는 적지 않음", w.came(3, "점심 뭐 먹지", gated: true, fresh: false), nil)
        check("일하는 중의 말: 하던 일의 알약을 거두지 않음", w.judging, false)
        check("가리는 사이 조작이 나가도 주변 말이 하는 일이 되지 않음", w.began(), nil)
        _ = w.came(4, "굵게도 해 줘", gated: true, fresh: false)
        check("겹쳐 들린 말: 무시", w.judged(3, heeded: false), nil)
        check("겹쳐 들린 말: 받아들임", w.judged(4, heeded: true), "굵게도 해 줘")
        w.ended()
        check("일이 끝나면 하는 일로 남지 않음", w.began(), nil)

        // 가리지 않는 말
        check("글로 넣은 말은 바로 적음", w.came(5, "메모 열어 줘", gated: false, fresh: true), "메모 열어 줘")
        check("글로 넣은 말은 가리는 중이 아님", w.judging, false)
        w.ended()
        _ = w.came(6, "그러니까", gated: true, fresh: true)
        w.shown()
        check("앱이 시킨 일이나 멈춤이 오면 가리는 중이 아님", w.judging, false)

        // 알약: 진짜 뷰를 화면에 내놓지 않은 창에 놓고 그려진 내용의 높이로 알약이 있는지 본다.
        let m = PanelModel()
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: StatusPanel.size), styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: PanelView(model: m, wave: Wave()))
        func height() async -> CGFloat {
            for _ in 0..<6 {
                window.contentView?.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(100))
            }
            return m.solid.height
        }
        m.mode = .listening
        let bare = await height()
        check("알약 높이를 잴 수 있음", bare > 0, true)
        m.heard = "어제 회의에서 나온 얘기"
        check("듣는 중에 들리는 말: 알약 없음", await height() > bare, false)
        m.mode = .working; m.judging = true
        check("쉬던 중의 말을 가리는 중: 알약 없음", await height() > bare, false)
        m.judging = false; m.taken = "계산기 열어 줘"
        check("받아들인 말: 알약 있음", await height() > bare, true)

        print("점검 \(checked)개 가운데 실패 \(failed)개")
        exit(failed == 0 ? 0 : 1)
    }
}
