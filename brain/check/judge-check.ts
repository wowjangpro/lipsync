// 점검: 승인을 기다리는 중에 들린 말의 판정을 합치는 규칙과 감독의 답 읽기를 정해진 값으로 견준다.
// 감독과 듣는 담당의 답을 꾸며 넣으므로 모델도 화면도 쓰지 않는다. 하나라도 어긋나면 종료 값이 1 이다.
import { makeJudge, verdictOf, type Judged, type Said } from '../src/approve.ts'

let checked = 0
let failed = 0
function check(name: string, got: unknown, want: unknown) {
  checked++
  const [g, w] = [JSON.stringify(got), JSON.stringify(want)]
  if (g !== w) failed++
  console.log(`${g === w ? '통과' : '실패'} | ${name} | 기대 ${w} | 나온 것 ${g}`)
}
const word = (ok: boolean | null) => (ok === null ? '모름' : ok ? '승인' : '거절')
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms))

/** 꾸민 답 하나. after 밀리초 뒤에 온다. fails 면 답 대신 오류가 난다. */
interface Fake<T> { says: T; after: number; fails?: boolean }
/** 들린 말 하나와 그 말에 꾸며 넣을 두 답. ear 를 비우면 그 말에는 듣는 담당이 끝내 답하지 않는다. */
interface Line extends Said { at?: number; sup: Fake<boolean | null>; ear?: Fake<boolean | null> }

/** 듣는 담당을 기다리는 한도. 꾸민 답의 시각은 이 값의 앞뒤로 넉넉히 떼어 둔다. */
const WAIT = 120

/** 말들을 적힌 때에 넣고, 나온 판정을 나온 순서대로 돌려준다. listener 가 거짓이면 듣는 담당 없이 돈다. */
async function run(lines: Line[], listener = true) {
  const out: (Judged & { ms: number })[] = []
  const dropped: string[] = []
  const logs: string[] = []
  const began = Date.now()
  const judge = makeJudge<Line>({
    supervisor: (m) => {
      let drop = () => {}
      const verdict = new Promise<boolean | null>((resolve, reject) => {
        const timer = setTimeout(() => (m.sup.fails ? reject(new Error('꾸민 오류')) : resolve(m.sup.says)), m.sup.after)
        // 실제 감독처럼, 버리면 답을 기다리지 않고 모름으로 끝난다.
        drop = () => {
          dropped.push(m.text)
          clearTimeout(timer)
          resolve(null)
        }
      })
      return { verdict, drop: () => drop() }
    },
    ...(listener && {
      listener: (m: Line) => new Promise<boolean | null>((resolve, reject) => {
        const ear = m.ear
        if (ear) setTimeout(() => (ear.fails ? reject(new Error('꾸민 오류')) : resolve(ear.says)), ear.after)
      }),
    }),
    listenerMs: WAIT,
    emit: (j) => out.push({ ...j, ms: Date.now() - began }),
    log: (l) => logs.push(l),
  })
  for (const l of lines) setTimeout(() => judge(l), l.at ?? 0)
  await sleep(Math.max(...lines.map((l) => (l.at ?? 0) + Math.max(l.sup.after, l.ear?.after ?? 0))) + WAIT + 150)
  return { out, dropped, logs, said: out.map((j) => `${j.text}=${word(j.ok)}`).join(' ') }
}

const what = '꾸민 물음'
const line = (text: string, sup: Fake<boolean | null>, ear?: Fake<boolean | null>, more: Partial<Line> = {}): Line => ({ text, what, qid: 1, sup, ...(ear && { ear }), ...more })

console.log('== 감독의 답 읽기')
for (const [text, want] of [
  ['승인', true], ['  승인\n지우라고 분명히 말했다.', true], ['거절', false], ['거절\n하지 말라고 했다.', false],
  ['모름', null], ['', null], ['모름\n승인으로 보기 어렵다.', null], ['모름. 거절로 볼 수도 없다.', null],
  ['이 말은 승인이 아니다.', null], ['옆 사람의 말로 보인다. 승인', null], ['거절은 아니지만 승인도 아니다.', false],
] as [string, boolean | null][]) check(`답 "${text.replace(/\n/g, ' / ')}"`, word(verdictOf(text)), word(want))

console.log('== 한 마디: 감독과 듣는 담당의 답을 합침')
for (const [name, sup, ear, want] of [
  ['감독 승인, 듣는 담당 받아들임', true, true, '승인'],
  ['감독 승인, 듣는 담당 가리지 못함', true, null, '승인'],
  ['감독 승인, 듣는 담당 무시', true, false, '모름'],
  ['감독 거절, 듣는 담당 받아들임', false, true, '거절'],
  ['감독 거절, 듣는 담당 가리지 못함', false, null, '거절'],
  ['감독 거절, 듣는 담당 무시', false, false, '모름'],
  ['감독 모름, 듣는 담당 받아들임', null, true, '모름'],
  ['감독 모름, 듣는 담당 가리지 못함', null, null, '모름'],
  ['감독 모름, 듣는 담당 무시', null, false, '모름'],
] as [string, boolean | null, boolean | null, string][]) {
  // 듣는 담당이 먼저 답할 때와 감독이 먼저 답할 때 모두 같은 판정이어야 한다.
  const first = await run([line('말', { says: sup, after: 60 }, { says: ear, after: 10 })])
  check(`${name} (듣는 담당이 먼저)`, first.said, `말=${want}`)
  const later = await run([line('말', { says: sup, after: 10 }, { says: ear, after: 60 })])
  check(`${name} (감독이 먼저)`, later.said, `말=${want}`)
}
{
  // 듣는 담당은 승인을 만들지 못한다. 받아들임이 먼저 와도 감독의 답이 올 때까지 판정이 나가지 않는다.
  const r = await run([line('말', { says: null, after: 200 }, { says: true, after: 10 })])
  check('듣는 담당이 먼저 받아들였고 감독은 한참 뒤 모름', r.said, '말=모름')
  check('그 판정은 감독의 답 뒤에 나감', r.out[0]!.ms >= 190, true)
  const y = await run([line('말', { says: true, after: 200 }, { says: true, after: 10 })])
  check('듣는 담당이 먼저 받아들였고 감독은 한참 뒤 승인: 감독의 답 뒤에 나감', [y.said, y.out[0]!.ms >= 190], ['말=승인', true])
}
{
  const r = await run([line('말', { says: true, after: 300 }, { says: false, after: 10 })])
  check('듣는 담당이 먼저 무시: 감독을 기다리지 않고 모름', [r.said, r.out[0]!.ms < 150], ['말=모름', true])
  check('듣는 담당이 먼저 무시: 감독에게 묻던 것을 버림', r.dropped, ['말'])
  check('듣는 담당이 먼저 무시: 까닭이 기록에 남음', r.logs.some((l) => l.includes('듣는 담당이 무시함')), true)
}
{
  // 감독의 답이 온 뒤 듣는 담당을 기다리는 것은 한도까지만이다.
  const within = await run([line('말', { says: true, after: 10 }, { says: false, after: 10 + WAIT - 70 })])
  check('감독 승인 뒤 한도 안에 온 무시', within.said, '말=모름')
  const late = await run([line('말', { says: true, after: 10 }, { says: false, after: 10 + WAIT + 150 })])
  check('감독 승인 뒤 한도를 넘겨 온 무시는 쓰지 않음', late.said, '말=승인')
  check('그 승인은 한도가 지나자 나감(듣는 담당을 끝까지 기다리지 않음)', late.out[0]!.ms < 10 + WAIT + 100, true)
  check('한도를 넘겨 온 무시는 감독의 답을 버리지 않음', late.dropped, [])
  check('판정은 한 번만 나감', late.out.length, 1)
  const never = await run([line('말', { says: true, after: 10 })])
  check('듣는 담당이 끝내 답하지 않음', never.said, '말=승인')
  const rejectLate = await run([line('말', { says: false, after: 10 }, { says: false, after: 10 + WAIT + 150 })])
  check('감독 거절 뒤 한도를 넘겨 온 무시는 쓰지 않음', rejectLate.said, '말=거절')
}
{
  const supFails = await run([line('말', { says: true, after: 10, fails: true }, { says: true, after: 10 })])
  check('감독에게 묻다 오류', supFails.said, '말=모름')
  const earFails = await run([line('말', { says: true, after: 10 }, { says: true, after: 20, fails: true })])
  check('듣는 담당에게 묻다 오류', earFails.said, '말=승인')
  const off = await run([line('가', { says: true, after: 10 }), line('나', { says: false, after: 10 }, undefined, { at: 30 }), line('다', { says: null, after: 10 }, undefined, { at: 60 })], false)
  check('듣는 담당을 두지 않음: 감독의 답 그대로', off.said, '가=승인 나=거절 다=모름')
  check('듣는 담당을 두지 않음: 기다리지 않음', off.out[0]!.ms < 80, true)
}

console.log('== 같은 물음에서 들린 순서')
const yes = { says: true, after: 10 }
{
  const r = await run([line('앞', { says: null, after: 200 }, yes), line('뒤', { says: true, after: 10 }, yes, { at: 20 })])
  check('뒤 말의 승인은 앞 말의 판정 뒤에 나감(앞 말은 모름)', r.said, '앞=모름 뒤=승인')
  check('기다린 것이 기록에 남음', r.logs.some((l) => l.includes('앞 말의 판정을 기다린 시간')), true)
}
{
  const r = await run([line('앞', { says: false, after: 200 }, yes), line('뒤', { says: true, after: 10 }, yes, { at: 20 })])
  check('앞 말이 거절로 끝나면 뒤 말의 승인은 모름', r.said, '앞=거절 뒤=모름')
  check('까닭이 기록에 남음', r.logs.some((l) => l.includes('앞 말이 거절됨')), true)
}
{
  const r = await run([line('앞', { says: true, after: 200 }, yes), line('뒤', { says: true, after: 10 }, yes, { at: 20 })])
  check('앞 말도 승인', r.said, '앞=승인 뒤=승인')
}
{
  const r = await run([line('앞', { says: false, after: 10 }, yes), line('뒤', { says: true, after: 10 }, yes, { at: 100 })])
  check('앞 말의 거절이 이미 나간 뒤에 들린 말의 승인도 모름', r.said, '앞=거절 뒤=모름')
}
{
  const r = await run([line('앞', { says: null, after: 200 }, yes), line('뒤', { says: false, after: 10 }, yes, { at: 20 })])
  check('뒤 말의 거절은 기다리지 않고 나감', r.said, '뒤=거절 앞=모름')
  const u = await run([line('앞', { says: true, after: 200 }, yes), line('뒤', { says: null, after: 10 }, yes, { at: 20 })])
  check('뒤 말의 모름은 기다리지 않고 나감', u.said, '뒤=모름 앞=승인')
}
{
  const r = await run([
    line('하나', { says: null, after: 150 }, yes), line('둘', { says: false, after: 250 }, yes, { at: 10 }),
    line('셋', { says: true, after: 10 }, yes, { at: 20 }), line('넷', { says: true, after: 10 }, yes, { at: 30 }),
  ])
  check('먼저 들린 말 가운데 하나라도 거절이면 그 뒤 말들의 승인은 모두 모름', r.said, '하나=모름 둘=거절 셋=모름 넷=모름')
}
{
  // 듣는 담당이 무시한 앞 말은 곧 모름으로 끝나므로 뒤 말을 오래 붙잡지 않는다.
  const r = await run([line('앞', { says: false, after: 400 }, { says: false, after: 20 }), line('뒤', { says: true, after: 10 }, yes, { at: 30 })])
  check('듣는 담당이 무시한 앞 말은 거절로 세지 않음', [r.said, r.out[1]!.ms < 200], ['앞=모름 뒤=승인', true])
}
{
  const r = await run([line('앞', { says: false, after: 200 }, yes, { qid: 1 }), line('뒤', { says: true, after: 10 }, yes, { qid: 2, at: 20 })])
  check('다른 물음의 말은 기다리지 않음', r.said, '뒤=승인 앞=거절')
  const n = await run([line('앞', { says: false, after: 200 }, yes, { qid: undefined }), line('뒤', { says: true, after: 10 }, yes, { qid: undefined, at: 20 })])
  check('물음 번호가 없는 말은 묶지 않음', n.said, '뒤=승인 앞=거절')
}

console.log('== 번호와 횟수')
{
  const r = await run([
    line('가', { says: true, after: 10 }, yes, { qid: 7, uid: 41 }), line('나', { says: null, after: 30 }, yes, { qid: 7, uid: 42, at: 5 }),
    line('다', { says: false, after: 50 }, yes, { qid: 8, uid: 43, at: 10 }), line('라', { says: true, after: 70 }, yes, { qid: undefined, at: 15 }),
  ])
  check('번호를 받은 그대로 돌려줌', r.out.map((j) => [j.text, j.ok, j.qid ?? null, j.uid ?? null]), [['가', true, 7, 41], ['나', null, 7, 42], ['다', false, 8, 43], ['라', true, null, null]])
  check('번호가 없으면 칸을 만들지 않음', 'qid' in r.out[3]! || 'uid' in r.out[3]!, false)
}
{
  const lines = [true, false, null].flatMap((sup, i) => [true, false, null].map((ear, k) => line(`말${i}${k}`, { says: sup, after: 10 + 37 * i }, { says: ear, after: 15 + 53 * k }, { uid: i * 3 + k, at: 7 * (i * 3 + k) })))
  const r = await run(lines)
  check('말마다 판정이 정확히 한 번', [...r.out.map((j) => j.uid)].sort(), lines.map((l) => l.uid).sort())
}

console.log(`점검 ${checked}개 가운데 실패 ${failed}개`)
process.exit(failed ? 1 : 0)
