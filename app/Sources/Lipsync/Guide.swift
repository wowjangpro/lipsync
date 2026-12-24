import SwiftUI

/// 사용자에게 보이는 안내 글. 처음 설정과 설정 창, 입술 옆 말풍선이 여기 것을 같이 쓴다. 글은 이 파일 한 곳에서만 고친다.
/// 적힌 말은 모두 코드로 확인한 사실이다. 코드가 보장하지 않는 것은 적지 않는다.
enum Guide {
    /// 입술을 누르면 생기는 일. 켜져 있든 꺼져 있든 참인 말로 둔다.
    static let press = "누르면 듣기가 켜지고 꺼집니다"
    /// 입술 옆 말풍선의 한 줄.
    static let hint = "입술을 \(press)"

    // 말과 글 두 가지 시키는 법을 그림으로 보이는 카드의 글.
    static let primerTitle = "립싱크에게 시키는 두 가지 방법"
    static let primerTry = "단축키를 직접 눌러 보세요."
    static let talkTitle = "말로 시키기"
    static let talkRule = "입술이 켜져 있어야 소리를 듣습니다."
    static let talkOther = "입술을 눌러도 켜지고 꺼집니다."
    static let typeTitle = "글로 시키기"
    static let typeRule = "입술이 켜져 있든 꺼져 있든 쓸 수 있습니다."
    static let typeOther = "메뉴 막대의 \"글로 시키기…\"로도 열립니다."

    static let title = "립싱크 안내"
    /// 처음 설정에서만 제목 아래에 보인다.
    static let revisit = "설정의 \"안내\"에서 언제든 다시 볼 수 있습니다."

    /// 보이지 않는 이음 글자. 수와 단위 사이에서 줄이 바뀌지 않게 한다.
    private static let glue = "\u{2060}"

    struct Line: Identifiable {
        /// 굵게 적는 머리. 없으면 본문만 적는다.
        var head: String?
        let body: String
        var id: String { body }
    }
    struct Part: Identifiable {
        let title: String
        let icon: String
        let lines: [Line]
        var id: String { title }
    }

    /// 사용 방법, 특징, 사용 팁. 단축키와 기다리는 시간은 지금 설정된 값으로 적는다.
    @MainActor static var using: [Part] {
        [
            Part(title: "사용 방법", icon: "mouth", lines: [
                Line(head: "켜고 끄기", body: "화면 위 가운데의 입술을 누르면 듣기가 켜지고, 다시 누르면 꺼집니다. \(Prefs.hotKeyLabel) 나 메뉴 막대 아이콘의 \"듣기 켜기\"로도 됩니다."),
                Line(head: "말로 시키기", body: "켜지면 입술에 색이 들어옵니다. 부르는 말 없이 시킬 일을 말하면 됩니다. 지금 하는 일은 입술 아래에 보입니다. 처음 켤 때는 받아쓰기 모델을 내려받느라 시간이 걸릴 수 있습니다."),
                Line(head: "글로 시키기", body: "\(Prefs.typeKeyLabel) 를 누르거나 메뉴 막대의 \"글로 시키기…\"를 고르면 입술 아래에 글 칸이 열립니다. 듣기가 꺼져 있어도 쓸 수 있습니다."),
            ]),
            Part(title: "특징", icon: "sparkles", lines: [
                Line(head: "화면을 보고 대신 조작합니다", body: "마우스와 키보드를 대신 움직입니다. 처음 보는 프로그램은 메뉴와 웹에서 사용법을 찾아 익히고, 노트에 적어 두었다가 다음에 씁니다."),
                Line(head: "자리를 뺏지 않습니다", body: "직접 마우스나 키보드를 쓰면 비서는 기다립니다. 손을 떼고 \(Int(Prefs.awaySec))\(glue)초(설정 > 일반에서 바꿈)가 지나면 이어 갑니다."),
                Line(head: "때를 정해 시킬 수 있습니다", body: "\"10분 뒤에\", \"매일 오전 10시에\"처럼 말하면 그때 합니다. 잡아 둔 일정은 설정 > 일과 기억에서 보고 취소합니다."),
                Line(head: "내 목소리를 익힙니다", body: "일을 스무 번쯤 시키면 가장 많이 시킨 목소리를 주인으로 정하고 알려 드립니다. 그 뒤로 다른 목소리의 말은 Claude 로 넘기지 않습니다."),
            ]),
            Part(title: "사용 팁", icon: "lightbulb", lines: [
                Line(head: "멈추기", body: "\"멈춰\", \"그만\", \"정지\"라고 말하거나 Esc 를 1초 안에 두 번 누릅니다. 일하는 중에는 입술 아래의 네모 단추도 됩니다. 듣기를 끄는 것은 멈춤이 아닙니다. 하던 일은 이어집니다."),
                Line(head: "이어 하기", body: "\"계속해\"라고 하거나 입술 아래의 세모 단추를 누릅니다. 말로 다시 열리지 않으면 1초 넘게 말하거나 글 칸으로 시킵니다."),
                Line(head: "승인이 말로 안 될 때", body: "목소리를 확인하지 못하면 말로는 승인되지 않습니다. 승인 단추를 누르거나 글 칸에 답합니다. 45초 동안 답이 없으면 취소됩니다."),
                Line(head: "잘 안 될 때", body: "설정 > 점검에서 무엇이 빠졌는지 봅니다."),
            ]),
        ]
    }

    /// 보안과 사생활, 알려진 한계. 무엇을 하고 무엇을 하지 않는지만 적는다.
    static let safety: [Part] = [
        Part(title: "보안과 사생활", icon: "lock.shield", lines: [
            Line(head: "Claude 로 보내는 것", body: "일하는 동안의 화면 그림, 화면의 글자, 받아쓴 말이 Claude 로 전송됩니다. 익힌 사용법과 지난 작업 기록의 글도 함께 실립니다. 웹을 찾을 때는 검색어와 읽는 주소가 밖으로 나갑니다."),
            Line(head: "보내지 않는 것, 가리는 것", body: "앱에는 소리를 다른 곳으로 보내는 코드가 없습니다. 말은 macOS 의 받아쓰기로 글이 되고, 목소리는 특징 값만 이 맥에 둡니다. 일하는 프로그램이 아닌 창은 화면 그림에서 회색으로 가립니다(기본 켬). \"이 창은 보지 마\"라고 하면 그 창도 가립니다."),
            Line(head: "승인을 받는 일", body: "묻는 창에 무엇을 하려는지가 물음 한 문장으로 나옵니다. \"메시지 보내 줘\", \"등록해 줘\"처럼 바로 시킨 일은 묻지 않고 합니다. 지우기, 덮어쓰기, 결제, 계정과 권한에 관한 일은 시켰어도 묻고, 시키지 않은 보내기도 묻습니다. 그런 일인지는 Claude 가 판단하고, 앱도 단추 이름과 글쇠를 따로 봅니다. 둘 다 놓칠 수 있습니다. 일정으로 건 일은 걸 때 허락한 범위 안이면 다시 묻지 않습니다."),
            Line(head: "승인해도 하지 않는 일", body: "맥 끄기·재시동·로그아웃, 디스크 지우기와 포맷, 맥 초기화, 관리자 권한 얻기는 하지 않습니다. 터미널, 스크립트 편집기, 코드 편집기, 개발자 도구로 명령이나 코드를 실행하는 것도 기본으로 막습니다(설정 > 안전과 사생활). Claude 에게 준 지침과 앱의 검사 두 겹이며, 앱의 검사는 정해진 이름과 무늬만 봅니다."),
            Line(head: "토큰과 기록", body: "Claude 토큰은 로그인 키체인에 저장하고 파일로 쓰지 않습니다. 작업 기록에는 시킨 말과 한 일만 남기고 30일 뒤 지웁니다. 입력한 글의 내용과 화면은 남기지 않습니다. 설정 > 일과 기억에서 열어 보거나 모두 지울 수 있습니다."),
        ]),
        Part(title: "알려진 한계", icon: "exclamationmark.triangle", lines: [
            Line(body: "1초보다 짧은 말은 누구 목소리인지 가리지 못합니다. 주인이 정해진 뒤에도 받아들입니다."),
            Line(body: "Apple 공증 없이 자체 서명만 한 앱입니다. 새 버전을 내려받아 설치하면 처음 열 때 경고가 뜰 수 있습니다."),
        ]),
    ]

    // 처음 설정의 다른 단계에 적는 글. 안내 페이지와 같은 사실을 말하므로 여기 함께 둔다.
    /// 첫 화면의 기록 줄.
    static let recordsHead = "기록 파일은 이 맥에 둡니다"
    static let recordsBody = "익힌 사용법과 작업 기록은 이 맥에 저장합니다. 일할 때는 그 글이 Claude 로 가는 글에 함께 실립니다. 목소리의 특징은 보내지 않습니다."
    /// 두뇌를 돌리는 데 드는 가장 낮은 Node.js 판. 끝의 0 은 떼고 적는다.
    static let nodeNeed = "Node.js \(Brain.needs.prefix(2).map(String.init).joined(separator: "."))"
    /// Node.js 가 없어서 일을 시작하지 못할 때.
    static let noNode = "이 맥에 \(nodeNeed) 이상이 없어서 일을 시작할 수 없습니다. 설치한 뒤 다시 시켜 주세요."
    /// Node.js 단계의 머리글.
    static let nodeWhy = "립싱크를 돌리려면 \(nodeNeed) 이상이 필요한데 이 맥에서 찾지 못했습니다. 아래 창을 누르고 엔터를 치면 설치합니다. 관리자 암호는 필요 없고, 이 앱의 자료 폴더에만 넣습니다."
    /// 권한 단계에서 마이크를 쓰는 까닭.
    static let micWhy = "말로 시키는 일을 알아듣는 데 씁니다. 소리는 macOS 의 받아쓰기로 글로 바뀝니다."
    /// 말해 보기 단계에서 입술을 알리는 줄.
    static let lips = "화면 위 가운데에 입술 캐릭터가 떠 있습니다. \(press). 시킨 말과 지금 하는 일이 그 아래에 보입니다."
}

/// 안내 글을 그린 것. 처음 설정의 마지막 단계와 설정 창의 안내 칸이 같은 것을 쓴다.
/// 색은 뜻 색만 써서 밝은 모양과 어두운 모양을 시스템대로 따른다.
struct GuideView: View {
    private let accent = Color(red: 0.93, green: 0.25, blue: 0.62)
    /// 두 자리에서 이 그림이 받는 폭. 창을 띄우지 않고 그려 볼 때 쓴다.
    static let settingsWidth: CGFloat = 720 - 24 * 2, onboardingWidth: CGFloat = 720 - 28 * 2 - 14

    @StateObject private var primer = PrimerModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            PrimerView(model: primer, column: 290)
                .padding(16).frame(maxWidth: .infinity)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
                // 단축키를 바꾸고 돌아오면 바뀐 그림을 보인다.
                .onAppear { primer.reload() }
            // 왼쪽은 쓰는 법, 오른쪽은 지키는 것. 한눈에 갈리게 두 단으로 놓는다.
            HStack(alignment: .top, spacing: 24) {
                column(Guide.using)
                column(Guide.safety)
            }
        }
    }

    private func column(_ parts: [Guide.Part]) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(parts) { part in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: part.icon).font(.system(size: 14)).foregroundStyle(accent).frame(width: 20)
                        Text(part.title).font(.system(size: 15, weight: .bold))
                    }
                    .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                    ForEach(part.lines) { line in
                        VStack(alignment: .leading, spacing: 2) {
                            if let head = line.head { Text(head).font(.system(size: 13, weight: .semibold)) }
                            Text(line.body).font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}
