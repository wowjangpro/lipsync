// 점검: 멈춘 사실이 할 일 항목에 서는 자리와 서지 않는 자리, 지우는 때, 글의 꼴, 들린 말의 갈래와 덧붙임, 지침 한 항목.
// 할 일 목록과 차례를 직접 움직여 글을 본다. 모델도 화면도 쓰지 않는다. 하나라도 어긋나면 종료 값이 1 이다.
import * as todos from '../src/todos.ts'
import { asideFor, gateAfter } from '../src/gate.ts'
import { HEED, IGNORE, SYSTEM_PROMPT } from '../src/prompt.ts'

// 할 일 목록이 앱에 보내는 줄은 점검 출력에 섞지 않는다.
const write = process.stdout.write.bind(process.stdout)
process.stdout.write = ((chunk: string | Uint8Array, ...rest: never[]) => (String(chunk).startsWith('{"t":"todos"') ? true : write(chunk, ...rest))) as typeof process.stdout.write

let checked = 0
let failed = 0
function check(name: string, got: unknown, want: unknown) {
  checked++
  const [g, w] = [JSON.stringify(got), JSON.stringify(want)]
  if (g !== w) failed++
  console.log(`${g === w ? '통과' : '실패'} | ${name} | 기대 ${w} | 나온 것 ${g}`)
}
/** 한 묶음을 돌린다. 던지면 실패 하나로 센다. */
function part(name: string, run: () => void) {
  try {
    run()
  } catch (e) {
    checked++
    failed++
    console.log(`실패 | ${name} | 던짐: ${e instanceof Error ? e.message : String(e)}`)
  }
}

// 지난 시간이 글에 들어가므로 시계를 정해 둔다.
let now = 1_000_000_000
Date.now = () => now
const pass = (sec: number) => (now += sec * 1000)

/** 묶음마다 깨끗한 목록과 차례에서 시작한다. 살아 있는 일은 끝내고 지우고, 마지막 사용자 말도 버린다. */
function fresh() {
  for (const t of todos.pending()) todos.set(t.id, { state: 'done' })
  const k = todos.keeping()
  if (k) todos.set(k.id, { state: 'done' })
  todos.forgetFinished()
  todos.turnEnded()
  todos.turnEnded()
}
const line = (t: todos.Todo) => todos.text([t], true).split('\n')[0]!
const BUTTON = '사용자가 정지 단추나 Esc 로 멈춤'
const WHAT = '놀이에서 1000점 넘을 때까지 하기'

// 지금 꼴의 할 일 글. 듣는 담당이 받는 글은 이것과 글자 그대로 같아야 한다(멈춘 사실을 듣는 담당에게 넣지 않음).
const NAMES: Record<string, string> = {
  new: '방금 들어옴', now: '하는 중', later: '차례를 기다림', watch: '끝나기를 기다리는 중',
  keep: '멈출 때까지 계속하는 중', paused: '멈춤', done: '완료', failed: '실패', cancelled: '취소',
}
const baseText = (list: todos.Todo[]) => list.map((t) => `[${t.id}] ${NAMES[t.state]}: ${t.what}${t.until ? ` (마감 ${new Date(t.until).toLocaleTimeString('sv-SE').slice(0, 5)})` : ''}${t.note ? ` (${t.note})` : ''}${t.asked ? `\n    목표를 정한 사용자의 말: ${t.asked}` : ''}${t.orders?.length ? `\n    목표를 이루는 데 필요하다고 본, 도중에 덧붙인 지시: ${t.orders.join(' / ')}` : ''}${t.aim ? `\n    잘한다는 기준(감독이 정함): ${t.aim}` : ''}`).join('\n')

// ---- 선다 ----
part('단추: 목록에 없던 일을 적고 멈춤', () => {
  fresh()
  todos.heard('메일 정리해 줘', false)
  const t = todos.add('메일 정리', 'now')
  todos.pauseAll('사용자가 멈춤', todos.byButton(Date.now()))
  pass(25)
  check('단추: 적은 일에 사실이 섬, "사용자가 멈춤" 글은 겹쳐 보이지 않음', line(t), `[${t.id}] 멈춤(${BUTTON}, 25초 전): 메일 정리`)
  check('단추: 기본 글(듣는 담당)은 지금과 같이 "사용자가 멈춤" 이 붙음', todos.text([t]), `[${t.id}] 멈춤: 메일 정리 (사용자가 멈춤)`)
  check('단추: 기본 글이 지금 꼴과 같음', todos.text([t]), baseText([t]))
  todos.set(t.id, { state: 'paused', note: '첫 폴더까지 함' })
  check('단추: 뒤에 적은 글은 사실과 함께 보임', line(t), `[${t.id}] 멈춤(${BUTTON}, 25초 전): 메일 정리 (첫 폴더까지 함)`)
})
part('단추: 계속하는 일', () => {
  fresh()
  const t = todos.add(WHAT, 'keep', { note: '지난 판 460점', asked: '천점 넘을 때까지 계속해줘.' })
  todos.pauseAll('사용자가 멈춤', todos.byButton(Date.now()))
  pass(3)
  check('단추: 계속하는 일에 사실이 서고 진행 글은 그대로', line(t), `[${t.id}] 멈춤(${BUTTON}, 3초 전): ${WHAT} (지난 판 460점)`)
})
part('단추: 멈추는 사이 다시 열린 일을 다시 멈출 때 같은 때', () => {
  fresh()
  const t = todos.add(WHAT, 'keep')
  const at = Date.now()
  todos.pauseAll('사용자가 멈춤', todos.byButton(at))
  pass(4)
  // 끝나 가던 차례가 일을 다시 연다.
  todos.set(t.id, { state: 'keep' })
  check('다시 열면 사실이 지워짐(적어 둔 글은 지금처럼 남음)', line(t), `[${t.id}] 멈출 때까지 계속하는 중: ${WHAT} (사용자가 멈춤)`)
  pass(2)
  todos.pauseAll('사용자가 멈춤', todos.byButton(at))
  check('다시 멈출 때 처음 멈춘 때를 쓰고 같은 뜻의 글은 겹쳐 보이지 않음', line(t), `[${t.id}] 멈춤(${BUTTON}, 6초 전): ${WHAT}`)
  check('다시 멈춘 뒤 기본 글이 지금 꼴과 같음', todos.text([t]), baseText([t]))
})
part('들린 말 차례에서 todo 로 멈춤', () => {
  fresh()
  const t = todos.add(WHAT, 'keep')
  pass(30)
  todos.heard('빨리멈춰', false)
  pass(14)
  todos.set(t.id, { state: 'paused' })
  pass(11)
  check('들린 말: 조사가 낱말에 따라 바뀌지 않는 꼴', line(t), `[${t.id}] 멈춤(들린 말 "빨리멈춰" 에 따라 비서가 멈춤, 11초 전): ${WHAT}`)
})
part('들린 말 차례에서 todo 로 취소', () => {
  fresh()
  const t = todos.add('보고서 쓰기', 'now')
  todos.heard('그거 하지 마', false)
  todos.set(t.id, { state: 'cancelled' })
  check('취소면 "비서가 취소함"', line(t), `[${t.id}] 취소(들린 말 "그거 하지 마" 에 따라 비서가 취소함, 0초 전): 보고서 쓰기`)
})
part('글 칸에 쓴 말로 멈춤', () => {
  fresh()
  const t = todos.add('보고서 쓰기', 'now')
  todos.heard('잠깐 멈춰', true)
  todos.set(t.id, { state: 'paused' })
  check('글 칸이면 "글 칸에 쓴 말"', line(t), `[${t.id}] 멈춤(글 칸에 쓴 말 "잠깐 멈춰" 에 따라 비서가 멈춤, 0초 전): 보고서 쓰기`)
})
part('앞 차례가 멈추라는 말을 읽지 못하고 끝나 이어진 차례에서 멈춤', () => {
  fresh()
  todos.heard('천점 넘을 때까지 계속해줘.', false)
  const t = todos.add(WHAT, 'keep')
  todos.turnEnded()
  // 앱이 시킨 다음 차례 둘. 두 번째 차례 도중에 들린 말이 넘어오고, 그 차례는 말을 읽기 전에 끝난다.
  todos.turnEnded()
  todos.heard('빨리멈춰', false)
  todos.turnEnded()
  // 이어진 차례가 그 말을 처리한다. 그동안 앱의 다음 차례 글이 넘어와도(앱이 보낸 글은 말로 적지 않음) 그대로다.
  pass(5)
  todos.set(t.id, { state: 'paused' })
  check('이어진 차례에서 멈춰도 그 말로 섬', line(t), `[${t.id}] 멈춤(들린 말 "빨리멈춰" 에 따라 비서가 멈춤, 0초 전): ${WHAT}`)
})
part('알려진 한계: 앞 차례에 사용자 말이 있고 이어진 앱 차례에서 스스로 멈춤', () => {
  fresh()
  const t = todos.add(WHAT, 'keep')
  todos.heard('조금 더 높이 뛰어', false)
  todos.turnEnded()
  todos.set(t.id, { state: 'paused' })
  check('알려진 한계로 그 말로 섬(설계 3.1)', line(t), `[${t.id}] 멈춤(들린 말 "조금 더 높이 뛰어" 에 따라 비서가 멈춤, 0초 전): ${WHAT}`)
})
part('긴 말은 80자까지', () => {
  fresh()
  const t = todos.add('보고서 쓰기', 'now')
  todos.heard('가'.repeat(100), false)
  todos.set(t.id, { state: 'paused' })
  check('들린 말을 80자에서 자름', line(t), `[${t.id}] 멈춤(들린 말 "${'가'.repeat(80)}" 에 따라 비서가 멈춤, 0초 전): 보고서 쓰기`)
})

// ---- 서지 않는다 ----
part('일을 시킨 말만 있고 새 말 없이 멈춤', () => {
  fresh()
  todos.heard('천점 넘을 때까지 계속해줘.', false)
  const t = todos.add(WHAT, 'keep')
  todos.set(t.id, { state: 'paused' })
  check('살아나기 전의 말로는 서지 않음', line(t), `[${t.id}] 멈춤: ${WHAT}`)
})
part('다시 연 뒤 새 말 없이 멈춤', () => {
  fresh()
  const t = todos.add(WHAT, 'paused')
  todos.heard('다시 시작해 줘', false)
  todos.set(t.id, { state: 'keep' })
  todos.set(t.id, { state: 'paused' })
  check('다시 열게 한 말로는 서지 않음', line(t), `[${t.id}] 멈춤: ${WHAT}`)
})
part('사용자 말 없이 끝난 차례를 지난 뒤 멈춤', () => {
  fresh()
  const t = todos.add(WHAT, 'keep')
  todos.heard('조금 더 높이 뛰어', false)
  todos.turnEnded()
  todos.turnEnded()
  todos.set(t.id, { state: 'paused' })
  check('앱 차례를 지나면 말을 버려 서지 않음', line(t), `[${t.id}] 멈춤: ${WHAT}`)
})
part('남은 할 일 알림 차례에서 멈춤, 마지막 사용자 말이 그 일이 살아나기 전', () => {
  fresh()
  todos.heard('메일 정리해 줘', false)
  const t = todos.add('메일 정리', 'now')
  todos.turnEnded()
  todos.set(t.id, { state: 'paused' })
  check('알림 차례에서는 서지 않음', line(t), `[${t.id}] 멈춤: 메일 정리`)
})
part('앱이 시킨 차례에서 스스로 멈춤', () => {
  fresh()
  todos.heard('천점 넘을 때까지 계속해줘.', false)
  const t = todos.add(WHAT, 'keep')
  todos.turnEnded()
  todos.turnEnded()
  todos.set(t.id, { state: 'paused' })
  check('스스로 멈춤에는 서지 않음', line(t), `[${t.id}] 멈춤: ${WHAT}`)
})
part('완료와 실패', () => {
  fresh()
  const a = todos.add('메일 정리', 'now')
  const b = todos.add('보고서 쓰기', 'now')
  todos.heard('됐어', false)
  todos.set(a.id, { state: 'done' })
  todos.set(b.id, { state: 'failed', note: '파일이 없음' })
  check('완료에는 서지 않음', line(a), `[${a.id}] 완료: 메일 정리`)
  check('실패에는 서지 않음', line(b), `[${b.id}] 실패: 보고서 쓰기 (파일이 없음)`)
})
part('오류로 멈춤', () => {
  fresh()
  const t = todos.add(WHAT, 'keep')
  todos.heard('빨리멈춰', false)
  todos.pauseAll('Claude 오류로 멈춤')
  check('사용자가 멈춘 것이 아니면 서지 않고 적어 둔 글이 붙음', line(t), `[${t.id}] 멈춤: ${WHAT} (Claude 오류로 멈춤)`)
})
part('처음부터 멈춤으로 적은 일', () => {
  fresh()
  todos.heard('그건 나중에 해', false)
  const t = todos.add('보고서 쓰기', 'paused')
  todos.set(t.id, { state: 'paused', note: '나중에' })
  check('살아 있던 일이 멈춘 것이 아니면 서지 않음', line(t), `[${t.id}] 멈춤: 보고서 쓰기 (나중에)`)
})

// ---- 지운다 ----
part('keep 에 번호로 다시 엶, todo 로 now·later', () => {
  fresh()
  const t = todos.add(WHAT, 'keep')
  todos.heard('빨리멈춰', false)
  todos.set(t.id, { state: 'paused' })
  todos.heard('다시 시작해 줘', false)
  todos.set(t.id, { state: 'keep' })
  check('keep 으로 다시 열면 지움', line(t), `[${t.id}] 멈출 때까지 계속하는 중: ${WHAT}`)
  const u = todos.add('메일 정리', 'now')
  todos.heard('멈춰', false)
  todos.set(u.id, { state: 'paused' })
  todos.set(u.id, { state: 'later' })
  check('later 로 바꾸면 지움', line(u), `[${u.id}] 차례를 기다림: 메일 정리`)
  todos.set(u.id, { state: 'paused' })
  check('그 뒤 새 말 없이 다시 멈추면 서지 않음', line(u), `[${u.id}] 멈춤: 메일 정리`)
})

// ---- 글 ----
part('지난 시간의 꼴', () => {
  fresh()
  const t = todos.add(WHAT, 'keep')
  todos.pauseAll('사용자가 멈춤', todos.byButton(Date.now()))
  const ago = () => line(t).match(/, (.+) 전\)/)?.[1]
  pass(89)
  check('90초 아래면 초', ago(), '89초')
  pass(1)
  check('90초면 분', ago(), '2분')
  pass(600 - 90)
  check('10분', ago(), '10분')
  pass(90 * 60 - 600)
  check('90분이면 시간', ago(), '2시간')
})
part('멈춘 사실이 없으면 글이 지금과 같음, 있어도 기본 글은 지금과 같음', () => {
  fresh()
  const a = todos.add(WHAT, 'keep', { note: '지난 판 460점', asked: '천점 넘을 때까지 계속해줘.', aim: '점수가 오른다', orders: ['더 일찍 뛰어'], until: now + 600_000 })
  const b = todos.add('메일 정리', 'later')
  check('사실이 없으면 넣는 글도 지금 꼴과 같음', todos.text([a, b], true), baseText([a, b]))
  todos.heard('빨리멈춰', false)
  todos.set(a.id, { state: 'paused' })
  todos.pauseAll('사용자가 멈춤', todos.byButton(Date.now()))
  check('사실이 섬(넣는 글)', todos.text([a, b], true).includes('에 따라 비서가 멈춤') && todos.text([a, b], true).includes(BUTTON), true)
  check('기본 글(듣는 담당이 받는 글)은 사실이 있어도 지금 꼴과 같음', todos.text([a, b]), baseText([a, b]))
})

// ---- 갈래와 덧붙임 ----
part('듣는 담당의 답에 따른 갈래', () => {
  check('받아들임이면 heeded', gateAfter(true), 'heeded')
  check('가리지 못함(모름, 시간 초과, 오류)이면 unsure', gateAfter(null), 'unsure')
})
part('비서에게 가는 덧붙임', () => {
  const UNSURE_NOTE = '\n(마이크로 들린 말이다. 듣는 담당이 당신에게 한 말인지 가리지 못했다.)'
  const DURING = `\n(당신에게 한 말이 아니면 ${IGNORE}, 당신에게 한 말이면 ${HEED} 이라고 먼저 한 번 쓴다. 그러고 나서 하던 일을 잇거나 그 말대로 한다.)`
  const HEEDED = '\n(듣는 담당이 당신에게 한 말로 가렸다.)'
  check('가리지 못함, 쉬는 중', asideFor('unsure', false, false, false), UNSURE_NOTE)
  check('가리지 못함, 하던 일 도중이면 두 덧붙임이 모두', asideFor('unsure', true, false, false), UNSURE_NOTE + DURING)
  check('받아들임은 지금과 같음', asideFor('heeded', true, false, false), HEEDED)
  check('거치지 않음(none), 하던 일 도중은 지금과 같음', asideFor('none', true, false, false), DURING)
  check('거치지 않음(none), 쉬는 중은 없음', asideFor('none', false, false, false), '')
  check('듣는 담당이 꺼져 ask 로 온 말은 none 과 같음', asideFor('ask', true, false, false), DURING)
  check('멈춤 낱말로 멈춘 말에는 도중 덧붙임 없음', asideFor('none', true, false, true), '')
  check('앱이 보낸 글에는 없음', asideFor('none', true, true, false), '')
})

// ---- 지침 한 항목 ----
part('지침 한 항목(시제품 FG2 글과 글자 그대로)', () => {
  const RULE = `\n- [할 일 목록]에 멈춘 때가 적힌 일은 사용자가 그 일을 다시 하라고 분명히 말했을 때만 다시 연다. 그 일과 이어 읽을 수 있을 뿐인 말(그 일의 내용을 두고 하는 혼잣말이나 해설, 짧은 맞장구)은 다시 하라는 말이 아니다. 듣는 담당이 당신에게 한 말로 가렸어도 마찬가지다. 그런 말과 뜻이 통하지 않는 말에는 정확히 ${IGNORE} 만 답한다. 일을 멈출 때와 멈춘 뒤에는 멈춘 그 일을 다시 할지 묻지 않는다. 무엇을 어디까지 멈출지 모르겠을 때 묻는 것은 그대로다. 다른 일을 시키는 말은 이 줄과 상관없이 평소대로 받는다.\n`
  const ANCHOR = '지금 하지 말라는 일은 paused 로 적는다.'
  check('"계속해" 줄 바로 뒤에 한 번', SYSTEM_PROMPT.split(ANCHOR + RULE).length - 1, 1)
})

console.log(`점검 ${checked}개 가운데 실패 ${failed}개`)
process.exit(failed ? 1 : 0)
