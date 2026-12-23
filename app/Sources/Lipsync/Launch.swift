import Foundation

/// 보통 실행(메뉴 막대 앱, 그리고 --do 점검 실행)이 받는 인자를 가린다. 값만 다룬다.
/// 점검 옵션의 오타나 빠진 값이 보통 실행으로 떨어져 앱이 뜨면 화면과 마이크를 쓰고 사용자의 설정 값을 건드린다. 그런 인자를 찾아 준다.
enum Launch {
    /// 뒤에 값이 따라오는 옵션.
    static let valued: Set<String> = ["--do", "--do-audio", "--stop-after"]
    /// 홀로 쓰는 옵션.
    static let plain: Set<String> = ["--dry-run", "--approve"]

    /// 받아들일 수 없는 첫 인자. 모두 받아들이면 nil.
    /// 줄표 둘로 시작하는 것만 따진다. 줄표 하나로 시작하는 것은 시스템이 앱을 띄울 때 붙이는 것이라 값과 함께 지나친다.
    static func unknown(in arguments: [String]) -> String? {
        var i = 0
        while i < arguments.count {
            let a = arguments[i]
            if valued.contains(a) {
                // 값 자리는 무엇으로 시작하든 값이다. 값이 없으면 그 옵션을 돌려준다.
                guard i + 1 < arguments.count else { return a }
                i += 2
            } else if a.hasPrefix("--") {
                if !plain.contains(a) { return a }
                i += 1
            } else if a.hasPrefix("-"), a.count > 1, i + 1 < arguments.count, !arguments[i + 1].hasPrefix("-") {
                // 시스템 인자와 그 값. 줄표로 시작하지 않는 것만 값으로 보고 지나친다.
                i += 2
            } else {
                i += 1
            }
        }
        return nil
    }
}
