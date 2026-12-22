import FluidAudio
import Foundation

/// 분석 도구의 셈. 파일도 모델도 쓰지 않는다. --self-check 의 첫 부분이 손으로 계산한 값과 견준다.
enum BenchMath {
    /// 덩어리의 쓰임. 한 나눔 안에서 한 덩어리는 한 가지 쓰임만 갖는다.
    enum Role: String { case material, fit, test, anti, none }
    /// 나눌 덩어리 하나. 주인 묶음인지, 몇째 묶음인지, 등록에 쓸 수 있는지.
    struct Slot { let owner: Bool, set: Int, enrollable: Bool }

    /// 씨앗이 같으면 같은 차례를 내는 난수. 다시 돌려도 같은 나눔이 나오게 한다.
    final class Mix {
        private var state: UInt64
        init(_ seed: UInt64) { state = seed }
        func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        func below(_ n: Int) -> Int { n > 0 ? Int(next() % UInt64(n)) : 0 }
        func shuffled<T>(_ items: [T]) -> [T] {
            var a = items
            for i in stride(from: a.count - 1, to: 0, by: -1) { a.swapAt(i, below(i + 1)) }
            return a
        }
    }

    static let binNames = ["1초 미만", "1~2초", "2~4초", "4초 이상"]

    /// 비율의 95% 윌슨 구간. 0 이나 1 둘레에서도 무너지지 않는다. 분모가 0 이면 nil.
    static func wilson(_ k: Int, _ n: Int) -> (lo: Double, hi: Double)? {
        guard n > 0 else { return nil }
        let z = 1.959963984540054, count = Double(n), p = Double(k) / Double(n)
        let scale = 1 + z * z / count
        let center = (p + z * z / (2 * count)) / scale
        let half = z * (p * (1 - p) / count + z * z / (4 * count * count)).squareRoot() / scale
        return (max(0, center - half), min(1, center + half))
    }

    /// 개수가 짝수면 가운데 둘의 평균.
    static func median(_ v: [Double]) -> Double? { quantile(v, 0.5) }

    /// 작은 것부터 늘어놓고 그 자리의 값. 두 값 사이면 그 사이를 잇는다.
    static func quantile(_ v: [Double], _ p: Double) -> Double? {
        guard !v.isEmpty else { return nil }
        let s = v.sorted(), at = p * Double(s.count - 1)
        let low = Int(at.rounded(.down)), high = min(low + 1, s.count - 1)
        return s[low] + (s[high] - s[low]) * (at - Double(low))
    }

    /// 길이 구간. 길이는 표본 수 ÷ 16000 이고, 정확히 1초, 2초, 4초는 위 구간에 든다.
    static func bin(_ samples: Int) -> Int { samples < 16000 ? 0 : samples < 32000 ? 1 : samples < 64000 ? 2 : 3 }

    /// 갈린 것이 a 대 b 일 때, 두 쪽이 반반이라면 이만큼 치우칠 확률(양쪽).
    /// 항마다 로그로 셈해 갈린 것이 천 개를 넘어도 0.5 의 거듭제곱이 0 으로 내려가지 않게 한다.
    static func signTest(_ a: Int, _ b: Int) -> Double {
        let n = a + b
        guard n > 0 else { return 1 }
        let whole = lgamma(Double(n) + 1) - Double(n) * log(2.0)
        var sum = 0.0
        for i in 0...min(a, b) { sum += exp(whole - lgamma(Double(i) + 1) - lgamma(Double(n - i) + 1)) }
        return min(1, 2 * sum)
    }

    /// 점수가 한계값보다 작아야 주인이다. 앱의 판정(d < limit)과 같은 꼴.
    static func owns(_ score: Float, _ limit: Float) -> Bool { score < limit }

    /// 주인을 남으로 넘긴 수와 남을 주인으로 받은 수.
    static func tally(owner: [Float], other: [Float], _ limit: Float) -> (miss: Int, accept: Int) {
        (owner.filter { !owns($0, limit) }.count, other.filter { owns($0, limit) }.count)
    }

    /// 차례로 표 1 의 주인 놓침과 남 받음, 표 2 의 주인 놓침과 남 받음의 분자와 분모.
    /// 표 2 는 가릴 수 없어 앱이 누구 것이든 받는 덩어리를 "받음"으로 더한 것이다. 주인 쪽은 맞게 받았으니 분모에만, 주변 쪽은 남을 받았으니 분자와 분모에 더한다.
    static func tables(miss: Int, owners: Int, accept: Int, others: Int, blindOwners: Int, blindOthers: Int) -> [(k: Int, n: Int)] {
        [(miss, owners), (accept, others), (miss, owners + blindOwners), (accept + blindOthers, others + blindOthers)]
    }

    /// 같은 덩어리끼리 짝지은 두 판정에서 거짓이 참으로 바뀐 수와 참이 거짓으로 바뀐 수.
    static func flips(_ before: [Bool], _ after: [Bool]) -> (toTrue: Int, toFalse: Int) {
        var up = 0, down = 0
        for (a, b) in zip(before, after) where a != b {
            if b { up += 1 } else { down += 1 }
        }
        return (up, down)
    }

    /// 짝지은 차이의 부호 검정 값. 갈린 것이 6개보다 적으면 차이를 말할 수 없어 nil.
    /// 모두 한쪽이어도 5개까지는 우연일 확률이 0.05 를 넘는다(5개면 0.0625, 6개면 0.031).
    static func paired(_ a: Int, _ b: Int) -> Double? {
        a + b < 6 ? nil : signTest(a, b)
    }

    /// 짝지은 갈림의 이름이 맞게 붙었는지. 주인 쪽 (새로 받음 - 새로 놓침) 은 지금의 놓침 - 이 방식의 놓침,
    /// 주변 쪽 (새로 받음 - 새로 넘김) 은 이 방식의 받음 - 지금의 받음과 늘 같다. 어긋나면 이름이 뒤바뀐 것이다.
    static func pairedAgrees(gained: Int, lost: Int, blocked: Int, leaked: Int, nowMiss: Int, rowMiss: Int, nowAccept: Int, rowAccept: Int) -> Bool {
        gained - lost == nowMiss - rowMiss && leaked - blocked == rowAccept - nowAccept
    }

    /// 자료가 모자라 재지 못하는 것들. 결과 맨 위의 경고에 적는다.
    static func shortages(ambientSets: Int, fitOwners: Int, fitOthers: Int, antis: Int, testOwners: Int, testOthers: Int) -> [String] {
        var out: [String] = []
        switch ambientSets {
        case 0: out.append("주변 묶음(--kind ambient)이 없어 남을 받은 비율과 (가)는 재지 못함")
        case 1: out.append("주변 묶음이 하나뿐이라 반대 기준, 맞춤, 재기에 같은 사람이 들어가 (가)와 맞춘 방식이 낙관적일 수 있음. 남 받음은 이 한 묶음의 사람과 소리에 대한 것")
        case 2: out.append("주변 묶음이 둘뿐이라 맞춤과 재기에 같은 사람이 들어가 맞춘 방식이 낙관적일 수 있음. 남 받음은 이 두 묶음의 사람과 소리에 대한 것")
        default: break
        }
        if fitOwners == 0 { out.append("맞춤 쪽 주인 덩어리가 없어 맞춘 한계값(규칙 1, 2)의 줄은 재지 못함") }
        if fitOthers == 0 { out.append("맞춤 쪽 주변 덩어리가 없어 맞춘 한계값(규칙 1, 2)의 줄은 재지 못함") }
        if antis == 0 { out.append("반대 기준 덩어리가 없어 (가)는 재지 못함") }
        if testOwners == 0 { out.append("재기 쪽에 거리로 가릴 수 있는 주인 덩어리가 없어 견줄 방식의 주인 놓침(표 1)은 재지 못함") }
        if testOthers == 0 { out.append("재기 쪽에 거리로 가릴 수 있는 주변 덩어리가 없어 견줄 방식의 남 받음(표 1)은 재지 못함") }
        return out
    }

    /// 백분의 일 눈금의 한계값.
    static func mark(_ i: Int) -> Float { Float(Double(i) / 100) }

    /// 규칙 1: 두 틀림 비율의 합이 가장 작은 눈금. 같은 것이 여럿이면 기준점에 가장 가까운 것, 그것도 같으면 작은 쪽.
    static func rule1(owner: [Float], other: [Float], lo: Int, hi: Int, anchor: Float) -> Float? {
        guard !owner.isEmpty, !other.isEmpty, lo <= hi else { return nil }
        var best: (cost: Int, far: Double, at: Int)?
        for i in lo...hi {
            let t = tally(owner: owner, other: other, mark(i))
            // 두 비율의 합을 같은 분모로 통분한 분자. 소수로 견주지 않아 같은 값이 정확히 같게 나온다.
            let cost = t.miss * other.count + t.accept * owner.count
            let far = (abs(Double(i) / 100 - Double(anchor)) * 1_000_000).rounded()
            if let b = best, (b.cost, b.far) <= (cost, far) { continue }
            best = (cost, far, i)
        }
        return best.map { mark($0.at) }
    }

    /// 규칙 2: 맞춤의 남을 하나도 받지 않는 가장 큰 눈금. 범위 안에 없으면 범위의 가장 작은 눈금을 주고 found 가 거짓이다.
    static func rule2(other: [Float], lo: Int, hi: Int) -> (limit: Float, found: Bool)? {
        guard !other.isEmpty, lo <= hi else { return nil }
        for i in (lo...hi).reversed() where tally(owner: [], other: other, mark(i)).accept == 0 { return (mark(i), true) }
        return (mark(lo), false)
    }

    /// 덩어리마다 쓰임을 매긴다. slots 는 녹음된 차례다. mix 가 없으면 시간순 나눔, 있으면 무작위 나눔.
    /// 주인: 등록할 수 있는 것 가운데 b 개가 기준 재료, 나머지는 묶음마다 반씩 맞춤과 재기.
    /// 주변: 묶음이 셋 이상이면 묶음 단위로 반대 기준, 맞춤, 나머지 재기. 둘이면 한 묶음은 반대 기준, 다른 묶음을 반씩. 하나면 시간순 세 토막.
    static func assign(_ slots: [Slot], b: Int, mix: Mix?) -> (roles: [Role], material: [Int]) {
        var roles = Array(repeating: Role.none, count: slots.count)
        let can = slots.indices.filter { slots[$0].owner && slots[$0].enrollable }
        let material = Array((mix?.shuffled(can) ?? can).prefix(b))
        for i in material { roles[i] = .material }
        func sets(owner: Bool) -> [Int] {
            var seen: [Int] = []
            for s in slots where s.owner == owner && !seen.contains(s.set) { seen.append(s.set) }
            return seen
        }
        func members(_ set: Int, owner: Bool) -> [Int] { slots.indices.filter { slots[$0].owner == owner && slots[$0].set == set && roles[$0] != .material } }
        func halve(_ items: [Int]) {
            let order = mix?.shuffled(items) ?? items
            for (n, i) in order.enumerated() { roles[i] = n < order.count / 2 ? .fit : .test }
        }
        for set in sets(owner: true) { halve(members(set, owner: true)) }
        let around = sets(owner: false)
        let order = mix?.shuffled(around) ?? around
        if order.count >= 3 {
            for (n, set) in order.enumerated() {
                for i in members(set, owner: false) { roles[i] = n == 0 ? .anti : n == 1 ? .fit : .test }
            }
        } else if order.count == 2 {
            for i in members(order[0], owner: false) { roles[i] = .anti }
            halve(members(order[1], owner: false))
        } else if let only = order.first {
            let items = members(only, owner: false)
            let turn = mix?.shuffled([Role.anti, .fit, .test]) ?? [.anti, .fit, .test]
            for (n, i) in items.enumerated() { roles[i] = turn[n < items.count / 3 ? 0 : n < items.count * 2 / 3 ? 1 : 2] }
        }
        return (roles, material)
    }

    /// 셈을 손으로 계산한 값과 견준다. 틀린 것의 이름을 준다.
    static func check() -> (count: Int, failed: [String]) {
        var count = 0, failed: [String] = []
        func expect(_ name: String, _ ok: Bool) {
            count += 1
            if !ok { failed.append(name) }
        }
        func near(_ a: Double?, _ b: Double) -> Bool { a.map { abs($0 - b) < 0.00005 } ?? false }

        // 윌슨 구간. 20개 중 0개의 위쪽 끝은 약 16%, 30개 중 0개는 약 11%.
        expect("윌슨 0/20", near(wilson(0, 20)?.lo, 0) && near(wilson(0, 20)?.hi, 0.16113))
        expect("윌슨 0/30", near(wilson(0, 30)?.hi, 0.11351))
        expect("윌슨 5/10", near(wilson(5, 10)?.lo, 0.23659) && near(wilson(5, 10)?.hi, 0.76341))
        expect("윌슨 1/10", near(wilson(1, 10)?.lo, 0.01788) && near(wilson(1, 10)?.hi, 0.40415))
        expect("윌슨 3/40", near(wilson(3, 40)?.lo, 0.02584) && near(wilson(3, 40)?.hi, 0.19864))
        expect("윌슨 30/30", near(wilson(30, 30)?.lo, 0.88649) && near(wilson(30, 30)?.hi, 1))
        expect("윌슨 분모 0", wilson(0, 0) == nil)

        // 중간값. 짝수 개면 가운데 둘의 평균.
        expect("중간값 홀수", median([3, 1, 2]) == 2)
        expect("중간값 짝수", median([4, 1, 3, 2]) == 2.5)
        expect("중간값 하나", median([7]) == 7)
        expect("중간값 없음", median([]) == nil)
        expect("5% 자리", near(quantile([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10], 0.05), 0.5))
        expect("95% 자리", near(quantile([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10], 0.95), 9.5))

        // 길이 구간의 경계. 정확히 1초, 2초, 4초는 위 구간에 든다.
        expect("구간 1초 바로 아래", bin(15999) == 0)
        expect("구간 정확히 1초", bin(16000) == 1)
        expect("구간 2초 바로 아래", bin(31999) == 1)
        expect("구간 정확히 2초", bin(32000) == 2)
        expect("구간 4초 바로 아래", bin(63999) == 2)
        expect("구간 정확히 4초", bin(64000) == 3)

        // 부호 검정(양쪽). 모두 한쪽인 5개는 0.0625, 6개는 0.03125.
        expect("부호 검정 5:0", near(signTest(5, 0), 0.0625))
        expect("부호 검정 0:6", near(signTest(0, 6), 0.03125))
        expect("부호 검정 3:3", near(signTest(3, 3), 1))
        expect("부호 검정 1:7", near(signTest(1, 7), 0.0703125))
        expect("부호 검정 0:0", near(signTest(0, 0), 1))

        // 한계값에 꼭 걸친 거리는 주인이 아니다(앱의 d < limit 과 같다).
        expect("한계값에 걸침", !owns(0.45, 0.45) && owns(0.4499, 0.45) && !owns(.infinity, 0.45))
        let t = tally(owner: [0.1, 0.45, 0.5], other: [0.44, 0.45], 0.45)
        expect("틀림 세기", t.miss == 2 && t.accept == 1)
        expect("눈금", mark(45) == Float(0.45) && mark(-50) == Float(-0.5) && mark(30) == Float(0.3))

        // 표 1 과 표 2. 재기 주인 10개 중 2개 놓침, 주변 8개 중 1개 받음, 가릴 수 없는 주인 3개와 주변 4개.
        // 표 2 의 주인 놓침은 2/13(가릴 수 없는 주인은 맞게 받음), 남 받음은 (1+4)/(8+4) = 5/12.
        func pairs(_ v: [(k: Int, n: Int)]) -> [Int] { v.flatMap { [$0.k, $0.n] } }
        expect("표 1 과 표 2", pairs(tables(miss: 2, owners: 10, accept: 1, others: 8, blindOwners: 3, blindOthers: 4)) == [2, 10, 1, 8, 2, 13, 5, 12])
        expect("표 2 가릴 수 있는 것이 없음", pairs(tables(miss: 0, owners: 0, accept: 0, others: 0, blindOwners: 2, blindOthers: 1)) == [0, 0, 0, 0, 0, 2, 1, 1])
        expect("표 가릴 수 없는 것이 없음", pairs(tables(miss: 3, owners: 7, accept: 0, others: 5, blindOwners: 0, blindOthers: 0)) == [3, 7, 0, 5, 3, 7, 0, 5])

        // 짝지은 차이. 지금 [아니오, 아니오, 예, 예, 아니오] 와 견줄 방식 [예, 아니오, 아니오, 예, 예] 는 아니오→예 둘, 예→아니오 하나.
        let f = flips([false, false, true, true, false], [true, false, false, true, true])
        expect("짝지어 갈린 수", f.toTrue == 2 && f.toFalse == 1)
        let g = flips([true, true], [true, true])
        expect("짝지어 갈림 없음", g.toTrue == 0 && g.toFalse == 0)
        // 갈린 것이 5개면 말할 수 없고, 6:0 은 2/64 = 0.03125, 4:2 는 2 × (1+6+15)/64 = 0.6875.
        expect("짝지은 차이 다섯은 말할 수 없음", paired(3, 2) == nil && paired(5, 0) == nil)
        expect("짝지은 차이 6:0", near(paired(6, 0), 0.03125))
        expect("짝지은 차이 4:2", near(paired(4, 2), 0.6875))
        // 갈린 것이 아주 많아도 반반이면 1 이다(2 의 거듭제곱이 0 으로 내려가 무너지면 안 된다).
        expect("부호 검정 600:600", near(signTest(600, 600), 1))
        expect("부호 검정 537:538", near(signTest(537, 538), 1))
        expect("부호 검정 1100:1000", signTest(1100, 1000) > 0.02 && signTest(1100, 1000) < 0.04)
        // 이름이 맞는 갈림: 지금 놓침 3 이 이 방식 놓침 1 로, 새로 받음 2 새로 놓침 0. 지금 받음 1 이 이 방식 받음 2 로, 새로 받음 1 새로 넘김 0.
        expect("짝지은 이름 맞음", pairedAgrees(gained: 2, lost: 0, blocked: 0, leaked: 1, nowMiss: 3, rowMiss: 1, nowAccept: 1, rowAccept: 2))
        expect("짝지은 이름 주인 쪽 뒤바뀜", !pairedAgrees(gained: 0, lost: 2, blocked: 0, leaked: 1, nowMiss: 3, rowMiss: 1, nowAccept: 1, rowAccept: 2))
        expect("짝지은 이름 주변 쪽 뒤바뀜", !pairedAgrees(gained: 2, lost: 0, blocked: 1, leaked: 0, nowMiss: 3, rowMiss: 1, nowAccept: 1, rowAccept: 2))
        // 추임새 판정의 사본. 글자와 숫자만 남겨 비었거나 모두 "어음아흠으" 이면 추임새다.
        expect("추임새 맞음", ["어", "음...", "어어 음", "", "?!"].allSatisfy { ClipStore.looksFiller($0) })
        expect("추임새 아님", ["응", "흥", "창을 닫아줘", "어 그거", "1"].allSatisfy { !ClipStore.looksFiller($0) })

        // 모자란 자료의 경고. 모두 넉넉하면 없음, 주변 묶음 셋에 맞춤 주인만 0 이면 하나.
        expect("모자람 없음", shortages(ambientSets: 3, fitOwners: 5, fitOthers: 5, antis: 5, testOwners: 5, testOthers: 5).isEmpty)
        expect("모자람 맞춤 주인", shortages(ambientSets: 3, fitOwners: 0, fitOthers: 5, antis: 5, testOwners: 5, testOthers: 5).count == 1)
        // 주변 묶음이 없으면 묶음 수, 맞춤 주변, 반대 기준, 재기 주변의 넷. 주변 묶음이 둘이면 묶음 수 하나.
        expect("모자람 주변 없음", shortages(ambientSets: 0, fitOwners: 5, fitOthers: 0, antis: 0, testOwners: 5, testOthers: 0).count == 4)
        expect("모자람 주변 둘", shortages(ambientSets: 2, fitOwners: 5, fitOthers: 5, antis: 5, testOwners: 5, testOthers: 5).count == 1)
        expect("모자람 모두", shortages(ambientSets: 0, fitOwners: 0, fitOthers: 0, antis: 0, testOwners: 0, testOthers: 0).count == 6)

        // 묶음 이름. 폴더 구분 글자, 빈 이름, 숨은 폴더, 빈칸과 탭(exclude.txt 와 clips.tsv 를 깨뜨림), 결과 폴더의 이름은 받지 않는다.
        expect("묶음 이름 받음", ["own", "주인-조용", "p1_시끄러움"].allSatisfy { ClipStore.setNameProblem($0) == nil })
        expect("묶음 이름 거절", ["", ".", "..", ".own", "a b", "a\tb", "a\nb", "a/b", "a:b", "bench-1", " own"].allSatisfy { ClipStore.setNameProblem($0) != nil })

        // 규칙 1: 두 틀림 비율의 합이 가장 작은 눈금. 같으면 기준점에 가까운 것, 그것도 같으면 작은 쪽.
        expect("규칙 1 갈림이 뚜렷함", rule1(owner: [0.10, 0.20, 0.30], other: [0.50, 0.60, 0.90], lo: 25, hi: 70, anchor: 0.45) == mark(45))
        expect("규칙 1 기준점 밖", rule1(owner: [0.10, 0.20], other: [0.30, 0.80], lo: 25, hi: 70, anchor: 0.45) == mark(30))
        expect("규칙 1 겹침", rule1(owner: [0.20, 0.50, 0.60], other: [0.40, 0.55, 0.80], lo: 25, hi: 70, anchor: 0.45) == mark(40))
        expect("규칙 1 같은 거리면 작은 쪽", rule1(owner: [0.20, 0.49, 0.60], other: [0.40, 0.55, 0.80], lo: 25, hi: 70, anchor: 0.45) == mark(40))
        expect("규칙 1 차의 눈금", rule1(owner: [-0.60, -0.30], other: [0.20, 0.40], lo: -50, hi: 50, anchor: 0) == mark(0))
        expect("규칙 1 자료 없음", rule1(owner: [], other: [0.5], lo: 25, hi: 70, anchor: 0.45) == nil && rule1(owner: [0.1], other: [], lo: 25, hi: 70, anchor: 0.45) == nil)

        // 규칙 2: 맞춤의 남을 하나도 받지 않는 가장 큰 눈금. 없으면 범위의 가장 작은 눈금.
        let a = rule2(other: [0.50, 0.60], lo: 25, hi: 70)
        expect("규칙 2", a?.limit == mark(50) && a?.found == true)
        let b = rule2(other: [0.10], lo: 25, hi: 70)
        expect("규칙 2 범위 안에 없음", b?.limit == mark(25) && b?.found == false)
        let c = rule2(other: [0.90], lo: 25, hi: 70)
        expect("규칙 2 모두 멂", c?.limit == mark(70) && c?.found == true)
        expect("규칙 2 자료 없음", rule2(other: [], lo: 25, hi: 70) == nil)

        // 나눔: 시간순. 재료는 등록할 수 있는 처음 B 개, 나머지는 묶음마다 앞 절반이 맞춤, 뒤 절반이 재기.
        func owners(_ n: Int, set: Int = 0, _ can: Bool = true) -> [Slot] { Array(repeating: Slot(owner: true, set: set, enrollable: can), count: n) }
        func others(_ n: Int, set: Int) -> [Slot] { Array(repeating: Slot(owner: false, set: set, enrollable: true), count: n) }
        func roles(_ s: [Slot], b: Int = 3) -> String { assign(s, b: b, mix: nil).roles.map { String($0.rawValue.prefix(1)) }.joined() }
        expect("나눔 주인 열 개", roles(owners(10)) == "mmmffftttt")
        expect("나눔 짧은 주인은 재료가 아님", roles(owners(1, false) + owners(4)) == "fmmmt")
        expect("나눔 주인 두 묶음", roles(owners(7) + owners(4, set: 1)) == "mmmfftt" + "fftt")
        expect("나눔 재료의 차례", assign(owners(1, false) + owners(4), b: 3, mix: nil).material == [1, 2, 3])
        // 주변 묶음이 셋 이상이면 묶음 단위로, 둘이면 한 묶음을 반씩, 하나면 시간순 세 토막.
        expect("나눔 주변 네 묶음", roles(others(2, set: 5) + others(2, set: 6) + others(1, set: 7) + others(2, set: 8), b: 0) == "aaffttt")
        expect("나눔 주변 두 묶음", roles(others(3, set: 5) + others(5, set: 6), b: 0) == "aaaffttt")
        expect("나눔 주변 한 묶음", roles(others(7, set: 5), b: 0) == "aaffttt")
        expect("나눔 주변 없음", roles(owners(5)) == "mmmft")
        // 무작위 나눔: 모든 덩어리가 쓰임 하나씩, 재료는 등록할 수 있는 것 B 개, 같은 씨앗이면 같은 나눔.
        let slots = owners(2, false) + owners(11) + owners(6, set: 1) + others(9, set: 2) + others(8, set: 3)
        let one = assign(slots, b: 4, mix: Mix(7)), same = assign(slots, b: 4, mix: Mix(7)), other = assign(slots, b: 4, mix: Mix(8))
        let whole = one.roles.count == slots.count
        func halved(_ r: Range<Int>) -> Bool {
            let gap = one.roles[r].filter { $0 == .test }.count - one.roles[r].filter { $0 == .fit }.count
            return gap == 0 || gap == 1
        }
        expect("무작위 나눔 쓰임 하나씩", whole && !one.roles.contains(.none))
        expect("무작위 나눔 재료", whole && one.material.count == 4 && Set(one.material).count == 4 && one.roles.filter { $0 == .material }.count == 4
            && one.material.allSatisfy { slots.indices.contains($0) && slots[$0].enrollable && slots[$0].owner && one.roles[$0] == .material })
        expect("무작위 나눔 주인은 묶음마다 반씩", whole && halved(0..<13) && halved(13..<19) && !one.roles[..<19].contains(.anti))
        let first = whole ? Array(one.roles[19..<28]) : [], second = whole ? Array(one.roles[28...]) : []
        func split(_ r: [Role], _ fit: Int, _ test: Int) -> Bool { r.filter { $0 == .fit }.count == fit && r.filter { $0 == .test }.count == test && r.count == fit + test }
        expect("무작위 나눔 주변 두 묶음", whole && ((first.allSatisfy { $0 == .anti } && split(second, 4, 4)) || (second.allSatisfy { $0 == .anti } && split(first, 4, 5))))
        expect("무작위 나눔 같은 씨앗", one.roles == same.roles && one.material == same.material)
        expect("무작위 나눔 다른 씨앗", one.roles != other.roles || one.material != other.material)
        return (count, failed)
    }
}


/// 분자와 분모를 그대로 들고 다니는 비율. 범위는 95% 윌슨 구간이고, 분모가 0 이면 0% 가 아니라 "재지 못함"이다.
struct BenchRate {
    let k: Int, n: Int
    /// 분모가 이보다 작으면 믿기 어렵다. 30개 가운데 0개여도 위쪽 끝이 약 11% 라, 그보다 적으면 틀림 없음과 열에 하나 틀림을 가를 수 없다.
    static let few = 30
    var value: Double? { n > 0 ? Double(k) / Double(n) : nil }
    var text: String {
        guard let v = value, let w = BenchMath.wilson(k, n) else { return "재지 못함" }
        return String(format: "%d/%d %.1f%% [%.1f~%.1f%%]", k, n, 100 * v, 100 * w.lo, 100 * w.hi) + (n < Self.few ? " (믿기 어려움)" : "")
    }
    var json: [String: Any] {
        let w = BenchMath.wilson(k, n)
        return ["k": k, "n": n, "rate": benchNumber(value), "lo": benchNumber(w?.lo), "hi": benchNumber(w?.hi), "weak": n < Self.few]
    }
}

/// 기계가 읽을 파일에 넣는 수. 잴 수 없는 값은 빈 값으로 둔다.
func benchNumber(_ x: Double?) -> Any {
    guard let x, x.isFinite else { return NSNull() }
    return (x * 1_000_000).rounded() / 1_000_000
}

func benchNumber(_ x: Float?) -> Any { benchNumber(x.map(Double.init)) }

/// 녹음 폴더를 읽어 목소리 구분이 주인과 남을 얼마나 가르는지 잰다. 화면도 마이크도 쓰지 않는다.
/// 특징 뽑기와 거리, 기준 합치기는 Voice 의 것을 쓴다. Voice 를 만들지 않아 voice.json 에 닿지 않는다(--self-check 의 둘째 부분만 빼고).
@MainActor
final class VoiceBench {
    typealias Role = BenchMath.Role

    struct Group {
        let name: String, kind: String
        /// 이 묶음의 첫 판이 시작된 시각. 묶음의 차례를 정한다.
        let started: Double
        let sessions: [ClipStore.Session]
    }

    struct Item {
        let set: Int
        let kind: String
        let line: ClipStore.Clip
        let path: String
        /// 사용자가 들어 보고 exclude.txt 에 적어 뺀 덩어리.
        var excluded = false
        /// 소리 파일을 읽지 못했거나 표본 수가 기록과 달라 뺀 까닭. clips.tsv 에는 까닭과 함께 남긴다.
        var dropped: String?
        /// 어느 쓰임에도 넣지 않는 덩어리.
        var out: Bool { excluded || dropped != nil }
        /// 덩어리 전체에서 뽑은 특징. 짧거나 뽑지 못했으면 nil.
        var print: [Float]?
        /// 앞 1.0초, 1.5초, 2.0초에서 뽑은 특징.
        var heads: [[Float]?] = [nil, nil, nil]
        var stop = false
        var flags: [String] = []
        var seconds: Double { Double(line.samples) / 16000 }
        var bin: Int { BenchMath.bin(line.samples) }
        var name: String { line.file }
    }

    /// 기준 하나. 평균 기준과, 그 평균을 낸 덩어리들.
    struct Base {
        let label: String
        let ref: [Float]
        let members: [Int]
        let skipped: [Int]
    }

    /// 견줄 방식 한 줄. score 는 점수의 종류(0 평균 기준과의 거리, 1 여러 기준 가운데 가장 가까운 거리, 2 평균 기준과의 거리 - 가장 가까운 반대 기준과의 거리), rule 은 한계값을 정하는 법(0 그대로, 1 규칙 1, 2 규칙 2).
    struct Plan { let key: String, title: String, score: Int, rule: Int }

    struct Row {
        let plan: Plan
        var limit: Float?
        var note = ""
        /// 재기 덩어리마다 주인으로 봤는지.
        var ownerSays: [Bool] = [], otherSays: [Bool] = []
        var miss: Int { ownerSays.filter { !$0 }.count }
        var accept: Int { otherSays.filter { $0 }.count }
    }

    struct Eval {
        var scores: [[Float?]]
        var rows: [Row]
        /// 가릴 수 있는 재기 덩어리와, 가릴 수 없는 재기 덩어리의 수.
        var testOwners: [Int], testOthers: [Int]
        var blindOwners: Int, blindOthers: Int
        var fitOwners: Int, fitOthers: Int, antis: Int
    }

    /// 무작위 나눔 한 번에서 방식 하나가 낸 수.
    struct Tally { let limit: Float?, miss: Int, owners: Int, accept: Int, others: Int, blindOwners: Int, blindOthers: Int }

    static let headSamples = [16000, 24000, 32000]
    static let headNames = ["1.0초", "1.5초", "2.0초"]
    /// 한계값을 훑는 범위(백분의 일 눈금). 거리 점수는 0.25~0.70, 거리의 차는 -0.50~0.50.
    static func range(_ score: Int) -> (lo: Int, hi: Int) { score == 2 ? (-50, 50) : (25, 70) }

    let root: URL
    /// 앱의 문의 한계. 손 자료 점검(wiringCheck)만 그 자료를 짠 0.45 로 바꿔 쓴다.
    var limit = Voice.benchLimit
    let shortest = Voice.benchShortest
    var plans: [Plan] { [
        Plan(key: "now", title: String(format: "지금 (평균 기준, 한계 %.2f)", limit), score: 0, rule: 0),
        Plan(key: "fit1", title: "(다) 맞춘 한계값, 규칙 1", score: 0, rule: 1),
        Plan(key: "fit2", title: "(다) 맞춘 한계값, 규칙 2", score: 0, rule: 2),
        Plan(key: "multi", title: String(format: "(나) 여러 기준, 한계 %.2f 그대로", limit), score: 1, rule: 0),
        Plan(key: "multi1", title: "(나) 여러 기준, 규칙 1", score: 1, rule: 1),
        Plan(key: "multi2", title: "(나) 여러 기준, 규칙 2", score: 1, rule: 2),
        Plan(key: "anti", title: "(가) 반대 기준, 한계 0 — 지금 방식에 없는 주변 자료를 더 씀", score: 2, rule: 0),
        Plan(key: "anti1", title: "(가) 반대 기준, 규칙 1 — 지금 방식에 없는 주변 자료를 더 씀", score: 2, rule: 1),
        Plan(key: "anti2", title: "(가) 반대 기준, 규칙 2 — 지금 방식에 없는 주변 자료를 더 씀", score: 2, rule: 2),
    ] }

    var sets: [Group] = []
    var items: [Item] = []
    var warnings: [String] = []
    /// 묶음마다 exclude.txt 로 뺀 수.
    var excluded: [String: Int] = [:]
    /// 덩어리 사이의 거리. 주인과 주변 덩어리 쪽만 채운다.
    private var gap: [Float] = []
    private var decidable: [Bool] = []
    private var enrollable: [Bool] = []
    /// 쓰임을 매기는 덩어리(주인과 주변 묶음의, 빼지 않은 것). 녹음된 차례.
    private var active: [Int] = []
    private var out: [String] = []

    init(root: URL) { self.root = root }

    private func say(_ line: String = "") { out.append(line) }

    /// 이 덩어리를 거리로 가릴 수 없는 까닭. 앱은 이런 말을 주인이 정해진 뒤에도 누구 것이든 받는다. 가릴 수 있으면 빈 글.
    func cause(_ i: Int) -> String {
        let c = items[i]
        if c.stop { return "멈추라는 말" }
        if c.seconds < shortest { return "짧음" }
        return c.print == nil ? "특징 무효" : ""
    }

    // MARK: - 읽기

    func load() {
        let fm = FileManager.default
        var found: [(group: Group, folder: URL, clips: [ClipStore.Clip])] = []
        let folders = ((try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []).sorted { $0.lastPathComponent < $1.lastPathComponent }
        for folder in folders {
            guard let data = try? Data(contentsOf: folder.appending(path: "set.json")) else { continue }
            let name = folder.lastPathComponent
            guard let info = try? JSONDecoder().decode(ClipStore.SetInfo.self, from: data), ClipStore.kinds.contains(info.kind) else {
                warnings.append("묶음 \(name) 의 set.json 을 읽지 못해 이 묶음을 뺌")
                continue
            }
            let sessions = ClipStore.lines(ClipStore.Session.self, at: folder.appending(path: "sessions.jsonl")).rows
            let clips = ClipStore.lines(ClipStore.Clip.self, at: folder.appending(path: "clips.jsonl"))
            if clips.broken > 0 { warnings.append("묶음 \(name) 의 clips.jsonl 에서 읽지 못한 줄 \(clips.broken)개") }
            let started = sessions.map(\.started).min() ?? clips.rows.map(\.at).min() ?? .greatestFiniteMagnitude
            found.append((Group(name: name, kind: info.kind, started: started, sessions: sessions), folder, clips.rows))
        }
        // 녹음된 차례: 묶음은 첫 판이 시작된 시각 순, 묶음 안에서는 덩어리를 넘겨받은 시각 순.
        found.sort { ($0.group.started, $0.group.name) < ($1.group.started, $1.group.name) }
        sets = found.map(\.group)

        var skip: Set<String> = []
        if let text = try? String(contentsOf: root.appending(path: "exclude.txt"), encoding: .utf8) {
            for line in text.split(separator: "\n") {
                let t = line.trimmingCharacters(in: .whitespaces)
                guard !t.isEmpty, !t.hasPrefix("#") else { continue }
                let parts = t.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "/" }).map(String.init)
                guard parts.count == 2 else {
                    warnings.append("exclude.txt 의 줄을 읽지 못함(묶음 이름과 소리 파일 이름을 한 줄에 적는다): \(t)")
                    continue
                }
                skip.insert(parts[0] + "/" + parts[1])
            }
        }
        var used: Set<String> = []
        for (s, f) in found.enumerated() {
            for line in f.clips.sorted(by: { ($0.at, $0.index) < ($1.at, $1.index) }) {
                var item = Item(set: s, kind: f.group.kind, line: line, path: f.folder.appending(path: line.file).path)
                let key = f.group.name + "/" + line.file
                if skip.contains(key) {
                    item.excluded = true
                    used.insert(key)
                    excluded[f.group.name, default: 0] += 1
                }
                items.append(item)
            }
        }
        for key in skip.subtracting(used).sorted() { warnings.append("exclude.txt 에 있는데 녹음에 없음: \(key)") }
        let echo = Set(sets.flatMap(\.sessions).filter { $0.mode == "mic" }.compactMap(\.echoOn))
        if echo.count > 1 { warnings.append("스피커 소리 걸러내기를 켠 판과 끈 판이 한 분석에 섞였음. 마이크 소리의 결이 달라 분포가 벌어질 수 있다") }
    }

    /// 덩어리마다 특징을 한 번씩만 뽑아 둔다. 그 뒤의 모든 나눔과 표는 벡터 셈뿐이다.
    func extract(with diarizer: DiarizerManager) {
        var kept: [Item] = []
        let begin = Date()
        for (n, var item) in items.enumerated() {
            if n % 50 == 0 { FileHandle.standardError.write(Data("특징 뽑는 중 \(n)/\(items.count)\n".utf8)) }
            guard !item.excluded else { kept.append(item); continue }
            // 남긴 소리가 기록과 다르면 그 덩어리는 믿을 수 없다. 빼고 경고에 적는다.
            guard let samples = try? ClipStore.readSound(URL(filePath: item.path)) else {
                warnings.append("\(sets[item.set].name)/\(item.name): 소리 파일을 읽지 못해 뺌")
                item.dropped = "소리 파일을 읽지 못함"
                kept.append(item)
                continue
            }
            guard samples.count == item.line.samples else {
                warnings.append("\(sets[item.set].name)/\(item.name): 읽은 표본 수(\(samples.count))가 기록(\(item.line.samples))과 달라 뺌")
                item.dropped = "표본 수가 기록과 다름"
                kept.append(item)
                continue
            }
            item.stop = Phrases.isStop(item.line.text)
            item.print = Voice.benchPrint(samples, atLeast: shortest, with: diarizer)
            for (h, count) in Self.headSamples.enumerated() where samples.count >= count {
                item.heads[h] = Voice.benchPrint(Array(samples.prefix(count)), atLeast: shortest, with: diarizer)
            }
            // 눈여겨볼 덩어리. 앱에서도 그렇게 잘리므로 빼지 않고 표시만 한다.
            if item.seconds >= 4.30, item.seconds <= 4.40 { item.flags.append("4.35초 둘레") }
            if item.seconds >= 24 { item.flags.append("24초 이상") }
            if item.seconds > 10 { item.flags.append("10초 초과") }
            if item.seconds < shortest, item.line.text.filter({ $0.isLetter || $0.isNumber }).count >= 8 { item.flags.append("짧은데 글이 김") }
            kept.append(item)
        }
        items = kept
        FileHandle.standardError.write(Data(String(format: "특징 뽑기 끝 (%.1f초)\n", Date().timeIntervalSince(begin)).utf8))
    }

    private func prepare() {
        let n = items.count
        decidable = items.indices.map { !items[$0].out && cause($0).isEmpty }
        enrollable = items.indices.map { !items[$0].out && items[$0].print != nil && items[$0].seconds >= Voice.benchEnrollSeconds }
        active = items.indices.filter { !items[$0].out && items[$0].kind != "mixed" }
        gap = Array(repeating: .infinity, count: n * n)
        for j in active {
            guard let b = items[j].print else { continue }
            for i in 0..<n {
                guard let a = items[i].print else { continue }
                gap[i * n + j] = Voice.benchDistance(a, b)
            }
        }
    }

    /// 재료를 차례로 앱의 등록 규칙에 넣는다: 1.5초 이상이고, 첫 문장과 0.4 넘게 멀면 버리고, 몫 1/2, 1/3, ... 으로 합친다.
    /// upTo 가 있으면 그만큼 받아들여졌을 때 멈춘다(앱의 등록은 3문장). 3개가 안 되면 nil.
    func enroll(_ material: [Int], upTo: Int?, label: String) -> Base? {
        var taken: [Int] = [], skipped: [Int] = []
        for i in material {
            guard enrollable[i], let print = items[i].print else { skipped.append(i); continue }
            if let first = taken.first, let p = items[first].print, Voice.benchDistance(p, print) > Voice.benchEnrollFar { skipped.append(i); continue }
            taken.append(i)
            if taken.count == upTo { break }
        }
        guard taken.count >= Voice.sentences.count, let first = items[taken[0]].print else { return nil }
        var ref = first
        for (n, i) in taken.enumerated().dropFirst() {
            guard let p = items[i].print else { continue }
            ref = Voice.benchBlend(ref, p, 1 / Float(n + 1))
        }
        return Base(label: label, ref: ref, members: taken, skipped: skipped)
    }

    /// 한 나눔에서 한 기준으로 모든 방식을 돌린다. 한계값은 맞춤 덩어리에서만 고르고 재기 덩어리에서 센다.
    func evaluate(_ roles: [Role], _ base: Base) -> Eval {
        let n = items.count
        func pick(_ role: Role, owner: Bool, clear: Bool) -> [Int] {
            active.filter { roles[$0] == role && (items[$0].kind == "owner") == owner && decidable[$0] == clear }
        }
        let antis = pick(.anti, owner: false, clear: true)
        var scores = [[Float?]](repeating: [Float?](repeating: nil, count: n), count: 3)
        for i in 0..<n {
            guard !items[i].out, let print = items[i].print else { continue }
            let now = Voice.benchDistance(base.ref, print)
            scores[0][i] = now
            scores[1][i] = base.members.map { gap[i * n + $0] }.min()
            if let nearest = antis.map({ gap[i * n + $0] }).min() { scores[2][i] = now - nearest }
        }
        let fitOwners = pick(.fit, owner: true, clear: true), fitOthers = pick(.fit, owner: false, clear: true)
        let testOwners = pick(.test, owner: true, clear: true), testOthers = pick(.test, owner: false, clear: true)
        let rows = plans.map { plan -> Row in
            var row = Row(plan: plan)
            let s = scores[plan.score]
            func of(_ ids: [Int]) -> [Float] { ids.map { s[$0] ?? .infinity } }
            if plan.score == 2, antis.isEmpty {
                row.note = "반대 기준 덩어리가 없어 재지 못함"
                return row
            }
            let range = Self.range(plan.score), anchor: Float = plan.score == 2 ? 0 : limit
            if plan.rule == 0 {
                row.limit = anchor
            } else if fitOwners.isEmpty || fitOthers.isEmpty {
                row.note = "맞춤 덩어리가 없어 재지 못함"
            } else if plan.rule == 1 {
                row.limit = BenchMath.rule1(owner: of(fitOwners), other: of(fitOthers), lo: range.lo, hi: range.hi, anchor: anchor)
            } else if let found = BenchMath.rule2(other: of(fitOthers), lo: range.lo, hi: range.hi) {
                row.limit = found.limit
                if !found.found { row.note = "남을 받지 않는 값이 범위 안에 없어 범위의 가장 작은 값" }
            }
            if let l = row.limit {
                row.ownerSays = of(testOwners).map { BenchMath.owns($0, l) }
                row.otherSays = of(testOthers).map { BenchMath.owns($0, l) }
            }
            return row
        }
        return Eval(scores: scores, rows: rows, testOwners: testOwners, testOthers: testOthers,
                    blindOwners: pick(.test, owner: true, clear: false).count, blindOthers: pick(.test, owner: false, clear: false).count,
                    fitOwners: fitOwners.count, fitOthers: fitOthers.count, antis: antis.count)
    }

    /// 쓰임을 매길 덩어리들을 녹음된 차례로. 나눔 함수에 넘긴다.
    private var slots: [BenchMath.Slot] { active.map { BenchMath.Slot(owner: items[$0].kind == "owner", set: items[$0].set, enrollable: enrollable[$0]) } }

    /// 나눔 함수가 준 쓰임을 덩어리 번호로 옮긴다.
    private func spread(_ roles: [Role]) -> [Role] {
        var all = Array(repeating: Role.none, count: items.count)
        for (n, i) in active.enumerated() where n < roles.count { all[i] = roles[n] }
        return all
    }
}

// MARK: - 재기와 결과 내기

extension VoiceBench.Tally {
    /// 차례로 표 1 의 주인 놓침과 남 받음, 표 2 의 주인 놓침과 남 받음.
    /// 표 2 는 가릴 수 없어 앱이 누구 것이든 받는 재기 덩어리를 "받음"으로 더한 것이다.
    var rates: [BenchRate] {
        guard limit != nil else { return Array(repeating: BenchRate(k: 0, n: 0), count: 4) }
        return BenchMath.tables(miss: miss, owners: owners, accept: accept, others: others, blindOwners: blindOwners, blindOthers: blindOthers).map { BenchRate(k: $0.k, n: $0.n) }
    }
}

extension VoiceBench {
    static func run(root: URL, _ o: VoiceTools.Options) async -> Never {
        if o.selfCheck { await selfCheck(root: root) }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isFolder), isFolder.boolValue else { VoiceTools.refuse("녹음 폴더 \(root.path) 이 없음") }
        let bench = VoiceBench(root: root)
        bench.load()
        guard bench.items.contains(where: { $0.kind == "owner" && !$0.excluded }) else { VoiceTools.fail("주인 묶음(--kind owner)의 덩어리가 없어 기준을 세울 수 없음") }
        let diarizer: DiarizerManager
        do { diarizer = try await Voice.benchDiarizer() } catch { VoiceTools.fail("목소리 구분 모델을 준비하지 못함: \(error.localizedDescription)") }
        bench.extract(with: diarizer)
        bench.analyze(seed: o.seed, rounds: o.rounds)
    }

    private struct Cell {
        var count = 0, blind = 0, wrong = 0
        var gaps: [Double] = []
    }

    private func tally(_ row: Row, _ e: Eval) -> Tally {
        Tally(limit: row.limit, miss: row.miss, owners: e.testOwners.count, accept: row.accept, others: e.testOthers.count, blindOwners: e.blindOwners, blindOthers: e.blindOthers)
    }

    /// 전체와 길이 구간 넷. 가릴 수 있는 덩어리의 거리와 지금 방식으로 틀린 수, 가릴 수 없는 수.
    private func cells(_ members: [Int], owner: Bool, _ score: [Float?]) -> [Cell] {
        var c = Array(repeating: Cell(), count: 5)
        for i in members {
            for slot in [0, items[i].bin + 1] {
                c[slot].count += 1
                guard decidable[i], let d = score[i] else { c[slot].blind += 1; continue }
                c[slot].gaps.append(Double(d))
                if BenchMath.owns(d, limit) != owner { c[slot].wrong += 1 }
            }
        }
        return c
    }

    private func spreadText(_ v: [Double]) -> String {
        guard let lo = v.min(), let hi = v.max(), let mid = BenchMath.median(v) else { return "개수 0" }
        return String(format: "개수 %d, 최소 %.3f, 중간 %.3f, 최대 %.3f", v.count, lo, mid, hi) + (v.count < 10 ? " (적음)" : "")
    }

    private func spreadJSON(_ v: [Double]) -> [String: Any] {
        ["count": v.count, "min": benchNumber(v.min()), "median": benchNumber(BenchMath.median(v)), "max": benchNumber(v.max()), "few": v.count < 10]
    }

    private func percent(_ x: Double?) -> String { x.map { String(format: "%.1f%%", 100 * $0) } ?? "재지 못함" }

    func analyze(seed: UInt64, rounds: Int) -> Never {
        prepare()
        let need = Voice.sentences.count
        let can = active.filter { items[$0].kind == "owner" && enrollable[$0] }.count
        guard can >= need else {
            VoiceTools.fail(String(format: "등록할 수 있는 주인 덩어리(%.1f초 이상)가 %d개뿐이라 기준을 세울 수 없음. 주인 묶음(--kind owner)을 더 녹음한다", Voice.benchEnrollSeconds, can))
        }
        // 기준 재료의 수. 등록할 수 있는 주인 덩어리의 3분의 1 까지, 많아도 10개, 적어도 등록 문장 수.
        let b = max(need, min(10, can / 3))
        let chrono = BenchMath.assign(slots, b: b, mix: nil)
        let roles = spread(chrono.roles)
        let material = chrono.material.map { active[$0] }
        guard let three = enroll(material, upTo: need, label: "3") else {
            // 주인 묶음 맨 앞에 남의 말이 섞였을 때 난다. 사용자가 스스로 풀 수 있게 첫 문장과 버려진 것을 찍는다.
            print("시간순 나눔의 처음 재료 \(b)개 가운데 등록 규칙이 받아들인 것이 \(need)개가 안 돼 기준을 세울 수 없음.")
            for (n, i) in material.enumerated() {
                let far = items[material[0]].print.flatMap { f in items[i].print.map { Voice.benchDistance(f, $0) } } ?? .infinity
                let kept = n == 0 || far <= Voice.benchEnrollFar
                print(String(format: "  %@ %@/%@ | 첫 문장과의 거리 %.3f | \"%@\"", n == 0 ? "첫 문장" : kept ? "받음" : "버림", sets[items[i].set].name, items[i].name, n == 0 ? 0 : far, items[i].line.text))
            }
            VoiceTools.fail("첫 덩어리를 들어 보고 주인 목소리가 아니면 녹음 폴더의 exclude.txt 에 \"묶음 이름/소리 파일 이름\"으로 적은 뒤 다시 돌린다")
        }
        let more = b > need ? enroll(material, upTo: nil, label: "B") : nil
        let bases = [three] + (more.map { [$0] } ?? [])
        let evals = bases.map { evaluate(roles, $0) }
        // 자료가 모자라 재지 못하는 칸은 맨 위의 경고에도 적는다. 시간순 나눔의 기준 3 으로 센다(기준 B 도 같은 덩어리를 잰다).
        let first = evals[0]
        warnings += BenchMath.shortages(ambientSets: sets.filter { $0.kind == "ambient" }.count, fitOwners: first.fitOwners, fitOthers: first.fitOthers, antis: first.antis,
                                        testOwners: first.testOwners.count, testOthers: first.testOthers.count)

        // 무작위 나눔. 씨앗이 같으면 같은 나눔이 나온다.
        var book: [[String: [Tally]]] = bases.map { _ in [:] }
        var dropped = 0
        var roundLines = ["round\tbase\tmethod\tlimit\tmiss\towners\taccept\tothers\tblind_owners\tblind_others"]
        let mix = BenchMath.Mix(seed)
        for r in 0..<rounds {
            let a = BenchMath.assign(slots, b: b, mix: mix)
            let stuff = a.material.map { active[$0] }
            let turn = spread(a.roles)
            // 받아들여진 것이 3개가 안 되는 나눔은 버린다.
            guard let first = enroll(stuff, upTo: need, label: "3") else { dropped += 1; continue }
            let both = [first] + (b > need ? [enroll(stuff, upTo: nil, label: "B")].compactMap { $0 } : [])
            for (n, base) in both.enumerated() {
                let e = evaluate(turn, base)
                for row in e.rows {
                    let t = tally(row, e)
                    book[n][row.plan.key, default: []].append(t)
                    let l = t.limit.map { String(format: "%.2f", $0) } ?? ""
                    roundLines.append("\(r + 1)\t\(base.label)\t\(row.plan.key)\t\(l)\t\(t.miss)\t\(t.owners)\t\(t.accept)\t\(t.others)\t\(t.blindOwners)\t\(t.blindOthers)")
                }
            }
        }

        var json: [String: Any] = [:]
        json["params"] = ["seed": Int(truncatingIfNeeded: seed), "rounds": rounds, "limit": benchNumber(limit), "shortest": shortest, "enrollSeconds": Voice.benchEnrollSeconds,
                          "enrollFar": benchNumber(Voice.benchEnrollFar), "enrollSentences": need, "materialCount": b, "enrollableOwners": can, "droppedRounds": dropped]

        // 읽은 덩어리.
        say("1. 읽은 덩어리")
        var setRows: [[String: Any]] = []
        for (s, g) in sets.enumerated() {
            let mine = items.indices.filter { items[$0].set == s }
            let kept = mine.filter { !items[$0].out }
            let thrown = mine.filter { items[$0].excluded }.count, lost = mine.filter { items[$0].dropped != nil }.count
            let bins = (0..<4).map { b in kept.filter { items[$0].bin == b }.count }
            let causes = ["짧음", "특징 무효", "멈추라는 말"].map { c in kept.filter { cause($0) == c }.count }
            let kind = g.kind == "owner" ? "주인만" : g.kind == "ambient" ? "주변만" : "섞임"
            say("  \(g.name) (\(kind)): 판 \(g.sessions.count)개, 덩어리 \(kept.count)개" + (thrown > 0 ? " (exclude.txt 로 뺀 것 \(thrown)개 따로)" : "") + (lost > 0 ? " (읽지 못해 뺀 것 \(lost)개 따로)" : "")
                + " | 길이 " + zip(BenchMath.binNames, bins).map { "\($0) \($1)" }.joined(separator: ", ")
                + " | 가릴 수 없음: 1초 미만 \(causes[0]), 특징을 뽑지 못함 \(causes[1]), 멈추라는 말 \(causes[2])")
            var flagCounts: [String: Int] = [:]
            for i in kept { for f in items[i].flags { flagCounts[f, default: 0] += 1 } }
            if !flagCounts.isEmpty { say("    눈여겨볼 덩어리: " + flagCounts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)개" }.joined(separator: ", ")) }
            setRows.append(["name": g.name, "kind": g.kind, "sessions": g.sessions.count, "clips": kept.count, "excluded": thrown, "dropped": lost, "bins": bins,
                            "short": causes[0], "invalid": causes[1], "stop": causes[2], "flags": flagCounts])
        }
        json["sets"] = setRows
        say("  눈여겨볼 덩어리의 뜻: 4.35초 둘레는 말의 시작을 못 잡아 끝에서 4초로 잘렸을 수 있고, 24초 이상은 앞이 잘렸을 수 있고, 10초 초과는 특징에 앞 10초만 쓰이고,")
        say("  짧은데 글이 긴 것은 받아쓰기가 늦어 소리가 짧게 잡혔을 수 있다. 앱에서도 그렇게 잘리므로 빼지 않았다.")
        say()

        // 시간순 나눔의 쓰임.
        say("2. 시간순 나눔에서 덩어리의 쓰임 (한 덩어리는 한 가지 쓰임만 갖는다)")
        func names(_ ids: [Int]) -> String { ids.map { sets[items[$0].set].name + "/" + items[$0].name }.joined(separator: ", ") }
        func bySet(_ ids: [Int]) -> String {
            let counts = sets.indices.compactMap { s -> String? in
                let n = ids.filter { items[$0].set == s }.count
                return n > 0 ? "\(sets[s].name) \(n)개" : nil
            }
            return counts.isEmpty ? "없음" : counts.joined(separator: ", ")
        }
        say("  기준 재료: 녹음된 차례의 처음 \(b)개 (등록할 수 있는 주인 덩어리 \(can)개 가운데). 나온 묶음: \(bySet(material))")
        say("  기준 3 (등록 문장 3개에 해당하는 양): \(names(three.members))" + (three.skipped.isEmpty ? "" : " | 등록 규칙이 버린 것: \(names(three.skipped))"))
        if let more {
            say("  기준 B (더 많은 양, \(more.members.count)개): 재료를 끝까지 같은 규칙으로 합친 것" + (more.skipped.isEmpty ? "" : " | 등록 규칙이 버린 것: \(names(more.skipped))"))
        } else {
            say("  기준 B (더 많은 양): 주인 덩어리가 모자라 재지 못함 (등록할 수 있는 주인 덩어리가 12개 이상 있어야 한다)")
        }
        var roleRows: [[String: Any]] = []
        for (s, g) in sets.enumerated() where g.kind != "mixed" {
            let mine = active.filter { items[$0].set == s }
            var parts: [String] = []
            var counts: [String: Any] = ["name": g.name]
            for (role, title) in [(Role.material, "기준 재료"), (.anti, "반대 기준"), (.fit, "맞춤"), (.test, "재기")] {
                let ids = mine.filter { roles[$0] == role }
                guard !ids.isEmpty else { continue }
                let clear = ids.filter { decidable[$0] }.count
                parts.append("\(title) \(ids.count)개(가릴 수 있음 \(clear))")
                counts[role.rawValue] = ["count": ids.count, "decidable": clear]
            }
            say("  \(g.name): " + (parts.isEmpty ? "덩어리 없음" : parts.joined(separator: ", ")))
            roleRows.append(counts)
        }
        let idle = active.filter { !decidable[$0] && roles[$0] != .test }
        say("  가릴 수 없는 덩어리 가운데 재기가 아닌 쓰임을 받은 \(idle.count)개는 어느 표에도 들어가지 않는다. 표 2 에는 재기 쓰임의 가릴 수 없는 덩어리만 더한다.")
        say(String(format: "  재료는 %.1f초 이상에서만 뽑히므로 재기 쪽에는 1~%.1f초 덩어리의 몫이 전체보다 조금 크다.", Voice.benchEnrollSeconds, Voice.benchEnrollSeconds))
        let around = sets.filter { $0.kind == "ambient" }.count
        var notes: [String] = []
        if around == 0 { notes.append("주변 묶음이 없어 남을 받은 비율과 (가)는 재지 못함") }
        if around == 1 { notes.append("주변 묶음이 하나라 시간순 세 토막으로 나눴다. 반대 기준과 재기에 같은 사람이 들어가 (가)가 낙관적일 수 있다. 처음 보는 사람이 아니라 이미 들어 본 사람을 가리는 힘이다") }
        if around == 2 { notes.append("주변 묶음이 둘이라 한 묶음을 맞춤과 재기로 반씩 나눴다. 한계값 맞춤과 재기에 같은 사람이 들어가 맞춘 방식이 낙관적일 수 있다") }
        if around <= 2 { notes.append("주변 묶음이 \(around)개다. 남을 받은 비율은 이 한두 묶음의 사람과 소리에 대한 것이다") }
        for n in notes { say("  알림: \(n).") }
        say()
        json["split"] = ["materialSets": bySet(material), "sets": roleRows, "unusedUndecidable": idle.count, "notes": notes]

        var baseJSON: [String: Any] = [:]
        for (n, base) in bases.enumerated() {
            say(n == 0 ? "3. 기준 3 (등록 문장 3개에 해당하는 양)으로 잰 것" : "4. 기준 B (더 많은 양, \(base.members.count)개)로 잰 것")
            baseJSON[base.label] = describe(base, roles, evals[n], book: book[n], rounds: rounds, no: n + 3)
        }
        if more == nil {
            say("4. 기준 B (더 많은 양): 주인 덩어리가 모자라 재지 못함")
            say()
            baseJSON["B"] = NSNull()
        }
        json["bases"] = baseJSON

        say("읽는 법")
        say("- 주인 놓침은 주인의 말을 남으로 넘긴 비율, 남 받음은 남의 말을 주인으로 받은 비율이다. 남을 받으면 엉뚱한 조작이 나갈 수 있고, 주인을 놓치면 다시 말하면 된다. 두 비율을 한 점수로 합치지 않았다.")
        say("- 표 1 은 거리로 가릴 수 있는 덩어리만 센 것이고, 표 2 는 1초 미만, 특징을 뽑지 못한 것, 멈추라는 말을 앱이 하는 대로 모두 \"받음\"으로 더한 것이다. 앱에서 실제로 넘어가는 것은 표 2 쪽이다.")
        say("- 견줄 방식에서 먼저 볼 것은 규칙 2 줄끼리다. 남을 받지 않게 맞췄을 때 주인을 얼마나 놓치는가. (나)는 가장 가까운 기준과의 거리라 같은 한계값이면 저절로 주인 놓침이 줄고 남 받음이 는다. 그래서 맞춘 줄을 함께 본다.")
        say("- (가)는 지금 방식에 없는 주변 자료(반대 기준)를 더 쓴다. (나)는 평균을 낸 바로 그 덩어리들을 합치지 않고 따로 둔 것이라 자료의 양은 같다.")
        say("- 한계값 표(0.25~0.70)는 보여 주기만 한다. 그 표에서 가장 좋은 줄은 같은 덩어리로 고르고 잰 것이라 성적이 아니다. 맞춘 한계값의 성적은 견줄 방식의 표에 있다.")
        say("- \"나눔에 따른 흔들림\"은 같은 덩어리를 다시 섞어 나눈 값들의 5~95% 폭이다. 믿을 수 있는 범위가 아니고 윌슨 구간과 다르다. 시간순 한 번의 값이 그 폭의 끝에 있으면 우연히 좋거나 나쁜 재료에 결과가 걸린 것이다.")
        say("- 갈린 덩어리가 한쪽에서 6개보다 적으면 차이를 말할 수 없다(모두 한쪽이어도 5개까지는 우연일 확률이 0.05 를 넘는다).")
        say("- 정답은 묶음에서 온다. 주인 묶음에 옆 사람 말이, 주변 묶음에 주인의 대답이 섞였을 수 있다. \"들어 볼 덩어리\"를 들어 보고, 뺄 것은 녹음 폴더의 exclude.txt 에 한 줄에 하나씩 \"묶음 이름/소리 파일 이름\"으로 적고 다시 돌린다. 녹음은 지우지 않는다.")
        say("- 겹친 말은 섞인 특징이 된다. 특징 모델은 덩어리 전체를 한 사람으로 보고, 10초보다 짧은 소리는 되풀이해 10초를 채우며, 10초보다 길면 앞 10초만 쓴다.")
        say("- 앞부분만으로 가리기는 앱의 미리 가리기와 같지 않다. 저장된 덩어리는 말의 시작 0.2초 앞부터라 앞 1초에 든 말은 0.8초쯤이고, 앱은 받아쓴 조각이 올 때마다 지금에서 거꾸로 0.5~3초를 본다. 그만큼의 소리로 가릴 수 있는가의 근사다. 앱의 실제 때맞춤은 [미측정].")

        // 맨 위에 늘 적는 말과 경고. 본문을 만든 뒤에야 경고가 다 모인다.
        var head = ["목소리 구분 재기 (--voice-bench)", "녹음 폴더: \(root.path)"]
        head.append(String(format: "쓴 값: 한계 %.2f, 가릴 수 있는 가장 짧은 길이 %.1f초, 등록 규칙 %.1f초 이상 %d문장(첫 문장과 %.2f 넘게 멀면 버림), 씨앗 %llu, 무작위 나눔 %d번(버린 나눔 %d번)",
                           limit, shortest, Voice.benchEnrollSeconds, need, Voice.benchEnrollFar, seed, rounds, dropped))
        head.append("")
        head.append("먼저 알 것")
        head.append("- 덩어리들은 서로 독립이 아니다(같은 사람이 같은 자리에서 이어 말한 것이다). 그래서 대괄호 안의 범위(95% 윌슨 구간)는 실제보다 좁다.")
        head.append("- 분모가 \(BenchRate.few)보다 작은 비율에는 (믿기 어려움), 10개보다 적은 분포에는 (적음)을 달았다. 분모가 0 이면 0% 가 아니라 \"재지 못함\"이다.")
        head.append("- 모든 표의 기준은 등록 직후의 것으로 고정했다. 앱은 쓰는 동안 확실한 주인 말로 기준을 조금씩 옮기는데, 주인 묶음과 주변 묶음은 따로 녹음돼 실제 차례가 없어 그 효과는 넣지 않았다 [미측정].")
        if around <= 2 { head.append("- 주변 묶음이 \(around)개다. 남을 받은 비율은 이 한두 묶음의 사람과 소리에 대한 것이다.") }
        if !excluded.isEmpty {
            head.append("- exclude.txt 로 뺀 덩어리: " + excluded.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)개" }.joined(separator: ", ") + ". 빼고 잰 값은 낙관 쪽으로 치우칠 수 있다.")
        }
        head.append("")
        head.append("경고" + (warnings.isEmpty ? ": 없음" : ""))
        for w in warnings { head.append("- \(w)") }
        head.append("")
        json["warnings"] = warnings
        json["excluded"] = excluded
        let report = (head + out).joined(separator: "\n") + "\n"

        // 덩어리마다 한 줄. 시간순 나눔의 모든 표를 이 파일로 다시 셀 수 있다.
        var columns = ["set", "kind", "session", "file", "seconds", "bin", "decidable", "cause", "excluded", "role", "flags", "text"]
        for base in bases {
            let l = base.label
            columns += ["now_\(l)", "multi_\(l)", "anti_\(l)"] + Self.headNames.map { "head\($0.dropLast())_\(l)" } + plans.map { "says_\($0.key)_\(l)" }
        }
        var clipLines = [columns.joined(separator: "\t")]
        func cell(_ x: Float?) -> String { x.map { $0.isFinite ? String(format: "%.4f", $0) : "" } ?? "" }
        for i in items.indices {
            let c = items[i]
            let text = c.line.text.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
            var row = [sets[c.set].name, c.kind, c.line.session, c.name, String(format: "%.3f", c.seconds), BenchMath.binNames[c.bin], decidable[i] ? "1" : "0",
                       c.out ? c.dropped ?? "" : cause(i), c.excluded ? "1" : "0", c.kind == "mixed" || c.out ? "" : roles[i].rawValue, c.flags.joined(separator: ";"), text]
            for (n, base) in bases.enumerated() {
                let e = evals[n]
                row += (0..<3).map { cell(e.scores[$0][i]) }
                row += c.heads.map { h in cell(h.map { Voice.benchDistance(base.ref, $0) }) }
                // 판정은 가릴 수 있는 덩어리에만 적는다. owner 는 주인으로 봄, other 는 남으로 봄.
                row += e.rows.map { r in
                    guard decidable[i], let l = r.limit, let s = e.scores[r.plan.score][i] else { return "" }
                    return BenchMath.owns(s, l) ? "owner" : "other"
                }
            }
            clipLines.append(row.joined(separator: "\t"))
        }

        // 결과에는 받아쓴 글이 들어가므로 녹음 폴더 안에 둔다.
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyyMMdd-HHmmss"
        stamp.locale = Locale(identifier: "en_US_POSIX")
        var folder = root.appending(path: "bench-" + stamp.string(from: Date()))
        var again = 2
        while FileManager.default.fileExists(atPath: folder.path) {
            folder = root.appending(path: "bench-" + stamp.string(from: Date()) + "-\(again)")
            again += 1
        }
        do {
            try ClipStore.makeFolder(folder)
            let files: [(String, Data)] = [
                ("report.txt", Data(report.utf8)),
                ("summary.json", try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes])),
                ("clips.tsv", Data((clipLines.joined(separator: "\n") + "\n").utf8)),
                ("rounds.tsv", Data((roundLines.joined(separator: "\n") + "\n").utf8)),
            ]
            for (name, data) in files {
                let url = folder.appending(path: name)
                try data.write(to: url, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            }
        } catch { VoiceTools.fail("결과를 쓰지 못함: \(error.localizedDescription)") }
        print(report, terminator: "")
        print("결과 폴더: \(folder.path) (report.txt, summary.json, clips.tsv, rounds.tsv)")
        exit(0)
    }

    /// 기준 하나로 잰 모든 표를 글로 적고, 같은 수를 기계가 읽을 꼴로 돌려준다.
    private func describe(_ base: Base, _ roles: [Role], _ eval: Eval, book: [String: [Tally]], rounds: Int, no: Int) -> [String: Any] {
        var j: [String: Any] = ["members": base.members.count]
        let score = eval.scores[0]
        let owner = active.filter { items[$0].kind == "owner" && roles[$0] != .material }
        let other = active.filter { items[$0].kind == "ambient" }
        func place(_ i: Int) -> String { sets[items[i].set].name + "/" + items[i].name }

        // 분포와 지금 방식.
        say("\(no).1 거리 분포와 지금 방식 — 재료가 아닌 모든 덩어리를 잰 것 (주인 \(owner.count)개, 주변 \(other.count)개)")
        say("  아래 \(no).3 의 \"지금\" 줄은 재기 덩어리만 잰 것이라 분모가 달라 숫자가 다르다.")
        var groups: [(name: String, owner: Bool, members: [Int])] = [("주인 전체", true, owner)]
        for (s, g) in sets.enumerated() where g.kind == "owner" { groups.append(("주인 묶음 \(g.name)", true, owner.filter { items[$0].set == s })) }
        groups.append(("주변 전체", false, other))
        for (s, g) in sets.enumerated() where g.kind == "ambient" { groups.append(("주변 묶음 \(g.name)", false, other.filter { items[$0].set == s })) }
        let titles = ["전체"] + BenchMath.binNames
        var groupRows: [[String: Any]] = []
        say("  [거리 분포] 가릴 수 있는 덩어리의 기준과의 거리. 1초 미만은 거리가 없어 개수만 낸다.")
        let table = groups.map { ($0, cells($0.members, owner: $0.owner, score)) }
        for (g, c) in table {
            say("    \(g.name)")
            for (n, title) in titles.enumerated() {
                say("      \(title): " + (n == 1 ? "덩어리 \(c[n].count)개" : spreadText(c[n].gaps)))
            }
        }
        say(String(format: "  [지금 방식의 틀림] 거리 < %.2f 이면 주인. 표 1 은 거리로 가린 것만, 표 2 는 가릴 수 없어 앱이 그대로 받는 것을 더한 것.", limit))
        for (g, c) in table {
            say("    \(g.name) — " + (g.owner ? "주인을 남으로 넘긴 비율" : "남을 주인으로 받은 비율"))
            var binRows: [[String: Any]] = []
            for (n, title) in titles.enumerated() {
                // 표 1 과 표 2 는 견줄 방식의 표와 같은 셈(BenchMath.tables)으로 낸다. 주인 쪽이면 틀림이 놓침, 주변 쪽이면 받음이다.
                let t = g.owner ? BenchMath.tables(miss: c[n].wrong, owners: c[n].gaps.count, accept: 0, others: 0, blindOwners: c[n].blind, blindOthers: 0)
                    : BenchMath.tables(miss: 0, owners: 0, accept: c[n].wrong, others: c[n].gaps.count, blindOwners: 0, blindOthers: c[n].blind)
                let one = BenchRate(k: t[g.owner ? 0 : 1].k, n: t[g.owner ? 0 : 1].n)
                let two = BenchRate(k: t[g.owner ? 2 : 3].k, n: t[g.owner ? 2 : 3].n)
                say("      \(title): 표 1 \(one.text) | 표 2 \(two.text) | 가릴 수 없는 것 \(c[n].blind)개")
                binRows.append(["bin": title, "count": c[n].count, "undecidable": c[n].blind, "distance": spreadJSON(c[n].gaps), "table1": one.json, "table2": two.json])
            }
            groupRows.append(["name": g.name, "owner": g.owner, "bins": binRows])
        }
        j["groups"] = groupRows
        // 묶음 사이의 퍼짐. 조건을 묶음으로 나눠 녹음했을 때 그 차이가 평균에 묻히지 않게, 묶음별 값의 가장 작은 것과 큰 것을 모아 보인다(표 1, 전체 길이).
        var spreadRows: [String: Any] = [:]
        for (owner, title, key) in [(true, "주인 묶음별 주인 놓침", "ownerSets"), (false, "주변 묶음별 남 받음", "otherSets")] {
            let each = table.filter { $0.0.owner == owner && $0.0.name.hasPrefix(owner ? "주인 묶음 " : "주변 묶음 ") }
                .compactMap { g, c -> (String, Double)? in BenchRate(k: c[0].wrong, n: c[0].gaps.count).value.map { (String(g.name.dropFirst(6)), $0) } }
            guard let lo = each.min(by: { $0.1 < $1.1 }), let hi = each.max(by: { $0.1 < $1.1 }) else {
                say("  [묶음 사이의 퍼짐] \(title): 재지 못함")
                spreadRows[key] = NSNull()
                continue
            }
            say(String(format: "  [묶음 사이의 퍼짐] %@: 묶음 %d개, 가장 작은 값 %@ (%@), 가장 큰 값 %@ (%@)", title, each.count, percent(lo.1), lo.0, percent(hi.1), hi.0))
            spreadRows[key] = ["sets": each.count, "min": benchNumber(lo.1), "minSet": lo.0, "max": benchNumber(hi.1), "maxSet": hi.0]
        }
        j["setSpread"] = spreadRows

        let ownerGaps = owner.filter { decidable[$0] }.compactMap { score[$0] }, otherGaps = other.filter { decidable[$0] }.compactMap { score[$0] }
        say("  [한계값을 바꿔 가며] 표 1 기준. 보여 주기만 한다(이 표에서 가장 좋은 줄은 성적이 아니다).")
        var limitRows: [[String: Any]] = []
        for i in stride(from: 25, through: 70, by: 5) {
            let t = BenchMath.tally(owner: ownerGaps, other: otherGaps, BenchMath.mark(i))
            let miss = BenchRate(k: t.miss, n: ownerGaps.count), accept = BenchRate(k: t.accept, n: otherGaps.count)
            say(String(format: "    %.2f: 주인 놓침 %@ | 남 받음 %@", Double(i) / 100, miss.text, accept.text))
            limitRows.append(["limit": Double(i) / 100, "miss": miss.json, "accept": accept.json])
        }
        j["limits"] = limitRows

        // 섞임 묶음. 정답이 없어 틀림 비율을 내지 않고 분포만 낸다.
        var mixedRows: [[String: Any]] = []
        for (s, g) in sets.enumerated() where g.kind == "mixed" {
            let mine = items.indices.filter { items[$0].set == s && !items[$0].out }
            let c = cells(mine, owner: true, score)
            say("  [섞임 묶음 \(g.name)] 정답이 없어 분포만 낸다. 덩어리 \(mine.count)개, 가릴 수 없는 것 \(c[0].blind)개")
            say(String(format: "    거리: %@ | 한계 %.2f 아래 %d개", spreadText(c[0].gaps), limit, c[0].gaps.count - c[0].wrong))
            for n in 2..<5 { say("    \(titles[n]): \(spreadText(c[n].gaps))") }
            var bars = Array(repeating: 0, count: 20)
            for d in c[0].gaps { bars[max(0, min(19, Int(d * 10)))] += 1 }
            let shown = bars.enumerated().filter { $0.element > 0 }.map { String(format: "%.1f~%.1f: %d개", Double($0.offset) / 10, Double($0.offset + 1) / 10, $0.element) }
            say("    0.1 폭 칸: " + (shown.isEmpty ? "없음" : shown.joined(separator: ", ")))
            mixedRows.append(["name": g.name, "count": mine.count, "undecidable": c[0].blind, "belowLimit": c[0].gaps.count - c[0].wrong, "distance": spreadJSON(c[0].gaps),
                              "bins": (1..<5).map { ["bin": titles[$0], "count": c[$0].count, "distance": spreadJSON(c[$0].gaps)] as [String: Any] }, "histogram": bars])
        }
        j["mixed"] = mixedRows

        // 들어 볼 덩어리.
        func listen(_ ids: [Int], far: Bool) -> [[String: Any]] {
            let order = ids.filter { decidable[$0] }.sorted { a, b in
                let x = score[a] ?? 0, y = score[b] ?? 0
                return x != y ? (far ? x > y : x < y) : a < b
            }
            return order.prefix(5).map { i in
                say(String(format: "    %.3f | %.2f초 | \"%@\" | %@", score[i] ?? 0, items[i].seconds, items[i].line.text, items[i].path))
                return ["distance": benchNumber(score[i]), "seconds": benchNumber(items[i].seconds), "text": items[i].line.text, "clip": place(i)]
            }
        }
        say("  [들어 볼 덩어리] 기준에서 가장 먼 주인 덩어리 (거리 | 길이 | 글 | 파일)")
        let far = listen(owner, far: true)
        say("  [들어 볼 덩어리] 기준에 가장 가까운 주변 덩어리")
        let close = listen(other, far: false)
        j["listen"] = ["farOwners": far, "nearOthers": close]
        say()

        // 앞부분만으로 가리기.
        say("\(no).2 덩어리 앞부분만으로 가리기 (지금 방식, 재료가 아닌 모든 덩어리 가운데 그 길이 이상인 것)")
        var headRows: [[String: Any]] = []
        for h in 0..<3 {
            func side(_ members: [Int], owner: Bool) -> (rate: BenchRate, failed: Int, same: Int, both: Int) {
                var failed = 0, wrong = 0, count = 0, same = 0, both = 0
                for i in members where items[i].line.samples >= Self.headSamples[h] {
                    guard let p = items[i].heads[h] else { failed += 1; continue }
                    let says = BenchMath.owns(Voice.benchDistance(base.ref, p), limit)
                    count += 1
                    if says != owner { wrong += 1 }
                    if let whole = score[i] {
                        both += 1
                        if BenchMath.owns(whole, limit) == says { same += 1 }
                    }
                }
                return (BenchRate(k: wrong, n: count), failed, same, both)
            }
            let o = side(owner, owner: true), a = side(other, owner: false)
            say("  앞 \(Self.headNames[h]): 주인 놓침 \(o.rate.text) | 남 받음 \(a.rate.text) | 특징을 뽑지 못함 주인 \(o.failed), 주변 \(a.failed) | 끝까지 들은 판정과 같음 주인 \(o.same)/\(o.both), 주변 \(a.same)/\(a.both)")
            headRows.append(["seconds": Double(Self.headSamples[h]) / 16000, "miss": o.rate.json, "accept": a.rate.json, "ownerFailed": o.failed, "otherFailed": a.failed,
                             "ownerSame": o.same, "ownerBoth": o.both, "otherSame": a.same, "otherBoth": a.both])
        }
        say("  그 길이보다 짧은 덩어리는 뺐다(길이마다 분모가 다르다). 특징 모델은 짧은 소리를 되풀이해 10초를 채우므로 앞 1초 조각은 말 앞의 조용한 0.2초까지 열 번 되풀이된 소리다.")
        j["heads"] = headRows
        say()

        // 견줄 방식.
        say("\(no).3 견줄 방식 — 재기 덩어리만 잰 것 (같은 재기 덩어리, 같은 주인 재료)")
        say("  재기: 주인 \(eval.testOwners.count)개 + 가릴 수 없는 \(eval.blindOwners)개, 주변 \(eval.testOthers.count)개 + 가릴 수 없는 \(eval.blindOthers)개 | 맞춤: 주인 \(eval.fitOwners)개, 주변 \(eval.fitOthers)개 | 반대 기준 \(eval.antis)개")
        var methodRows: [[String: Any]] = []
        let now = eval.rows[0]
        let total = book.values.map(\.count).max() ?? 0
        for row in eval.rows {
            let r = tally(row, eval).rates
            let l = row.limit.map { String(format: "한계 %.2f", $0) } ?? "한계 없음"
            say("  \(row.plan.title) [\(l)]" + (row.note.isEmpty ? "" : " (\(row.note))"))
            say("    표 1: 주인 놓침 \(r[0].text) | 남 받음 \(r[1].text)")
            say("    표 2: 주인 놓침 \(r[2].text) | 남 받음 \(r[3].text)")
            var m: [String: Any] = ["key": row.plan.key, "title": row.plan.title, "limit": benchNumber(row.limit), "note": row.note,
                                    "table1": ["miss": r[0].json, "accept": r[1].json], "table2": ["miss": r[2].json, "accept": r[3].json]]
            if row.plan.key != "now", row.limit != nil {
                // 지금 방식과 같은 덩어리끼리 짝지어, 판정이 갈린 덩어리를 센다.
                // 판정은 "주인으로 봄"이 참이다. 주인 쪽은 거짓→참이 새로 받음, 주변 쪽은 참→거짓이 새로 넘김.
                let mine = BenchMath.flips(now.ownerSays, row.ownerSays), theirs = BenchMath.flips(now.otherSays, row.otherSays)
                let gained = mine.toTrue, lost = mine.toFalse, blocked = theirs.toFalse, leaked = theirs.toTrue
                guard BenchMath.pairedAgrees(gained: gained, lost: lost, blocked: blocked, leaked: leaked, nowMiss: now.miss, rowMiss: row.miss, nowAccept: now.accept, rowAccept: row.accept) else {
                    VoiceTools.fail("\(row.plan.title): 지금 방식 대비 갈린 수가 두 방식의 틀림 수와 맞지 않음. 도구의 셈이 틀렸다")
                }
                func verdict(_ x: Int, _ y: Int) -> String { BenchMath.paired(x, y).map { String(format: "부호 검정 p=%.3f", $0) } ?? "차이를 말할 수 없음" }
                say("    지금 방식 대비: 주인 쪽 갈림 \(gained + lost)개(지금은 놓쳤는데 받음 \(gained), 지금은 받았는데 놓침 \(lost)) \(verdict(gained, lost)) | 주변 쪽 갈림 \(blocked + leaked)개(지금은 받았는데 넘김 \(blocked), 지금은 넘겼는데 받음 \(leaked)) \(verdict(blocked, leaked))")
                m["paired"] = ["ownerGained": gained, "ownerLost": lost, "ownerP": benchNumber(BenchMath.paired(gained, lost)),
                               "otherBlocked": blocked, "otherLeaked": leaked, "otherP": benchNumber(BenchMath.paired(blocked, leaked))]
            }
            // 무작위 나눔의 중간값과 나눔에 따른 흔들림.
            let runs = book[row.plan.key] ?? []
            var parts: [String] = []
            var spreads: [String: Any] = [:]
            for (q, name) in ["표 1 주인 놓침", "표 1 남 받음", "표 2 주인 놓침", "표 2 남 받음"].enumerated() {
                let values = runs.compactMap { $0.rates[q].value }
                let mid = BenchMath.median(values), low = BenchMath.quantile(values, 0.05), high = BenchMath.quantile(values, 0.95)
                var at: Double?
                if let mine = r[q].value, !values.isEmpty { at = Double(values.filter { $0 <= mine }.count) / Double(values.count) }
                parts.append("\(name) 중간 \(percent(mid)) (흔들림 \(percent(low))~\(percent(high)), 시간순 값은 아래에서 \(percent(at)) 자리)")
                spreads[["miss1", "accept1", "miss2", "accept2"][q]] = ["rounds": values.count, "median": benchNumber(mid), "p05": benchNumber(low), "p95": benchNumber(high), "chronoAt": benchNumber(at)]
            }
            if total > 0 {
                say("    무작위 나눔 \(runs.count)번: " + parts[0] + " | " + parts[1])
                say("                    " + parts[2] + " | " + parts[3])
            }
            m["rounds"] = spreads
            methodRows.append(m)
        }
        if total == 0 { say(rounds == 0 ? "  무작위 나눔을 돌리지 않아 나눔에 따른 흔들림은 없음" : "  무작위 나눔 \(rounds)번이 모두 버려져(받아들인 재료가 3개가 안 됨) 나눔에 따른 흔들림은 없음") }
        j["methods"] = methodRows

        // 방식의 점수마다 한계값 전 구간의 두 비율(재기 덩어리, 표 1). 기계가 읽을 파일에만 낸다.
        var sweeps: [String: Any] = [:]
        for (s, name) in ["now", "multi", "anti"].enumerated() {
            let o = eval.testOwners.compactMap { eval.scores[s][$0] }, a = eval.testOthers.compactMap { eval.scores[s][$0] }
            guard s != 2 || eval.antis > 0 else { sweeps[name] = NSNull(); continue }
            let range = Self.range(s)
            sweeps[name] = (range.lo...range.hi).map { i -> [String: Any] in
                let t = BenchMath.tally(owner: o, other: a, BenchMath.mark(i))
                return ["limit": Double(i) / 100, "miss": t.miss, "owners": o.count, "accept": t.accept, "others": a.count]
            }
        }
        j["sweeps"] = sweeps
        say()
        return j
    }
}

// MARK: - 자기 점검

extension VoiceBench {
    /// 등록 흉내와 견줄 방식의 점수가 맞는 덩어리를 쓰는지, 손으로 만든 두 차원 특징으로 본다. 파일도 모델도 쓰지 않는다.
    /// 특징은 각도 a 의 단위 벡터이고, 두 특징의 거리는 1 - cos(각도 차)다.
    static func wiringCheck() -> (count: Int, failed: [String]) {
        var count = 0, failed: [String] = []
        func expect(_ name: String, _ ok: Bool) {
            count += 1
            if !ok { failed.append(name) }
        }
        func near(_ a: Float?, _ b: Double) -> Bool { a.map { abs(Double($0) - b) < 0.0001 } ?? false }
        func unit(_ degrees: Double) -> [Float] { [Float(cos(degrees * .pi / 180)), Float(sin(degrees * .pi / 180))] }
        let bench = VoiceBench(root: URL(filePath: "/"))
        // 아래 손 자료와 기대 값은 한계 0.45 로 짰다(75° 의 점수 0.5 가 한계 밖). 앱의 문의 한계가 바뀌어도 이 점검의 뜻은 그대로 둔다.
        bench.limit = 0.45
        bench.sets = [Group(name: "o", kind: "owner", started: 0, sessions: []), Group(name: "a", kind: "ambient", started: 1, sessions: [])]
        // (묶음, 각도 또는 특징 없음, 초, 멈추라는 말, 쓰임)
        let rows: [(Int, Double?, Double, Bool, Role)] = [
            (0, 0, 2, false, .material), (0, 180, 2, false, .material), (0, 30, 2, false, .material), (0, 15, 2, false, .material),
            (0, 75, 2, false, .test), (0, 15, 2, false, .test), (0, nil, 0.5, false, .test), (0, 10, 2, false, .fit),
            (1, 165, 2, false, .anti), (1, 75, 2, true, .anti), (1, 170, 2, false, .test), (1, nil, 0.5, false, .test), (1, nil, 0.5, false, .fit), (1, 120, 2, false, .fit),
            // 가릴 수 없는 재기 주인을 주변(하나)과 다른 수(둘)로 둬, 표 2 에서 두 수를 바꿔 넣으면 잡히게 한다.
            (0, nil, 0.6, false, .test),
        ]
        for (n, r) in rows.enumerated() {
            let samples = Int(r.2 * 16000)
            let line = ClipStore.Clip(file: "\(n).wav", session: "s", index: n, text: r.3 ? "멈춰" : "말", samples: samples, seconds: r.2, at: Double(n), lastVoice: Double(n), rest: nil, source: nil)
            var item = Item(set: r.0, kind: bench.sets[r.0].kind, line: line, path: "")
            item.print = r.1.map(unit)
            item.stop = r.3
            bench.items.append(item)
        }
        bench.prepare()
        // 등록: 0° 를 첫 문장으로, 180° 는 첫 문장과 거리 2 라 버리고, 30° 와 15° 를 받는다. 0° 와 30° 를 반씩 합치면 15°, 거기에 15° 를 1/3 섞어도 15°.
        guard let base = bench.enroll([0, 1, 2, 3], upTo: 3, label: "3") else {
            expect("손 자료 등록", false)
            return (count, failed)
        }
        expect("손 자료 등록이 받은 것", base.members == [0, 2, 3])
        expect("손 자료 등록이 버린 것", base.skipped == [1])
        expect("손 자료 평균 기준", near(Voice.benchDistance(base.ref, unit(15)), 0))
        let e = bench.evaluate(rows.map { $0.4 }, base)
        // 지금: 75° 는 15° 와 60° 차이라 0.5, 170° 는 155° 차이라 1 + cos 25° = 1.90631.
        expect("손 자료 지금 점수", near(e.scores[0][4], 0.5) && near(e.scores[0][5], 0) && near(e.scores[0][10], 1.90631))
        // (나): 기준을 낸 0°, 30°, 15° 가운데 가장 가까운 것. 75° 는 30° 와 45° 차이라 0.29289, 170° 는 30° 와 140° 차이라 1 + cos 40° = 1.76604.
        // 등록이 버린 180° 가 들어가면 170° 의 점수가 0.01519 로 무너진다.
        expect("손 자료 여러 기준 점수", near(e.scores[1][4], 0.29289) && near(e.scores[1][5], 0) && near(e.scores[1][10], 1.76604))
        // (가): 지금 점수 - 가릴 수 있는 반대 기준(165°) 가운데 가장 가까운 것. 멈추라는 말인 75° 반대 기준은 쓰지 않는다.
        // 75° 는 0.5 - 1 = -0.5, 15° 는 0 - (1 + cos 30°) = -1.86603, 170° 는 1.90631 - (1 - cos 5°) = 1.90250.
        expect("손 자료 반대 기준 점수", near(e.scores[2][4], -0.5) && near(e.scores[2][5], -1.86603) && near(e.scores[2][10], 1.90250))
        expect("손 자료 반대 기준 수", e.antis == 1)
        // 재기: 가릴 수 있는 주인 둘(4, 5)과 주변 하나(10), 가릴 수 없는 주인 둘(6, 14)과 주변 하나(11). 맞춤의 짧은 주변(12)은 세지 않는다.
        expect("손 자료 재기 수", e.testOwners == [4, 5] && e.testOthers == [10] && e.blindOwners == 2 && e.blindOthers == 1 && e.fitOwners == 1 && e.fitOthers == 1)
        // 지금(0.45): 75° 를 놓쳐 표 1 놓침 1/2, 표 2 놓침 1/(2+2), 남 받음 표 1 0/1, 표 2 (0+1)/(1+1).
        // 두 수를 바꿔 넣으면 표 2 가 1/3 과 2/3 이 되어 어긋난다.
        let now = bench.tally(e.rows[0], e).rates
        expect("손 자료 지금 표", now.map(\.k) == [1, 0, 1, 1] && now.map(\.n) == [2, 1, 4, 2])
        // (나) 0.45 그대로: 75° 를 받아 놓침 0. 지금과 짝지으면 주인 쪽 새로 받음 하나.
        let multi = e.rows[3]
        let f = BenchMath.flips(e.rows[0].ownerSays, multi.ownerSays)
        expect("손 자료 여러 기준 표", multi.plan.key == "multi" && multi.miss == 0 && multi.accept == 0 && f.toTrue == 1 && f.toFalse == 0)
        return (count, failed)
    }

    /// voice.json 에서 견줄 때 읽는 것.
    private struct Saved: Decodable { var owner: [Float]? }

    /// --self-check. 첫 부분은 셈을 손으로 계산한 값과 견준다(파일도 모델도 쓰지 않는다).
    /// 둘째 부분은 실제 Voice 를 만들어 등록, 판정, 미리 가리기를 돌리고 도구의 계산과 견준다. Voice.swift 끝의 사본들이 원본과 같은 값을 내는지 보는 것이다.
    /// 둘째 부분은 LIPSYNC_GUIDES 가 바깥에서 주어졌고, 그 폴더가 녹음 폴더 아래의 빈 폴더일 때만 돈다. 사용자의 실제 voice.json 에는 닿을 수 없다.
    static func selfCheck(root: URL) async -> Never {
        let plain = BenchMath.check(), wired = wiringCheck(), limits = Voice.limitCheck()
        let math = (count: plain.count + wired.count + limits.count, failed: plain.failed + wired.failed + limits.failed)
        print("셈 점검: \(math.count)개 가운데 틀림 \(math.failed.count)개 (셈 \(plain.count)개, 손 자료로 본 짜임 \(wired.count)개, 자리마다의 목소리 한계 \(limits.count)개)")
        for name in math.failed { print("  틀림: \(name)") }
        guard let given = ProcessInfo.processInfo.environment["LIPSYNC_GUIDES"] else {
            print("앱과의 견줌: 건너뜀 (LIPSYNC_GUIDES 를 녹음 폴더 아래의 빈 폴더로 주면 실제 등록, 판정, 미리 가리기와 견준다)")
            exit(math.failed.isEmpty ? 0 : 1)
        }
        // Voice 는 만들어질 때 voice.json 을 읽고, 그 자리는 처음 쓰일 때 한 번 정해진다. 그래서 아래 조건을 Voice 를 만들기 전에 본다.
        let guides = VoiceTools.real(URL(filePath: given)), home = VoiceTools.real(root)
        var isFolder: ObjCBool = false
        // 있는 폴더인지 먼저 본다. 없는 경로는 심볼릭 링크가 풀리지 않아(/tmp 와 /private/tmp) 아래인지 견줄 수 없다.
        guard FileManager.default.fileExists(atPath: guides.path, isDirectory: &isFolder), isFolder.boolValue else { VoiceTools.fail("LIPSYNC_GUIDES(\(given)) 폴더가 없어 앱과의 견줌을 돌리지 않음. 빈 폴더를 만들어 준다") }
        guard guides.path.hasPrefix(home.path + "/") else { VoiceTools.fail("LIPSYNC_GUIDES(\(given)) 가 녹음 폴더 아래가 아니라 앱과의 견줌을 돌리지 않음") }
        guard let inside = try? FileManager.default.contentsOfDirectory(atPath: guides.path), inside.isEmpty else { VoiceTools.fail("LIPSYNC_GUIDES(\(given)) 가 빈 폴더가 아니라 앱과의 견줌을 돌리지 않음") }
        guard math.failed.isEmpty else { exit(1) }

        let bench = VoiceBench(root: root)
        bench.load()
        let diarizer: DiarizerManager
        do { diarizer = try await Voice.benchDiarizer() } catch { VoiceTools.fail("목소리 구분 모델을 준비하지 못함: \(error.localizedDescription)") }
        bench.extract(with: diarizer)
        bench.prepare()
        let owners = bench.active.filter { bench.items[$0].kind == "owner" }
        let file = URL(filePath: given).appending(path: "voice.json")
        func owner() -> [Float]? { (try? JSONDecoder().decode(Saved.self, from: Data(contentsOf: file)))?.owner }
        func sound(_ i: Int) -> [Float] { (try? ClipStore.readSound(URL(filePath: bench.items[i].path))) ?? [] }
        func place(_ i: Int) -> String { bench.sets[bench.items[i].set].name + "/" + bench.items[i].name }
        var passed = 0, failed = 0, unknown = 0
        /// ok 가 nil 이면 견주지 못한 것이다. 통과로 세지 않는다.
        func mark(_ ok: Bool?, _ what: String) {
            if ok == true { passed += 1 } else if ok == false { failed += 1 } else { unknown += 1 }
            print("  \(ok == true ? "같음" : ok == false ? "다름" : "견주지 못함"): \(what)")
        }
        /// 두 기준이 성분마다 같은지. 오차를 넘으면 실제로 얼마나 다른지 재서 두 기준 사이의 거리로 판정한다.
        func same(_ a: [Float]?, _ b: [Float]) -> (ok: Bool, note: String) {
            guard let a, a.count == b.count, !a.isEmpty else { return (false, "기준이 없거나 길이가 다름") }
            let worst = zip(a, b).map { abs($0 - $1) }.max() ?? 0
            if worst <= 0.000001 { return (true, String(format: "성분 차이 최대 %.7f", worst)) }
            let d = Voice.benchDistance(a, b)
            return (d < 0.0001, String(format: "성분 차이 최대 %.6f, 두 기준 사이의 거리 %.6f%@", worst, d, d < 0.0001 ? " — 계산 장치에 따른 작은 차이" : ""))
        }

        print("앱과의 견줌 (voice.json 은 \(file.path) 에만 생기고 끝나면 지운다)")
        let voice = Voice()
        var logs: [String] = []
        voice.onLog = { logs.append($0) }
        voice.start()
        for _ in 0..<600 where !voice.summary.ready { try? await Task.sleep(for: .milliseconds(100)) }
        guard voice.summary.ready else { VoiceTools.fail("앱의 목소리 구분이 준비되지 않음") }

        // 하나, 등록: 시간순 주인 덩어리를 실제 enroll 에 차례로 넣는다.
        voice.enroll(true)
        var took: [Int] = [], fed = 0, done = false
        /// 넣은 덩어리마다 앱이 받았는지와, 넣을 때 앱이 이미 받아 둔 첫 문장. 문턱 사본이 어디까지 견줘졌는지 셀 때 쓴다.
        var trail: [(i: Int, kept: Bool, first: Int?)] = []
        for i in owners {
            let before = voice.summary.enrolled ?? 0
            let first = took.first
            let finished = voice.enroll(sound(i))
            fed += 1
            let kept = finished || (voice.summary.enrolled ?? 0) > before
            if kept { took.append(i) }
            trail.append((i, kept, first))
            if finished { done = true; break }
        }
        let mine = bench.enroll(Array(owners.prefix(fed)), upTo: Voice.sentences.count, label: "3")
        mark(done && mine != nil, "등록이 끝남 (넣은 주인 덩어리 \(fed)개)")
        mark(mine?.members == took, "등록이 받아들인 덩어리: 앱 [\(took.map(place).joined(separator: ", "))], 도구 [\((mine?.members ?? []).map(place).joined(separator: ", "))]")
        guard let mine else {
            try? FileManager.default.removeItem(at: file)
            print("앱과의 견줌: 등록을 끝내지 못해 여기서 멈춤")
            exit(1)
        }
        let enrolled = same(owner(), mine.ref)
        mark(enrolled.ok, "등록 뒤 voice.json 의 주인 기준과 도구의 기준 3 (\(enrolled.note))")

        // 둘, 판정: 주인과 주변 덩어리 몇 개를 실제 accepts 에 넣는다. 앱이 기준을 따라가게 하므로 매번 직전의 기준을 다시 읽는다.
        var picks = Array(owners.filter { bench.decidable[$0] && !mine.members.contains($0) }.prefix(4))
        for s in bench.sets.indices where bench.sets[s].kind == "ambient" { picks += bench.active.filter { bench.items[$0].set == s && bench.decidable[$0] }.prefix(2) }
        if let short = bench.active.first(where: { bench.cause($0) == "짧음" }) { picks.append(short) }
        for i in picks {
            let before = owner()
            logs = []
            let got = voice.accepts(sound(i), text: bench.items[i].line.text, working: false)
            let line = logs.first { $0.hasPrefix("목소리 거리 ") }
            guard let before else { mark(nil, "\(place(i)): voice.json 의 주인 기준을 읽지 못함"); continue }
            guard bench.decidable[i], let print = bench.items[i].print else {
                mark(got && line == nil, "\(place(i)): 가릴 수 없는 덩어리(\(bench.cause(i)))를 앱이 거리 없이 받음")
                continue
            }
            let d = Voice.benchDistance(before, print)
            let want = BenchMath.owns(d, bench.limit)
            mark(got == want, String(format: "%@: 판정 앱 %@, 도구 %@ (도구의 거리 %.4f)", place(i), got ? "받음" : "넘김", want ? "받음" : "넘김", d))
            if let logged = line.flatMap({ $0.split(separator: " ").dropFirst(2).first }).flatMap({ Double($0) }) {
                // 앱은 소수 둘째 자리까지 찍는다. 반올림해 같은 값인지 본다.
                mark(abs(logged - Double(d)) <= 0.00501, String(format: "%@: 앱이 찍은 거리 %.2f, 도구의 거리 %.4f", place(i), logged, d))
            } else {
                mark(nil, "\(place(i)): 앱이 찍은 거리 줄을 찾지 못함")
            }
            // accepts 는 거리 0.25 미만이고 2초 이상인 주인 말로 기준을 몫 0.05 만큼 옮긴다(이 점검에서만 쓰는 사본).
            if want, d < 0.25, bench.items[i].seconds >= 2 {
                let moved = same(owner(), Voice.benchBlend(before, print, 0.05))
                mark(moved.ok, "\(place(i)): 따라간 뒤의 기준 (\(moved.note))")
            } else {
                mark(owner().map { $0 == before }, "\(place(i)): 기준이 그대로임")
            }
        }

        // 셋, 미리 가리기: 앞 1.0초 조각을 실제 glance 에 넣는다. 0.4초 안의 되풀이는 앞 결과를 다시 쓰므로 사이를 띄운다.
        let heads = [owners.first { bench.items[$0].line.samples >= Self.headSamples[0] && !mine.members.contains($0) },
                     bench.active.first { bench.items[$0].kind == "ambient" && bench.items[$0].line.samples >= Self.headSamples[0] }].compactMap { $0 }
        for i in heads {
            try? await Task.sleep(for: .milliseconds(450))
            guard let ref = owner() else { mark(nil, "\(place(i)): voice.json 의 주인 기준을 읽지 못함"); continue }
            let who = voice.glance(Array(sound(i).prefix(Self.headSamples[0])))
            let want: Voice.Who = bench.items[i].heads[0].map { BenchMath.owns(Voice.benchDistance(ref, $0), bench.limit) ? .owner : .other } ?? .tooShort
            mark(who == want, "\(place(i)): 앞 1.0초 미리 가리기 앱 \(who), 도구 \(want)")
        }

        // 넷, 등록이 첫 문장과 먼 말을 버리는가. 주인 덩어리 하나 뒤에 주변의 1.5초 이상 덩어리를 넣어, 0.4 사본이 실제로 견줘지는 갈래를 지나게 한다.
        // 앱의 주인은 이미 정해져 있고 enroll(true) 는 받아 둔 문장만 비운다. 끝나기 전에 enroll(false) 로 닫으므로 voice.json 은 바뀌지 않는다.
        let head = mine.members[0]
        if let far = bench.active.first(where: { bench.items[$0].kind == "ambient" && bench.enrollable[$0] }),
           let a = bench.items[head].print, let b = bench.items[far].print {
            voice.enroll(true)
            _ = voice.enroll(sound(head))
            let before = voice.summary.enrolled ?? 0
            _ = voice.enroll(sound(far))
            let kept = (voice.summary.enrolled ?? 0) > before
            voice.enroll(false)
            let d = Voice.benchDistance(a, b)
            let want = d <= Voice.benchEnrollFar
            mark(before == 1 && kept == want, String(format: "%@ 뒤의 %@: 등록 앱 %@, 도구 %@ (첫 문장과의 거리 %.4f)", place(head), place(far), kept ? "받음" : "버림", want ? "받음" : "버림", d))
            trail.append((far, kept, head))
        } else {
            mark(nil, "주변 묶음에 1.5초 이상이고 특징이 유효한 덩어리가 없어 등록의 버림 갈래를 견주지 못함")
        }

        // 이번 자료가 문턱 사본을 얼마나 좁게 견줬는가. 앱의 받음과 버림 사이에 든 값이면 어떤 문턱이든 이번 견줌은 같음으로 나온다.
        var keptFar: [Float] = [], droppedFar: [Float] = [], keptLong: [Double] = [], droppedLong: [Double] = []
        for t in trail {
            guard let p = bench.items[t.i].print else { continue }
            let seconds = bench.items[t.i].seconds
            if let f = t.first, let q = bench.items[f].print, seconds >= Voice.benchEnrollSeconds {
                // 길이가 넉넉한 덩어리의 받음과 버림은 첫 문장과의 거리로 갈린 것이다.
                let d = Voice.benchDistance(q, p)
                if t.kept { keptFar.append(d) } else { droppedFar.append(d) }
            }
            // 첫 문장과 가깝거나 첫 문장이 아직 없는 덩어리의 받음과 버림은 길이로 갈린 것이다. 특징이 없는(1초 미만) 덩어리는 세지 않는다.
            if t.first.flatMap({ f in bench.items[f].print.map { Voice.benchDistance($0, p) } }).map({ $0 <= Voice.benchEnrollFar }) ?? true {
                if t.kept { keptLong.append(seconds) } else { droppedLong.append(seconds) }
            }
        }
        /// 아래쪽 끝과 위쪽 끝. 한쪽이 없으면 그쪽은 이번 자료로 견줘지지 않은 것이다.
        func range(_ lo: Double?, _ hi: Double?, _ unit: String, low: String, high: String) -> String {
            let a = lo.map { String(format: "\(low) %.4f\(unit) 초과", $0) } ?? "\(low.split(separator: " ")[0]) 것이 없어 아래쪽 끝은 견줘지지 않음"
            let b = hi.map { String(format: "\(high) %.4f\(unit) 이하", $0) } ?? "\(high.split(separator: " ")[0]) 것이 없어 위쪽 끝은 견줘지지 않음"
            return a + ", " + b
        }
        print(String(format: "  견줘진 범위: 거리 문턱(사본 %.2f): ", Voice.benchEnrollFar)
              + range(keptFar.max().map(Double.init), droppedFar.min().map(Double.init), "", low: "받은 것의 가장 큰 거리", high: "버린 것의 가장 작은 거리") + ". 이 범위 안의 문턱이면 이번 견줌은 같음으로 나온다")
        print(String(format: "  견줘진 범위: 길이 문턱(사본 %.1f초): ", Voice.benchEnrollSeconds)
              + range(droppedLong.max(), keptLong.min(), "초", low: "버린 것의 가장 긴 길이", high: "받은 것의 가장 짧은 길이") + ". 이 범위 안의 문턱이면 이번 견줌은 같음으로 나온다")

        try? FileManager.default.removeItem(at: file)
        print("앱과의 견줌: 같음 \(passed)개, 다름 \(failed)개, 견주지 못함 \(unknown)개")
        exit(failed == 0 && unknown == 0 ? 0 : 1)
    }
}
