// 점검: 두뇌(main.ts)의 이음. stop-check 가 보지 못하는 main.ts·tools.ts·work.ts·wire.ts·schedule.ts 의 이음을 본다.
// 멈춘 사실과 들린 말의 갈래가 각 역할에 가는지, 정지 뒤 조작을 앱에 넘기지 않는 그물이 서고 풀리는지, 정지 전에 시각이 된 일정을 묶었다 다시 알리는지.
// 두뇌를 통째로 띄우되 SDK 의 query 를 꾸민 것(check/fake-sdk)으로 바꿔 모델을 부르지 않고 claude 프로세스도 띄우지 않는다.
// 앱인 척 표준 입력으로 말과 정지를 넣고, 각 역할이 받은 글, 도구가 돌려준 글, 앱으로 나간 조작 요청을 견준다. 하나라도 어긋나면 종료 값이 1 이다.
import { spawn, type ChildProcess } from 'node:child_process'
import { mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { createInterface } from 'node:readline'

let checked = 0
let failed = 0
function check(name: string, ok: boolean, detail = '') {
  checked++
  if (!ok) failed++
  console.log(`${ok ? '통과' : '실패'} | ${name}${ok || !detail ? '' : ` | ${detail.slice(0, 300)}`}`)
}

const BRAIN = join(import.meta.dirname, '..')
const REGISTER = join(import.meta.dirname, 'fake-sdk', 'register.mjs')
const dir = mkdtempSync(join(tmpdir(), 'lipsync-wire-check-'))
let alive: ChildProcess | null = null
// 도중에 끝나도 두뇌를 끄고 시험 폴더를 지운다.
process.on('exit', () => {
  alive?.kill('SIGKILL')
  rmSync(dir, { recursive: true, force: true })
})

const BUTTON = '멈춤(사용자가 정지 단추나 Esc 로 멈춤,'
const UNSURE = '(마이크로 들린 말이다. 듣는 담당이 당신에게 한 말인지 가리지 못했다.)'
const HEEDED = '(듣는 담당이 당신에게 한 말로 가렸다.)'
const BLOCKED = '사용자가 정지 단추나 멈추라는 말로 멈춘 뒤라 이 조작은 하지 않았다'
const ACT = '{"steps":[{"action":"key","key":"space"}],"risky":""}'
const CUT = '시험으로 꾸민 끊긴 차례의 글'
const PLAIN = '알겠어요. 더 할 것이 있을까요?'
const FIXED = '시험으로 바로잡은 답'
const UNSEEN = '결과를 따로 확인하지는 못했습니다'
const PRESS = '{"rules":[{"region":{"x":0,"y":0,"width":10,"height":10},"key":"space"}]}'
const LOOK = '{"rules":[{"region":{"x":0,"y":0,"width":10,"height":10}}]}'
const RETURNED = '아직 돌리지 않았다'
const screen = { text: '이 모니터의 앞쪽 앱: 메모 / 창: 새로운 메모\n[1] 글 칸 (400,300) 빈 메모' }
interface Tap { role: string; text?: string; tool?: string; open?: boolean; partial?: boolean; init?: boolean; interrupt?: boolean; judged?: boolean; late?: boolean }
interface Out { t: string; [k: string]: unknown }

/** 꾸민 SDK 로 두뇌 하나를 띄운다. 판마다 새로 띄워 앞 판의 할 일이 남지 않게 한다. home 을 주면 그 폴더(일정 파일 포함)를 그대로 쓴다. */
async function brain(name: string, opts: { home?: string; schedule?: object[]; env?: Record<string, string> } = {}) {
  const home = opts.home ?? mkdtempSync(join(dir, `${name}-`))
  const tap = join(home, `tap-${Date.now()}.jsonl`)
  const guides = join(home, 'guides')
  if (opts.schedule) {
    mkdirSync(guides, { recursive: true })
    writeFileSync(join(guides, 'schedule.json'), JSON.stringify(opts.schedule))
  }
  const env: Record<string, string | undefined> = { ...process.env, ...opts.env, WIRE_TAP: tap, LIPSYNC_GUIDES: guides, LIPSYNC_HISTORY: join(home, 'history') }
  for (const k of Object.keys(env)) if (k === 'CLAUDECODE' || k.startsWith('CLAUDE_CODE_')) delete env[k]
  const p = spawn(process.execPath, ['--import', REGISTER, join(BRAIN, 'src', 'main.ts')], { cwd: BRAIN, env, stdio: ['pipe', 'pipe', 'pipe'] })
  alive = p
  const out: Out[] = []
  let wake = () => {}
  createInterface({ input: p.stdout! }).on('line', (l) => {
    let m
    try { m = JSON.parse(l) } catch { return }
    // 앱에 조작을 맡기면 꾸민 결과를 곧바로 돌려준다(감독이 화면을 볼 때 등).
    // 조작 인자에 "slow" 가 있으면 0.6초 뒤에 돌려준다(앱이 조작하는 동안 정지가 오는 틈).
    if (m.t === 'call') {
      const reply = () => p.stdin!.write(JSON.stringify({ t: 'result', id: m.id, text: '1. 완료\n\n[현재 화면]\n' + screen.text }) + '\n')
      if (JSON.stringify(m.args ?? '').includes('slow')) setTimeout(reply, 600)
      else reply()
    }
    out.push(m)
    wake()
  })
  const errors: string[] = []
  createInterface({ input: p.stderr! }).on('line', (l) => errors.push(l))
  const taps = (): Tap[] => {
    try { return readFileSync(tap, 'utf8').trim().split('\n').filter(Boolean).map((l) => JSON.parse(l)) } catch { return [] }
  }
  /** 조건이 설 때까지 기다린다. 넘으면 실패로 끝낸다. */
  async function until(what: string, ok: () => boolean, ms = 5000) {
    const end = Date.now() + ms
    while (!ok()) {
      if (Date.now() > end) throw new Error(`${name}: ${what} 를 ${ms / 1000}초 안에 보지 못함. 두뇌 표준 오류 끝: ${errors.slice(-3).join(' / ')}`)
      await new Promise<void>((r) => { wake = r; setTimeout(r, 50) })
    }
  }
  const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms))
  const count = (t: string) => out.filter((m) => m.t === t).length
  // 비서가 받은 글(본문)만. 도구가 돌려준 글은 따로 적혀 있다.
  const bodies = () => taps().filter((t) => t.role === 'assistant' && t.text && !t.tool)
  let uid = 0
  const write = (m: object) => p.stdin!.write(JSON.stringify(m) + '\n')
  /**
   * 말 하나를 넣는다. 기본은 비서가 받고 그 차례가 끝날 때까지 기다린다.
   * hold: 비서가 받기까지만. ignored: 듣는 담당이 무시하기까지. dropped: 비서에게 가지 않고 두뇌가 쉬게 되기까지(0.5초 더 기다려 비서가 받지 않았는지 봄).
   */
  async function say(text: string, how: { spoken?: boolean; fromApp?: boolean; halted?: boolean; hold?: boolean; ignored?: boolean; dropped?: boolean; image?: boolean; extra?: Record<string, unknown> } = {}) {
    const before = { bodies: bodies().length, idles: count('idle') }
    const id = how.spoken ? ++uid : undefined
    write({ t: 'user', text, screen: how.image ? { ...screen, image: 'AAAA' } : screen, fromApp: how.fromApp === true, ...(how.halted && { halted: true }), ...(id !== undefined && { spoken: true, uid: id }), ...how.extra })
    if (how.ignored) {
      // 무시함 뒤에 두뇌가 쉬는 것까지 기다린다. 늦게 온 쉼이 다음 말의 차례 끝으로 세어지지 않게.
      await until(`듣는 담당이 "${text.slice(0, 20)}" 를 무시함`, () => out.some((m) => m.t === 'heard' && m.uid === id && m.heeded === false) && count('idle') > before.idles)
      return ''
    }
    if (how.dropped) {
      await until(`"${text.slice(0, 20)}" 뒤 두뇌가 쉼`, () => count('idle') > before.idles)
      await sleep(500)
      return bodies().length > before.bodies ? bodies().at(-1)!.text! : ''
    }
    await until(`비서가 "${text.slice(0, 20)}" 를 받음`, () => bodies().length > before.bodies)
    if (!how.hold) await until(`"${text.slice(0, 20)}" 의 차례가 끝남`, () => count('idle') > before.idles)
    return bodies().at(-1)!.text!
  }
  async function interrupt(wait = true) {
    const before = count('idle')
    write({ t: 'interrupt' })
    if (wait) await until('멈춘 차례가 끝남', () => count('idle') > before)
  }
  await until('준비', () => out.some((m) => m.t === 'ready'))
  return {
    home, say, interrupt, taps, until, sleep, write, errors,
    out: () => out,
    calls: (tool: string) => out.filter((m) => m.t === 'call' && m.name === tool).length,
    dues: (id: number) => out.filter((m) => m.t === 'due' && m.id === id).map((m) => String(m.text)),
    toolTexts: (tool: string) => taps().filter((t) => t.tool === tool).map((t) => t.text ?? ''),
    toolText: (tool: string) => taps().filter((t) => t.tool === tool).at(-1)?.text ?? '',
    roleTexts: (role: string) => taps().filter((t) => t.role === role && t.text && !t.tool).map((t) => t.text!),
    interrupts: () => taps().filter((t) => t.role === 'assistant' && t.interrupt).length,
    says: (part: string) => out.filter((m) => m.t === 'say' && String(m.text).includes(part)).length,
    inits: () => taps().filter((t) => t.role === 'assistant' && t.init).length,
    judged: () => taps().filter((t) => t.role === 'assistant' && t.judged).length,
    /** 앱으로 나간 활동(doing)의 종류를 나간 차례대로. 빈 글은 "보일 활동 없음". */
    doings: () => out.filter((m) => m.t === 'doing').map((m) => String(m.what ?? '')),
    /** 지금 맨 앞: 마지막으로 나간 활동. 하나도 안 나갔으면 빈 글. */
    doing: () => String(out.findLast((m) => m.t === 'doing')?.what ?? ''),
    /** 나간 줄 i 번째의 바로 앞까지에서 마지막으로 나간 활동. 그 앞에 하나도 없으면 '(없음)'. */
    doingBefore: (i: number) => String(out.slice(0, Math.max(i, 0)).findLast((m) => m.t === 'doing')?.what ?? '(없음)'),
    bodies: () => bodies().length,
    schedule: (): { id: number }[] => { try { return JSON.parse(readFileSync(join(guides, 'schedule.json'), 'utf8')) } catch { return [] } },
    stop() { p.kill('SIGKILL'); alive = null },
  }
}

/** 한 판. 던지면 실패 하나로 센다. */
async function part(name: string, run: () => Promise<void>) {
  try {
    await run()
  } catch (e) {
    checked++
    failed++
    console.log(`실패 | ${name} | 던짐: ${e instanceof Error ? e.message : String(e)}`)
  } finally {
    alive?.kill('SIGKILL')
    alive = null
  }
}

const began = Date.now()

// ---- 멈춘 사실과 들린 말의 갈래 ----

await part('단추로 멈춘 뒤 마이크로 들린 옆 소리', async () => {
  const b = await brain('단추')
  await b.say('메일 정리해 줘 ⟦대기⟧', { hold: true })
  await b.interrupt()
  const body = await b.say('빨리 잡아.', { spoken: true })
  check('비서 본문의 할 일 목록에 단추로 멈춘 사실이 있음(main.ts 본문, interrupt 의 단추 사실)', body.includes(BUTTON), body)
  check('듣는 담당이 가리지 못한 말에 그 덧붙임이 있음(다시 부를 때의 갈래)', body.includes(UNSURE))
  const heard = b.roleTexts('listener').filter((t) => t.includes('[들린 말]'))
  check('듣는 담당이 그 말을 받았음', heard.some((t) => t.includes('빨리 잡아.')))
  check('듣는 담당이 받은 할 일 목록에는 멈춘 사실이 없음(지금 꼴 그대로)', heard.length > 0 && heard.every((t) => !t.includes('멈춤(') && t.includes('멈춤:')), heard.at(-1))
  // 계속하는 일을 새로 시작하면 감독이 기준을 정하며 사실 묶음(work.ts facts)을 받는다.
  await b.say('새 일 시작 ⟦keep {"what":"시험으로 꾸민 새 일 하기"}⟧')
  const aim = b.roleTexts('advisor').filter((t) => t.includes('[기준]'))
  check('감독이 받은 사실 묶음에 단추로 멈춘 사실이 있음(work.ts facts)', aim.some((t) => t.includes(BUTTON)), aim.at(-1))
})

await part('듣는 담당이 받아들인 말', async () => {
  const b = await brain('들음')
  const body = await b.say('⟦들음⟧ 메모 하나 열어 줘', { spoken: true })
  check('듣는 담당이 받아들인 말에는 받아들였다는 덧붙임만 있음(받아들임의 갈래)', body.includes(HEEDED) && !body.includes(UNSURE), body.split('[현재 화면]')[0]!.slice(-200))
})

await part('들린 말과 글 칸 말에 따라 비서가 todo 로 멈춤', async () => {
  const b = await brain('들린말')
  await b.say('보고서 써 줘 ⟦todo {"items":[{"what":"보고서","state":"now"}]}⟧')
  await b.say('그거 멈춰 ⟦todo {"items":[{"id":1,"state":"paused"}]}⟧', { spoken: true })
  const spoken = b.toolText('todo')
  check('todo 도구가 돌려준 글에 들린 말에 따라 멈춘 사실이 있음(tools.ts, 받은 말 기억, 마이크 말 표시)', spoken.includes('멈춤(들린 말 "그거 멈춰'), spoken)
  await b.say('표 만들어 ⟦todo {"items":[{"what":"표","state":"now"}]}⟧')
  await b.say('표는 잠깐 멈춰 ⟦todo {"items":[{"id":2,"state":"paused"}]}⟧')
  const typed = b.toolText('todo')
  check('todo 도구가 돌려준 글에 글 칸 말에 따라 멈춘 사실이 있음(글 칸 표시)', typed.includes('멈춤(글 칸에 쓴 말 "표는 잠깐 멈춰'), typed)
  const body = await b.say('지금 뭐 해?')
  check('그다음 비서 본문의 목록에도 두 사실이 있음', body.includes('멈춤(들린 말 "그거 멈춰') && body.includes('멈춤(글 칸에 쓴 말 "표는 잠깐 멈춰'))
})

await part('사용자 말 없이 끝난 앱 차례를 지난 뒤의 멈춤', async () => {
  const b = await brain('앱차례')
  await b.say('작업 시작 ⟦todo {"items":[{"what":"작업","state":"now"}]}⟧')
  await b.say('조금 더 해')
  await b.say('[앱 알림] 시험으로 꾸민 앱 차례 하나', { fromApp: true })
  await b.say('[앱 알림] 시험으로 꾸민 앱 차례 둘 ⟦todo {"items":[{"id":1,"state":"paused"}]}⟧', { fromApp: true })
  const text = b.toolText('todo')
  // 두뇌가 스스로 멈춤으로 적은 것이 아니라(적어 둔 글이 없음) 이 todo 가 살아 있던 일을 멈춘 것이어야 이 판이 뜻이 있다.
  check('앱 차례를 지나 버려진 말로는 사실이 서지 않음(차례가 끝날 때 말을 버림)', text.split('\n')[0] === '[1] 멈춤: 작업', text)
})

await part('쉬는 중 멈춤 낱말로 todo 멈춤', async () => {
  const b = await brain('쉬는멈춤')
  await b.say('보고서 써 줘 ⟦todo {"items":[{"what":"보고서","state":"now"}]}⟧')
  const body = await b.say('그만해 ⟦todo {"items":[{"id":1,"state":"paused"}]}⟧', { halted: true })
  check('쉬는 중 멈춤 낱말은 멈춤 대기 없이 바로 비서에게 감(halting 은 도는 차례가 있을 때만)', body.includes('[사용자가 말해서 앱이 조작을 멈췄다]\n그만해'))
  check('쉬는 중 멈춤 낱말에도 끊기를 부름', b.interrupts() >= 1)
  const text = b.toolText('todo')
  check('멈춤 낱말은 들린 말로 적힘(멈춤 낱말의 글 칸 표시)', text.includes('멈춤(들린 말 "그만해'), text)
})

await part('멈추는 사이 다시 열린 일을 다시 멈춤', async () => {
  const b = await brain('다시멈춤')
  await b.say('작업 시작 ⟦todo {"items":[{"what":"작업","state":"now"}]}⟧')
  await b.say('계속 ⟦대기 todo {"items":[{"id":1,"state":"now"}]}⟧', { hold: true })
  // 멈춘 뒤 끊기는 중인 차례가 그 일을 다시 연다. 두뇌는 차례 끝(afterTurn)에서 다시 멈추며 단추로 멈춘 사실을 다시 붙여야 한다.
  await b.interrupt()
  const body = await b.say('지금 뭐 해?')
  check('다시 멈춘 일에도 단추로 멈춘 사실이 있음(afterTurn 의 단추 사실)', body.includes(BUTTON), body)
})

// ---- 정지 뒤 조작을 넘기지 않는 그물 ----

await part('창: 결과 뒤 스스로 도는 차례에서 정지 단추', async () => {
  const b = await brain('창')
  await b.say(`첫 일 ⟦창 act ${ACT}⟧`)
  await b.until('스스로 시작한 차례', () => b.inits() >= 2)
  await b.interrupt(false)
  await b.until('그 차례의 act', () => b.toolTexts('act').length >= 1)
  check('도는 차례가 있으면 답을 기다리는 말이 없어도 끊기를 부름', b.interrupts() >= 1)
  check('정지 뒤 act 는 앱에 가지 않음', b.calls('act') === 0, `act 요청 ${b.calls('act')}개`)
  check('비서에게 멈췄다는 사실이 돌아감', b.toolText('act').includes(BLOCKED), b.toolText('act'))
})

await part('창: 결과 뒤 스스로 도는 차례에서 멈춤 낱말', async () => {
  const b = await brain('창멈춤')
  await b.say(`첫 일 ⟦창 act ${ACT}⟧`)
  await b.until('스스로 시작한 차례', () => b.inits() >= 2)
  const body = await b.say(`그만해 ⟦act ${ACT}⟧`, { halted: true })
  check('멈춤 낱말에 끊기를 부름', b.interrupts() >= 1)
  check('도는 차례가 있으면 멈춤 대기를 거쳐 끊긴 차례 뒤에 넘김(halted 를 앱에 보냄)', b.out().some((m) => m.t === 'halted'))
  check('끊긴 차례의 act 는 막힘', b.toolTexts('act')[0]?.includes(BLOCKED) === true, b.toolTexts('act')[0])
  check('멈춤 낱말이 비서에게 넘어감', body.includes('[사용자가 말해서 앱이 조작을 멈췄다]'))
  check('멈춤 낱말 자체가 그물을 풀어 그 차례의 act 는 앱에 감', b.calls('act') === 1, `act 요청 ${b.calls('act')}개`)
})

await part('정지 뒤 풀리지 않는 것과 풀리는 것', async () => {
  const b = await brain('풀기')
  await b.say('메일 정리해 줘 ⟦대기⟧', { hold: true })
  await b.interrupt()
  await b.say('옆 소리 ⟦무시⟧', { spoken: true, ignored: true })
  await b.say(`[앱 알림] 시험으로 꾸민 앱 소식 ⟦act ${ACT}⟧`, { fromApp: true })
  check('듣는 담당이 무시한 말과 앱이 보낸 글로는 풀리지 않음(act 막힘)', b.calls('act') === 0 && b.toolText('act').includes(BLOCKED), `act 요청 ${b.calls('act')}개, 돌아온 글: ${b.toolText('act')}`)
  await b.say('[앱 알림] 시험으로 꾸민 앱 소식 둘 ⟦look {}⟧', { fromApp: true })
  check('막힌 동안에도 보기(look)는 앱에 감', b.calls('look') === 1, `look 요청 ${b.calls('look')}개`)
  // 빠른 규칙(reflex)과 지켜보기(watch)도 맥을 바꾸거나 뒤에서 스스로 움직이게 하므로 막는다.
  await b.say('[앱 알림] 시험으로 꾸민 앱 소식 셋 ⟦reflex {"seconds":1}⟧', { fromApp: true })
  check('막힌 동안 빠른 규칙(reflex)은 앱에 가지 않음', b.calls('reflex') === 0 && b.toolText('reflex').includes(BLOCKED), `reflex 요청 ${b.calls('reflex')}개, 돌아온 글: ${b.toolText('reflex')}`)
  await b.say('[앱 알림] 시험으로 꾸민 앱 소식 넷 ⟦watch {"kind":"look","what":"시험 지켜보기","after_sec":30}⟧', { fromApp: true })
  check('막힌 동안 지켜보기(watch)는 앱에 가지 않음', b.calls('watch') === 0 && b.toolText('watch').includes(BLOCKED), `watch 요청 ${b.calls('watch')}개, 돌아온 글: ${b.toolText('watch')}`)
  await b.say(`그거 해 줘 ⟦act ${ACT}⟧`, { spoken: true })
  check('정지 뒤 받은 말이 비서에게 넘어가면(가리지 못한 말도) 풀려 act 가 앱에 감', b.calls('act') === 1, `act 요청 ${b.calls('act')}개`)
})

await part('정지 앞에 받아 듣는 담당이 가리는 중인 말', async () => {
  const b = await brain('판정중')
  b.write({ t: 'user', text: `그거 열어 ⟦늦게⟧ ⟦act ${ACT}⟧`, screen, fromApp: false, spoken: true, uid: 1 })
  await b.sleep(100)
  await b.interrupt(false)
  await b.until('그 말의 act', () => b.toolTexts('act').length >= 1)
  check('정지 앞에 받은 말은 정지 뒤 비서에게 넘어가도 풀지 않음(act 막힘)', b.calls('act') === 0 && b.toolText('act').includes(BLOCKED), b.toolText('act'))
})

await part('정지 앞에 받아 인수인계 동안 미룬 말', async () => {
  const b = await brain('인수인계', { env: { LIPSYNC_MAX_IMAGES: '1' } })
  await b.say('화면 봐 줘', { image: true })
  await b.until('인수인계 부탁', () => b.roleTexts('assistant').some((t) => t.startsWith('[앱 알림] 이 대화가 길어져')))
  b.write({ t: 'user', text: `그거 해 ⟦act ${ACT}⟧`, screen, fromApp: false })
  await b.sleep(100)
  await b.interrupt(false)
  await b.until('미뤘던 말의 act', () => b.toolTexts('act').length >= 1)
  check('인수인계 동안 미뤘던 정지 앞 말은 풀지 않음(act 막힘)', b.calls('act') === 0 && b.toolText('act').includes(BLOCKED), b.toolText('act'))
  await b.until('새 대화의 첫 답', () => b.says(PLAIN) >= 1)
  check('인수인계 차례에 단추가 눌렸어도 새 대화의 첫 답은 나감(끊긴 차례 표시가 남지 않음)', b.says(PLAIN) >= 1)
})

await part('정지 때 돌던 차례의 결과까지 풀기를 미룸', async () => {
  const b = await brain('미룸')
  await b.say(`일 해 줘 ⟦대기 act ${ACT}⟧`, { hold: true })
  b.write({ t: 'interrupt' })
  await b.say(`새 일 해 줘 ⟦act ${ACT}⟧`)
  await b.until('두 act', () => b.toolTexts('act').length >= 2)
  const [old, fresh] = b.toolTexts('act')
  check('정지 뒤 새 말이 먼저 와도 끊기는 중인 옛 차례의 act 는 막힘', old!.includes(BLOCKED), old)
  check('옛 차례가 끝난 뒤 새 말의 act 는 앱에 감', !fresh!.includes(BLOCKED) && b.calls('act') === 1, `act 요청 ${b.calls('act')}개`)
})

await part('정지 때 돌던 차례가 결과 없이 오류로 끝남', async () => {
  const b = await brain('오류')
  await b.say('일 해 줘 ⟦대기오류⟧', { hold: true })
  await b.interrupt()
  await b.say(`새 일 해 줘 ⟦act ${ACT}⟧`)
  check('오류로 끝난 차례도 끝난 것으로 쳐 새 말로 풀리고 act 가 앱에 감(오류 처리의 차례 끝)', b.calls('act') === 1, `act 요청 ${b.calls('act')}개, 돌아온 글: ${b.toolText('act')}`)
  check('단추로 끊긴 차례가 오류로 끝난 뒤 새 대화의 첫 답은 나감(오류 처리에서 표시를 내림)', b.says(PLAIN) === 1, `답 ${b.says(PLAIN)}번`)
})

// ---- 정지 단추로 끊긴 차례의 글(B0) ----

await part('단추로 끊긴 차례의 글은 답으로 내보내지 않음', async () => {
  const b = await brain('끊긴글')
  await b.say('일 해 줘 ⟦글대기⟧', { hold: true })
  await b.interrupt()
  check('단추로 끊긴 차례의 쥔 글을 앱에 답으로 보내지 않음', b.says(CUT) === 0, `${b.says(CUT)}번 보냄`)
  await b.say('빨리 잡아.', { spoken: true })
  const heard = b.roleTexts('listener').filter((t) => t.includes('[들린 말]')).at(-1) ?? ''
  check('그 글이 비서의 마지막 답으로 듣는 담당에게 가지 않음(기록에 남기지 않음)', heard.includes('빨리 잡아.') && !heard.includes(CUT), heard)
  check('그다음 보통 차례의 답은 나감', b.says(PLAIN) >= 1)
})

await part('멈춤 낱말로 끊긴 차례에 단추도 눌림', async () => {
  const b = await brain('멈춤단추')
  await b.say('일 해 줘 ⟦글대기⟧', { hold: true })
  b.write({ t: 'user', text: '그만해', screen, fromApp: false, halted: true })
  await b.sleep(100)
  b.write({ t: 'interrupt' })
  await b.until('멈춤 낱말 차례의 답', () => b.says(PLAIN) >= 1)
  check('끊긴 차례의 글은 나가지 않음', b.says(CUT) === 0)
  check('이어 넘긴 멈춤 낱말에 대한 답은 나감(표시를 결과 처리 맨 앞에서 내림)', b.says(PLAIN) === 1, `답 ${b.says(PLAIN)}번`)
})

await part('도는 차례가 없을 때 단추', async () => {
  const b = await brain('쉬는단추')
  b.write({ t: 'interrupt' })
  await b.sleep(200)
  await b.say('지금 뭐 해?')
  check('도는 차례 없이 단추를 눌러도 다음 차례의 답은 나감(표시를 세우지 않음)', b.says(PLAIN) === 1, `답 ${b.says(PLAIN)}번`)
})

await part('말을 넘겼으나 차례 시작 알림이 오기 전에 단추', async () => {
  const b = await brain('시작전단추')
  await b.say('일 해 줘 ⟦늦은시작⟧', { hold: true })
  await b.interrupt()
  check('차례 시작 알림 전이라도 답을 기다리는 말이 있으면 끊긴 차례로 보아 그 글을 보내지 않음', b.says('늦게 시작한 차례의 글') === 0, `${b.says('늦게 시작한 차례의 글')}번 보냄`)
})

await part('단추로 끊긴 차례가 주고받기 한도에 닿은 결과로 끝남', async () => {
  const b = await brain('한도')
  await b.say('일 해 줘 ⟦한도대기⟧', { hold: true })
  await b.interrupt()
  await b.sleep(300)
  check('한도 결과여도 끊긴 차례의 글과 마무리 말을 보내지 않음', b.says(CUT) === 0 && b.says('너무 오래') === 0 && b.out().filter((m) => m.t === 'say').length === 0, JSON.stringify(b.out().filter((m) => m.t === 'say')))
  check('마무리 말을 쓰게 하는 감독 부름도 하지 않음', !b.roleTexts('advisor').some((t) => t.includes('[마무리]')))
})

// 감독이 통과시키며 남긴 바로잡은 답과 확인 못함은 꺼내 갈 때 지워진다. 끊긴 차례에서 꺼내지 않으면 다음 진짜 답에 묻어 나간다.
// 다음 차례가 조작 없이 끝나면 끝내기 훅이 판정하지 않아 그 값을 덮어쓰지 않기 때문이다.

await part('조작한 차례의 판정이 바로잡은 답과 확인 못함을 남김(꾸민 판정이 이어졌는지)', async () => {
  const b = await brain('판정보통')
  await b.say(`일 해 줘 ⟦판정 act ${ACT}⟧ ⟦바로잡음⟧`)
  check('끊기지 않은 차례에는 감독이 바로잡은 답이 나감', b.judged() === 1 && b.says(FIXED) === 1, `판정 ${b.judged()}번, 답 ${JSON.stringify(b.out().filter((m) => m.t === 'say'))}`)
  await b.say(`일 해 줘 ⟦판정 act ${ACT}⟧ ⟦판정없음⟧`)
  check('끊기지 않은 차례에는 판정을 받지 못했으면 확인 못함이 붙음', b.judged() === 2 && b.says(UNSEEN) === 1, `판정 ${b.judged()}번, 답 ${JSON.stringify(b.out().filter((m) => m.t === 'say'))}`)
})

for (const [how, mark, gone, what] of [
  ['판정 직후', '⟦바로잡음⟧', FIXED, '바로잡은 답'],
  ['판정 직후', '⟦판정없음⟧', UNSEEN, '확인 못함'],
  ['판정 도중', '⟦바로잡음⟧ ⟦판정느림⟧', FIXED, '바로잡은 답'],
] as const) {
  await part(`${how}에 단추로 끊긴 차례의 ${what}`, async () => {
    const b = await brain('판정끊김')
    await b.say(`일 해 줘 ⟦판정대기 act ${ACT}⟧ ${mark}`, { hold: true })
    if (how === '판정 직후') await b.until('판정이 끝남', () => b.judged() === 1)
    else await b.until('감독이 판정을 받음', () => b.roleTexts('advisor').some((t) => /^\[판정\]$/m.test(t)))
    await b.interrupt()
    check(`${how}에 끊긴 차례의 ${what}을 그 자리에서 내보내지 않음`, b.says(gone) === 0 && b.says('판정 받은 차례의 글') === 0, JSON.stringify(b.out().filter((m) => m.t === 'say')))
    await b.say('지금 뭐 해?')
    const last = b.out().filter((m) => m.t === 'say').at(-1)
    check(`${how}에 끊긴 차례의 ${what}이 그다음 조작 없는 차례의 답에 묻어 나가지 않음(끊긴 차례에서도 꺼내 버림)`, b.judged() === 1 && b.says(gone) === 0 && last?.text === PLAIN, `판정 ${b.judged()}번, 답 ${JSON.stringify(b.out().filter((m) => m.t === 'say'))}`)
  })
}

for (const [mark, gone, what] of [['⟦바로잡음⟧', FIXED, '바로잡은 답'], ['⟦판정없음⟧', UNSEEN, '확인 못함']] as const) {
  await part(`판정 직후 멈춤 낱말로 끊긴 차례의 ${what}`, async () => {
    const b = await brain('멈춤판정')
    await b.say(`일 해 줘 ⟦판정대기 act ${ACT}⟧ ${mark}`, { hold: true })
    await b.until('판정이 끝남', () => b.judged() === 1)
    await b.say('그만해', { halted: true })
    const halted = b.out().filter((m) => m.t === 'say').at(-1)
    check(`멈춤 낱말에 대한 답이 끊긴 차례의 ${what}으로 바뀌거나 그것이 붙어 나가지 않음(결과 처리 맨 앞에서 꺼내 버림)`, b.says(gone) === 0 && halted?.text === PLAIN, `답 ${JSON.stringify(b.out().filter((m) => m.t === 'say'))}`)
    await b.say('지금 뭐 해?')
    check(`그다음 조작 없는 차례의 답에도 끊긴 차례의 ${what}이 묻어 나가지 않음`, b.says(gone) === 0 && b.says(PLAIN) === 2, `답 ${JSON.stringify(b.out().filter((m) => m.t === 'say'))}`)
  })
}

for (const [mark, gone, what] of [['⟦바로잡음⟧', FIXED, '바로잡은 답'], ['⟦판정없음⟧', UNSEEN, '확인 못함']] as const) {
  await part(`판정 뒤 CLI 오류로 끝난 차례의 ${what}`, async () => {
    const b = await brain('판정오류')
    await b.say(`일 해 줘 ⟦판정오류 act ${ACT}⟧ ${mark}`)
    check('판정 뒤 오류로 끝난 차례는 오류를 앱에 알림(꾸민 오류가 이어졌는지)', b.judged() === 1 && b.out().some((m) => m.t === 'error'), `판정 ${b.judged()}번`)
    await b.say('지금 뭐 해?')
    const last = b.out().filter((m) => m.t === 'say').at(-1)
    check(`오류로 끝난 차례의 ${what}이 새 대화의 첫 답에 묻어 나가지 않음(오류 처리에서도 꺼내 버림)`, b.says(gone) === 0 && last?.text === PLAIN, `답 ${JSON.stringify(b.out().filter((m) => m.t === 'say'))}`)
  })
}

await part('도는 차례에 단추를 누른 뒤 결과 전에 잊기로 대화를 새로 엶(옛 차례의 결과가 새 대화의 답보다 늦음)', async () => {
  const b = await brain('잊기')
  await b.say('첫 일 ⟦창늦은결과⟧')
  await b.until('스스로 시작한 차례', () => b.inits() >= 2)
  await b.interrupt(false)
  await b.sleep(100)
  b.write({ t: 'forget' })
  await b.say('지금 뭐 해?')
  const early = !b.taps().some((t) => t.role === 'assistant' && t.late)
  check('옛 차례의 결과보다 먼저 끝난 새 대화의 첫 답이 나감(renew 에서 표시를 내림)', early && b.says(PLAIN) === 2, `옛 결과보다 먼저 ${early}, 답 ${JSON.stringify(b.out().filter((m) => m.t === 'say'))}`)
  await b.until('옛 차례의 늦은 결과', () => b.taps().some((t) => t.role === 'assistant' && t.late), 4000)
})

// ---- 막힌 조작은 조작으로 세지 않음(항목 3 설계 3.4b) ----
// 막힌 act·reflex 는 계획 담당을 깨우지 않고 감독이 볼 조작 수도 올리지 않는다. 그래서 그 차례 끝에 감독의 판정이 돌지 않는다.
// 앱이 보낸 글은 막힘을 풀지 않으므로, 쉬는 중 정지 뒤 앱이 보낸 글의 차례로 막힌 조작을 만든다.

const judges = (b: Awaited<ReturnType<typeof brain>>) => b.roleTexts('advisor').filter((t) => /^\[판정\]$/m.test(t)).length
const plans = (b: Awaited<ReturnType<typeof brain>>) => b.roleTexts('planner').filter((t) => /^\[계획\]$/m.test(t)).length

await part('막힌 act 는 조작으로 세지 않고 풀린 뒤의 act 는 셈', async () => {
  const b = await brain('막힌셈')
  b.write({ t: 'interrupt' })
  await b.sleep(200)
  await b.say(`[앱 알림] 시험으로 꾸민 소식 ⟦판정 act ${ACT}⟧`, { fromApp: true })
  await b.sleep(300)
  check('막힌 act 는 앱에 가지 않음(전제)', b.calls('act') === 0 && b.toolText('act').includes(BLOCKED), b.toolText('act'))
  check('막힌 act 뒤 차례 끝에 감독의 판정이 돌지 않음(감독이 볼 조작 수가 그대로)', b.judged() === 1 && judges(b) === 0, `끝내기 훅 ${b.judged()}번, 판정 ${judges(b)}번`)
  check('막힌 act 로 계획 담당을 깨우지 않음', plans(b) === 0, `계획 담당이 받은 글 ${plans(b)}개`)
  await b.say(`다시 해 줘 ⟦판정 act ${ACT}⟧`)
  await b.sleep(300)
  check('풀린 뒤의 act 는 셈(판정이 돌고 계획 담당이 깨워짐)', b.calls('act') === 1 && judges(b) === 1 && plans(b) === 1, `act ${b.calls('act')}개, 판정 ${judges(b)}번, 계획 담당 ${plans(b)}개`)
})

await part('막힌 act 가 넘긴 본 것은 계획 담당을 깨우지 않고 쌓아 두었다가 다음 살피기에 실음', async () => {
  const b = await brain('막힌본것')
  const SEEN = '{"steps":[{"action":"key","key":"space"}],"risky":"","seen":["시험으로 꾸민 본 것"]}'
  // 한 차례에 act(계획 담당이 깨어 계획을 적고 마침) → 쉼 → 그 사이 정지 → 본 것을 실은 act(막힘).
  await b.say(`일 해 줘 ⟦act ${ACT}⟧ ⟦sleep {"ms":1500}⟧ ⟦act ${SEEN}⟧ ⟦계획 {"now":["시험으로 할 것"],"again_sec":600}⟧`, { hold: true })
  await b.until('첫 act 로 깬 계획 담당의 계획', () => b.taps().some((t) => t.role === 'planner' && t.tool === 'plan'))
  await b.interrupt()
  await b.sleep(300)
  check('두 번째 act 는 막힘(전제)', b.toolTexts('act')[1]?.includes(BLOCKED) === true, b.toolTexts('act')[1])
  check('막힌 act 의 본 것으로 계획 담당을 깨우지 않음', plans(b) === 1, `계획 담당이 받은 살피기 ${plans(b)}개`)
  await b.say(`다시 해 줘 ⟦act ${ACT}⟧`)
  await b.sleep(300)
  const next = b.roleTexts('planner').filter((t) => /^\[계획\]$/m.test(t)).at(-1) ?? ''
  check('막힌 act 의 본 것은 버리지 않고 다음 살피기 글에 실림', plans(b) === 2 && next.includes('비서가 화면에서 새로 본 것') && next.includes('시험으로 꾸민 본 것'), next.slice(-300))
})

await part('첫 계획이 아직 없을 때: 노트에 방법이 있으면 아는 일은 기다리게 하지 않음', async () => {
  const WAIT = '첫 계획을 아직 내지 않았다', GO = '노트에 방법이 있는 것은 기다리지 말고'
  const withNote = async (name: string, kind?: string) => {
    const home = mkdtempSync(join(dir, `${name}-`))
    if (kind) {
      mkdirSync(join(home, 'guides', 'programs'), { recursive: true })
      writeFileSync(join(home, 'guides', 'programs', '메모.md'), `# 메모\n\n## ${kind}\n\n- 시험으로 꾸민 노트 한 줄\n`)
    }
    const b = await brain(name, { home })
    await b.say(`일 해 줘 ⟦act ${ACT}⟧`, { extra: { place: { app: '메모', window: '새로운 메모', document: '' } } })
    return b.toolText('act')
  }
  const known = await withNote('아는일', '방법'), bare = await withNote('모르는일'), only = await withNote('반만아는일', '알아볼 것')
  check('방법이 있는 노트: 노트대로 바로 하라고 알림', known.includes(GO) && !known.includes(WAIT), known)
  check('노트가 없으면 전처럼 첫 계획을 기다리게 함', bare.includes(WAIT) && !bare.includes(GO), bare)
  check('방법 없이 알아볼 것만 있는 노트도 첫 계획을 기다리게 함', only.includes(WAIT) && !only.includes(GO), only)
})

await part('앱이 조작하는 동안 정지가 와도 그 조작은 셈(막힘은 앱에 보내기 전에 읽음)', async () => {
  const b = await brain('조작중정지')
  const SLOW = '{"steps":[{"action":"key","key":"slow"}],"risky":""}'
  await b.say(`일 해 줘 ⟦판정 act ${SLOW}⟧`, { hold: true })
  await b.until('앱에 간 act', () => b.calls('act') === 1)
  await b.interrupt()
  check('앱에 간 뒤 정지가 온 act 는 조작으로 셈(감독의 판정이 돎)', judges(b) === 1, `판정 ${judges(b)}번`)
})

await part('막힌 reflex 는 돌려보내지 않고 조작으로 세지 않음, 풀린 뒤의 reflex 는 셈', async () => {
  const b = await brain('막힌반사')
  b.write({ t: 'interrupt' })
  await b.sleep(200)
  await b.say(`[앱 알림] 시험으로 꾸민 소식 ⟦판정 reflex ${PRESS}⟧`, { fromApp: true })
  const pressed = b.toolText('reflex')
  check('막힌 동안 누르는 reflex 는 돌려보내지 않고 막힘의 결과를 돌려줌(막힘을 먼저 읽음)', pressed.includes(BLOCKED) && !pressed.includes(RETURNED), pressed)
  await b.say(`[앱 알림] 시험으로 꾸민 다른 소식 ⟦판정 reflex ${LOOK}⟧`, { fromApp: true })
  await b.sleep(300)
  check('막힌 reflex 는 앱에 가지 않음(전제)', b.calls('reflex') === 0 && b.toolText('reflex').includes(BLOCKED), b.toolText('reflex'))
  check('막힌 reflex 뒤 차례 끝에 감독의 판정이 돌지 않음', b.judged() === 2 && judges(b) === 0, `끝내기 훅 ${b.judged()}번, 판정 ${judges(b)}번`)
  check('막힌 reflex 로 계획 담당을 깨우지 않음', plans(b) === 0, `계획 담당이 받은 글 ${plans(b)}개`)
  await b.say(`다시 해 줘 ⟦판정 reflex ${LOOK}⟧`)
  await b.sleep(300)
  check('풀린 뒤의 reflex 는 셈(앱에 가고 판정이 돌고 계획 담당이 깨워짐)', b.calls('reflex') === 1 && judges(b) === 1 && plans(b) === 1, `reflex ${b.calls('reflex')}개, 판정 ${judges(b)}번, 계획 담당 ${plans(b)}개`)
})

// ---- 번호로 다시 연 계속하는 일의 이어받기와 돌려보냄(항목 3 D1~D3) ----
// 꾸민 계획 담당은 가장 최근에 들어온 말에 ⟦계획 JSON⟧ 이 있을 때만 계획을 적고, 없으면 답하지 않는다(그동안 첫 계획 기다림이 그대로 남음).

const KEEP = (what: string) => `⟦keep {"what":"${what}"}⟧`
const PLAN = (extra = '') => `⟦계획 {"done":["시험으로 한 것"],"now":["시험으로 할 것"],"later":["시험으로 나중에 할 것"],"again_sec":600${extra}}⟧`
type Brain = Awaited<ReturnType<typeof brain>>
/** 쉬는 중에 정지 단추(도는 차례가 없어 끝나기를 기다리지 않음). 할 일이 멈추고 그물이 선다. */
async function idleStop(b: Brain) {
  b.write({ t: 'interrupt' })
  await b.sleep(200)
}
const planned = (b: Brain) => b.taps().filter((t) => t.role === 'planner' && t.tool === 'plan').length
/** 일지 파일(앞쪽 프로그램마다 하나). 없으면 null. */
function journalOf(b: Brain): Record<string, unknown> | null {
  try {
    const dir = join(b.home, 'guides', 'journals')
    return JSON.parse(readFileSync(join(dir, readdirSync(dir)[0]!), 'utf8'))
  } catch { return null }
}
/** 계속하는 일을 새로 만들고 계획 담당이 첫 계획을 적을 때까지 기다린다. */
async function keptWithPlan(b: Brain, what: string, extra = '') {
  const before = planned(b)
  await b.say(`일 해 줘 ${KEEP(what)} ${PLAN(extra)}`)
  await b.until('계획 담당의 계획', () => planned(b) > before)
}
/** 계획 담당이 받은 살피기 글 가운데 마지막 것의 일지 칸. */
const lastJournal = (b: Brain) => (b.roleTexts('planner').filter((t) => /^\[계획\]$/m.test(t)).at(-1) ?? '').split('[지금 일지]').at(-1) ?? ''

await part('번호로 다시 연 일은 같은 항목·같은 두뇌·준비 중 아닌 일지를 이어받고 돌려보내지 않음(D1)', async () => {
  const b = await brain('이어받기')
  await keptWithPlan(b, '시험으로 꾸민 일 하기')
  const saved = journalOf(b)
  check('일지 파일에 항목 번호, 두뇌가 뜬 때, 준비 중이었는지가 적힘', saved?.todo === 1 && typeof saved?.boot === 'number' && saved?.preparing === false, JSON.stringify(saved))
  // 이 차례에 깨는 계획 담당도 계획을 적고 마치게 한다(살피기가 남아 있으면 다시 연 뒤의 깨움이 그 끝으로 밀림).
  const first = planned(b)
  await b.say(`눌러 ⟦reflex ${PRESS}⟧ ${PLAN()}`)
  await b.until('이 차례의 계획', () => planned(b) > first)
  check('계획 담당이 한 번 계획을 낸 뒤에는 돌려보내지 않음(지금과 같음)', b.calls('reflex') === 1 && !b.toolText('reflex').includes(RETURNED), b.toolText('reflex'))
  await idleStop(b)
  const before = plans(b)
  await b.say('계속해 ⟦keep {"id":1}⟧')
  await b.sleep(400)
  const inherited = lastJournal(b)
  const woke = b.roleTexts('planner').filter((t) => /^\[계획\]$/m.test(t)).at(-1) ?? ''
  check('다시 연 뒤 계획 담당을 곧바로 깨움', plans(b) === before + 1, `살피기 ${before} → ${plans(b)}`)
  check('그 첫 살피기 글의 할 일 목록에 다시 연 항목이 계속하는 중으로 실림(목록을 고친 뒤에 깨움)', woke.includes('[1] 멈출 때까지 계속하는 중') && !woke.includes('[1] 멈춤'), woke.split('할 일 목록:').at(-1)?.slice(0, 200))
  check('이어받은 일지: 지난 것과 다음에 할 것이 있고 그때의 지금 할 것은 지난 것에 한 줄로 붙음', inherited.includes('시험으로 한 것') && /하려다 남긴 것\) 시험으로 할 것/.test(inherited) && inherited.includes('시험으로 나중에 할 것') && !/지금 할 것:/.test(inherited), inherited)
  await b.say(`눌러 ⟦reflex ${PRESS}⟧`)
  check('다시 연 일에서 첫 누르는 규칙은 돌려보내지 않고 돎(begin 이 세운 첫 계획 기다림을 내림)', b.calls('reflex') === 2 && !b.toolText('reflex').includes(RETURNED), b.toolText('reflex'))
})

await part('다른 계속하는 일이 도는 중 다시 열면 앞 일을 보던 늦은 계획이 이어받은 일지를 덮지 못함(판 올림)', async () => {
  const b = await brain('늦은계획')
  await keptWithPlan(b, '시험으로 꾸민 일 하기')
  await idleStop(b)
  // 다른 계속하는 일을 새로 만들고, 그 일을 보는 계획 담당이 2초 뒤에야 계획을 적게 한다. 그 사이 앞 일을 번호로 다시 연다.
  await b.say(`새 일 ${KEEP('시험으로 꾸민 다른 일 하기')} ⟦계획느림 {"done":["다른 일에서 한 것"],"now":["다른 일에서 할 것"],"again_sec":600}⟧`)
  const before = planned(b)
  await b.say('앞의 일 계속해 ⟦keep {"id":1}⟧')
  await b.until('늦은 계획', () => planned(b) > before, 4000)
  const late = b.taps().filter((t) => t.role === 'planner' && t.tool === 'plan').at(-1)?.text ?? ''
  check('앞 일을 보던 늦은 계획은 적히지 않음', late.includes('그 사이 일이 바뀌었다'), late)
  check('일지 파일도 이어받은 일의 것으로 남음', JSON.stringify(journalOf(b)?.done ?? []).includes('시험으로 한 것'), JSON.stringify(journalOf(b)))
})

await part('다시 여는 차례에 앞서 계획 담당이 계획할 것 없음을 적었어도 이어받은 뒤 깨움(quiet 버림)', async () => {
  const b = await brain('조용')
  await keptWithPlan(b, '시험으로 꾸민 일 하기')
  await idleStop(b)
  // 다시 여는 차례에 keep 보다 먼저 조작해 계획 담당이 깨고, 그 계획 담당이 "계획할 것 없음" 을 적은 뒤에 번호로 다시 연다.
  await b.say(`계속해 ⟦act ${ACT}⟧ ⟦sleep {"ms":800}⟧ ⟦keep {"id":1}⟧ ⟦계획 {"quiet":true}⟧`)
  await b.sleep(400)
  const taps = b.taps()
  const kept = taps.findLastIndex((t) => t.role === 'assistant' && t.tool === 'keep')
  const quiet = taps.findIndex((t) => t.role === 'planner' && t.tool === 'plan' && taps.indexOf(t) < kept && t.text === '적었다.')
  check('keep 전에 계획 담당이 계획할 것 없음을 적었음(전제)', kept > 0 && quiet > 0, `keep ${kept}, 계획 ${quiet}`)
  check('이어받은 뒤 계획 담당이 다시 깨워짐(계획할 것 없음을 이어받지 않음)', taps.slice(kept + 1).some((t) => t.role === 'planner' && t.text && !t.tool && /^\[계획\]$/m.test(t.text)))
})

await part('준비 중이던 계획은 이어받지 않고 돌려보냄, 돌려보냄 글에 일지 파일의 사실(D1, D3)', async () => {
  const b = await brain('준비중')
  await keptWithPlan(b, '시험으로 꾸민 일 하기', ',"preparing":true')
  await idleStop(b)
  await b.say('계속해 ⟦keep {"id":1}⟧')
  await b.say(`눌러 ⟦reflex ${PRESS}⟧`)
  const text = b.toolText('reflex')
  check('준비 중이던 계획을 다시 열면 첫 누르는 규칙을 돌려보냄', b.calls('reflex') === 0 && text.includes(RETURNED), text)
  check('돌려보냄 글에 일지 파일을 적은 때, 준비 중이었다는 것, 지난 것 마지막 줄이 있음(D3)', /일지 파일에 1분 안에 적은 계획/.test(text) && text.includes('준비 중이었다') && text.includes('지난 것 마지막 줄: 시험으로 한 것'), text)
})

await part('다른 두뇌가 적은 일지는 이어받지 않음(다시 뜬 뒤 번호 1 이 맞아떨어짐)', async () => {
  const a = await brain('다른두뇌')
  await keptWithPlan(a, '시험으로 꾸민 일 하기')
  a.stop()
  const b = await brain('다른두뇌', { home: a.home })
  await b.say(`일 해 줘 ${KEEP('시험으로 꾸민 일 하기')}`)
  await idleStop(b)
  await b.say('계속해 ⟦keep {"id":1}⟧')
  await b.say(`눌러 ⟦reflex ${PRESS}⟧`)
  const text = b.toolText('reflex')
  check('다른 두뇌가 적은 같은 번호의 일지로는 이어받지 않아 돌려보냄', b.calls('reflex') === 0 && text.includes(RETURNED), text)
  check('그 돌려보냄 글에 준비 중이 아니었다는 사실', text.includes('준비 중이 아니었다'), text)
})

await part('다른 항목의 일지는 이어받지 않음, 새로 만든 일도 돌려보냄', async () => {
  const b = await brain('다른항목')
  await keptWithPlan(b, '시험으로 꾸민 일 하기')
  await idleStop(b)
  await b.say(`새 일 ${KEEP('시험으로 꾸민 다른 일 하기')}`)
  await b.say(`눌러 ⟦reflex ${PRESS}⟧`)
  check('같은 프로그램의 일지가 있어도 새로 만든 계속하는 일은 돌려보냄', b.calls('reflex') === 0 && b.toolText('reflex').includes(RETURNED), b.toolText('reflex'))
  await idleStop(b)
  await b.say('그거 계속해 ⟦keep {"id":2}⟧')
  await b.say(`눌러 ⟦reflex ${PRESS}⟧`)
  check('일지 파일이 다른 항목의 것이면 다시 열어도 돌려보냄', b.calls('reflex') === 0 && b.toolTexts('reflex').at(-1)!.includes(RETURNED), b.toolTexts('reflex').at(-1))
})

await part('처음 하는 일은 돌려보내고 그때 계획 담당을 깨움(D2), 일지 파일이 없으면 사실을 더하지 않음', async () => {
  const b = await brain('처음')
  await b.say(`눌러 ⟦reflex ${PRESS}⟧`)
  const text = b.toolText('reflex')
  check('처음 하는 일의 첫 누르는 규칙은 돌려보냄', b.calls('reflex') === 0 && text.includes(RETURNED), text)
  check('돌려보냄 글이 계획 담당이 지금 살핀다고 알림', text.includes('계획 담당이 지금 살피고 있다') && !text.includes('보통 30초'), text)
  check('일지 파일이 없으면 그 사실을 더하지 않음', !text.includes('일지 파일'), text)
  await b.sleep(300)
  check('돌려보낼 때 계획 담당을 깨움', plans(b) === 1, `계획 담당이 받은 살피기 ${plans(b)}개`)
})

// ---- 번호로 다시 열며 목표를 바꿀 때(항목 3 설계 3.4e) ----

const GOALLINE = (b: Brain) => b.errors.filter((l) => l.startsWith('계속하는 일의 목표:')).length
/** 할 일 목록을 도구 결과로 받아 본다(끝냄이 아닌 새 항목 하나를 적음). */
async function listOf(b: Brain) {
  await b.say('⟦todo {"items":[{"what":"시험으로 목록 보기","state":"later"}]}⟧')
  return b.toolText('todo')
}

await part('번호와 다른 목표로 다시 열면 목표를 고치고 이어받지 않음', async () => {
  const b = await brain('목표바꿈')
  await keptWithPlan(b, '시험으로 꾸민 일 하기')
  await idleStop(b)
  const lines = GOALLINE(b), before = plans(b)
  await b.say('1500점 될 때까지 다시 해 줘 ⟦keep {"id":1,"what":"시험으로 꾸민 다른 목표 하기"}⟧')
  await b.sleep(300)
  const text = b.toolText('keep')
  check('돌려주는 글에 다시 엶, 고친 목표, 첫 계획이 아직 없음', text.includes('계속하는 일 [1] 을 다시 열었다.') && text.includes('목표를 "시험으로 꾸민 다른 목표 하기" 로 고쳤다.') && text.includes('첫 계획이 아직 없고 계획 담당이 살피고 있다.'), text)
  check('목표를 고쳤을 때 목표 기록 줄을 찍음', GOALLINE(b) === lines + 1, `목표 줄 ${lines} → ${GOALLINE(b)}`)
  check('계획 담당을 깨움', plans(b) > before, `살피기 ${before} → ${plans(b)}`)
  await b.say(`눌러 ⟦reflex ${PRESS}⟧`)
  check('이어받지 않아 첫 누르는 규칙이 돌려보내짐', b.calls('reflex') === 0 && b.toolText('reflex').includes(RETURNED), b.toolText('reflex'))
  const list = await listOf(b)
  check('목록의 목표와 목표를 정한 말이 바뀜', list.includes('[1] 멈출 때까지 계속하는 중: 시험으로 꾸민 다른 목표 하기') && list.includes('⇒ (목표를 바꾼 말) 1500점 될 때까지 다시 해 줘'), list)
})

await part('같은 목표나 목표 없이 다시 열면 지금처럼 이어받음', async () => {
  const b = await brain('같은목표')
  await keptWithPlan(b, '시험으로 꾸민 일 하기')
  await idleStop(b)
  const lines = GOALLINE(b)
  await b.say('다시 해 줘 ⟦keep {"id":1,"what":"시험으로 꾸민 일 하기"}⟧')
  const same = b.toolText('keep')
  check('같은 목표: 다시 엶, 고치지 않았다(지금 목표와 같음), 이어받음', same.includes('계속하는 일 [1] 을 다시 열었다.') && same.includes('목표는 고치지 않았다(지금 목표와 같음).') && same.includes('계획 담당이 그 일의 마지막 계획을 이어받아 다시 살피고 있다.'), same)
  check('고치지 않은 목표는 목표 기록 줄에 찍지 않고 고치지 않았다고 찍음', GOALLINE(b) === lines && b.errors.some((l) => l.startsWith('계속하는 일의 목표를 고치지 않음(지금 목표와 같음)')), `목표 줄 ${lines} → ${GOALLINE(b)}`)
  await b.say(`눌러 ⟦reflex ${PRESS}⟧ ${PLAN()}`)
  check('같은 목표: 첫 누르는 규칙이 돌려보내지지 않음', b.calls('reflex') === 1, b.toolText('reflex'))
  await idleStop(b)
  await b.say('계속해 ⟦keep {"id":1}⟧')
  const bare = b.toolText('keep')
  check('목표 없이: 다시 엶과 이어받음, 목표 이야기는 없음', bare.includes('계속하는 일 [1] 을 다시 열었다.') && bare.includes('이어받아 다시 살피고 있다') && !bare.includes('목표'), bare)
})

await part('앱이 시킨 차례에서 번호와 다른 목표로 다시 열면 목표를 고치지 않음', async () => {
  const b = await brain('앱차례')
  await keptWithPlan(b, '시험으로 꾸민 일 하기')
  // 정지 뒤에는 앱이 시킨 다음 차례 글을 넘기지 않으므로(main.ts), todo 로 멈춘다.
  await b.say('그만 ⟦todo {"items":[{"id":1,"state":"paused"}]}⟧')
  await b.say('[앱 알림] 계속하는 일의 다음 차례다. ⟦keep {"id":1,"what":"시험으로 꾸민 다른 목표 하기"}⟧', { fromApp: true })
  const text = b.toolText('keep')
  check('돌려주는 글에 고치지 않았다는 것과 까닭(앱이 시킨 차례)', text.includes('목표는 고치지 않았다(앱이 시킨 차례).'), text)
  const list = await listOf(b)
  check('목록의 목표가 그대로', list.includes('[1] 멈출 때까지 계속하는 중: 시험으로 꾸민 일 하기'), list)
})

await part('order 로 다시 열면 그 번호의 일의 앞선 지시 뒤에 붙음', async () => {
  const b = await brain('지시')
  await b.say(`일 해 줘 ⟦keep {"what":"시험으로 꾸민 일 하기","order":"시험 지시 하나"}⟧`)
  await idleStop(b)
  await b.say('이렇게 해서 다시 ⟦keep {"id":1,"order":"시험 지시 둘"}⟧')
  const list = await listOf(b)
  check('앞선 지시가 지워지지 않고 새 지시가 뒤에 붙음', list.includes('도중에 덧붙인 지시: 시험 지시 하나 / 시험 지시 둘'), list)
})

// ---- 계속하는 일의 끝내기 확인(항목 3 설계 3.4d) ----
// 꾸민 감독은 뜻풀이에 가장 최근 말의 표시대로 답한다. ⟦뜻목표⟧ 는 물음에 "이 일의 목표가 이루어졌는가" 가 있을 때만 예다.

const GOAL = '⟦keep {"what":"시험으로 400점 넘기","progress":"이번 판 360점"}⟧'
const asks = (b: Brain) => b.roleTexts('advisor').filter((t) => /^\[뜻풀이\]$/m.test(t))

await part('목표를 이룬 끝내기는 사실을 실은 한 물음을 거쳐 닫힘', async () => {
  const b = await brain('끝내기')
  await b.say(`400점 넘을 때까지 해 줘 ${GOAL}`)
  await b.sleep(1100)
  await b.say('⟦todo {"items":[{"id":1,"state":"done","note":"목표 달성: 460점"}]}⟧ ⟦뜻목표⟧')
  // 사실 묶음의 할 일 목록에도 목표를 정한 말이 실리므로, 물음 글(맨 끝의 물음 부분)만 본다.
  const whole = asks(b).at(-1) ?? ''
  const q = whole.slice(whole.lastIndexOf('비서가 계속하는 일 ['))
  check('done 이어도 확인을 건너뛰지 않고 물음이 한 번 감', asks(b).length === 1, `물음 ${asks(b).length}번`)
  check('물음이 "그만두라고 했는가, 또는 목표가 이루어졌는가" 를 물음', q.includes('사용자가 이 일 전체를 그만두라고 했는가, 또는 이 일의 목표가 이루어졌는가?') && q.includes('하는 방법이나 순서, 대상을 바꾸라는 뜻이면 아니오다.'), q.slice(-500))
  check('물음에 적으려는 상태, 목표를 정한 사용자의 말이 있음', q.includes('적으려는 상태: 완료') && q.includes('목표를 정한 사용자의 말: 400점 넘을 때까지 해 줘'), q.slice(-500))
  check('물음에 목록의 진행 글과 그 때, 비서가 이번에 적으려는 까닭이 함께 있음', /목록의 진행 글\(\d+초 전에 적음\): 이번 판 360점 \/ 비서가 이번에 적으려는 까닭: 목표 달성: 460점/.test(q), q.slice(-500))
  check('감독이 예이면 계속하는 일이 닫힘', b.toolText('todo').includes('[1] 완료'), b.toolText('todo'))
})

await part('끝낼 때가 아니라는 감독의 답이면 막히고 감독의 까닭을 그대로 받음', async () => {
  const b = await brain('끝내기막힘')
  await b.say(`400점 넘을 때까지 해 줘 ${GOAL}`)
  await b.say('그 방법 말고 다르게 해 ⟦todo {"items":[{"id":1,"state":"paused","note":"시험으로 멈춤"}]}⟧ ⟦뜻아니오⟧')
  const text = b.toolText('todo')
  check('뜻풀이를 묻는 동안 review 가 나갔다 빠짐', b.doings().includes('review') && b.doings().slice(b.doings().lastIndexOf('review') + 1).length > 0, JSON.stringify(b.doings()))
  check('막힌 글에 감독의 까닭 줄이 실리고 옛 안내(order 에 적어)가 없음', text.includes('감독이 보기에 끝낼 때가 아니다: 시험으로 꾸민 까닭: 아직 끝낼 때가 아니다.') && text.includes('계속하는 일은 그대로 남았다') && !text.includes('order'), text)
  await b.say('⟦todo {"items":[{"what":"시험으로 나중에 할 일","state":"later"}]}⟧')
  check('막혔으면 계속하는 일이 그대로 남음', b.toolText('todo').includes('[1] 멈출 때까지 계속하는 중'), b.toolText('todo'))
})

await part('감독이 답하지 못하면 끝내게 둠(지금과 같음)', async () => {
  const b = await brain('끝내기답없음')
  await b.say(`400점 넘을 때까지 해 줘 ${GOAL}`)
  await b.say('그만해 ⟦todo {"items":[{"id":1,"state":"paused"}]}⟧ ⟦뜻없음⟧')
  check('답이 없으면 두 번 묻고 끝냄', asks(b).length === 2 && b.toolText('todo').includes('[1] 멈춤'), `물음 ${asks(b).length}번, ${b.toolText('todo')}`)
})

await part('그 번호로 끝내며 번호 없는 완료도 함께 적으면 사실 줄이 없음', async () => {
  const b = await brain('함께끝냄')
  await b.say(`400점 넘을 때까지 해 줘 ${GOAL}`)
  await b.say('⟦todo {"items":[{"id":1,"state":"done","note":"목표 달성: 460점"},{"what":"시험으로 끝낸 일","state":"done"}]}⟧ ⟦뜻목표⟧')
  const text = b.toolText('todo')
  check('계속하는 일이 닫혔으면 "아직 계속하는 중" 줄을 내지 않음', text.includes('[1] 완료') && !text.includes('아직 계속하는 중이다'), text)
})

await part('계속하는 일이 도는 중 번호 없는 새 항목을 끝냄으로 적으면 사실 줄', async () => {
  const b = await brain('번호없이')
  await b.say(`400점 넘을 때까지 해 줘 ${GOAL}`)
  await b.say('⟦todo {"items":[{"what":"시험으로 끝낸 일","state":"done"}]}⟧')
  const text = b.toolText('todo')
  check('도구 결과에 그 계속하는 일의 번호와 아직 계속하는 중이라는 사실, 그 번호로 적는다는 사실', text.includes("계속하는 일 [1] '시험으로 400점 넘기' 은 아직 계속하는 중이다. 그 일을 끝내려면 그 번호로 적는다."), text)
  check('번호 없는 항목에는 끝내기 물음을 하지 않음(지금과 같음)', asks(b).length === 0, `물음 ${asks(b).length}번`)
  for (const state of ['paused', 'cancelled']) {
    await b.say(`⟦todo {"items":[{"what":"시험으로 ${state} 한 일","state":"${state}"}]}⟧`)
    check(`번호 없는 새 항목을 ${state} 로 적어도 사실 줄`, b.toolText('todo').includes("계속하는 일 [1] '시험으로 400점 넘기' 은 아직 계속하는 중이다."), b.toolText('todo'))
  }
  await b.say('⟦todo {"items":[{"what":"시험으로 나중에 할 일","state":"later"}]}⟧')
  check('끝냄이 아닌 새 항목에는 그 줄이 없음', !b.toolText('todo').includes('아직 계속하는 중이다'), b.toolText('todo'))
})

check('todo 의 id 설명에 계속하는 일을 끝낼 때는 그 번호를 준다는 문장(tools.ts)', readFileSync(join(BRAIN, 'src', 'tools.ts'), 'utf8').includes('계속하는 일을 끝낼 때는 그 번호를 준다'))
check('지침에 목표를 이루면 그 일 번호로 done 을 적어 끝낸다는 한 줄(prompt.ts)', readFileSync(join(BRAIN, 'src', 'prompt.ts'), 'utf8').includes('사용자가 정한 목표(끝나는 조건)를 이루었으면 [할 일 목록]의 그 일 번호로 todo 에 done 을 적어 끝내고, 이룬 것을 짧게 알린다.'))

// ---- todo 로 멈춘 계속하는 일을 다시 열 때(항목 3 설계 3.4f) ----

const REOPENED = (b: Brain) => b.errors.filter((l) => l.startsWith('번호로 다시 연 계속하는 일 1:')).length
const TODO_NOW = '⟦todo {"items":[{"id":1,"state":"now"}]}⟧'
const OPENED = '계속하는 일 [1] 을 다시 열었다(하는 중으로, 계속하기로는 아직 돌지 않는다).'

await part('todo 로 멈춘 계속하는 일을 하는 중으로 다시 열면 이어받고, 같은 차례의 keep 은 다시 이어받지 않음', async () => {
  const b = await brain('todo다시엶')
  await keptWithPlan(b, '시험으로 꾸민 일 하기')
  await idleStop(b)
  const before = plans(b)
  await b.say(`계속해 ${TODO_NOW} ⟦reflex ${PRESS}⟧`)
  await b.sleep(300)
  const text = b.toolText('todo')
  check('이어받음 줄이 찍히고 돌려주는 글에 사실 줄', REOPENED(b) === 1 && b.errors.some((l) => l === '번호로 다시 연 계속하는 일 1: 마지막 계획을 이어받음') && text.includes(`${OPENED} 계획 담당이 그 일의 마지막 계획을 이어받아 다시 살피고 있다.`), text.slice(-300))
  check('같은 차례의 첫 누르는 규칙이 돌려보내지지 않음(첫 계획 기다림을 내림)', b.calls('reflex') === 1 && !b.toolText('reflex').includes(RETURNED), b.toolText('reflex'))
  check('계획 담당을 깨움', plans(b) > before, `살피기 ${before} → ${plans(b)}`)
  check('멈춘 일을 하는 중으로 바꾸는 것에는 끝내기 물음이 서지 않음', asks(b).length === 0, `물음 ${asks(b).length}번`)
})

await part('todo 로 다시 연 뒤 같은 차례의 keep: 두 번 이어받지 않고, 그 사이 계획 담당에게 그 번호가 계속하는 일로 보임', async () => {
  const b = await brain('todo뒤keep')
  await keptWithPlan(b, '시험으로 꾸민 일 하기')
  await idleStop(b)
  // todo 로 다시 엶 → 계획 담당이 깨어 "계획할 것 없음" 을 적으려 하고(거절돼야 함) → 쉼 → 같은 차례에 keep {id:1}.
  await b.say(`계속해 ${TODO_NOW} ⟦sleep {"ms":800}⟧ ⟦keep {"id":1}⟧ ⟦계획 {"quiet":true}⟧`)
  await b.sleep(300)
  // todo 로 다시 연 뒤 keep 이 오기 전에 계획 담당이 적으려 한 것(todo 결과 다음의 첫 계획 도구 결과).
  const taps = b.taps(), opened = taps.findLastIndex((t) => t.role === 'assistant' && t.tool === 'todo'), kept = taps.findLastIndex((t) => t.role === 'assistant' && t.tool === 'keep')
  const quiet = taps.slice(opened + 1, kept).find((t) => t.role === 'planner' && t.tool === 'plan')?.text ?? '(keep 전에 계획 담당이 적지 않음)'
  check('그 사이 계획 담당의 "계획할 것 없음" 은 계속하는 일이라 거절됨', quiet.includes('계속하는 일이라 계획을 그만둘 수 없다'), quiet)
  check('뒤이은 keep 은 다시 이어받지 않음(이어받음 줄 하나)', REOPENED(b) === 1, `이어받음 줄 ${REOPENED(b)}개`)
  check('keep 의 돌려주는 글에 todo 로 다시 열 때 이미 이어받았다는 사실', b.toolText('keep').includes('todo 로 다시 열 때 이미 이어받았다.'), b.toolText('keep'))
})

await part('todo 로 다시 연 사이 계획 담당이 낸 계획은 그 번호로 일지 파일에 적힘', async () => {
  const b = await brain('todo사이계획')
  await keptWithPlan(b, '시험으로 꾸민 일 하기')
  await idleStop(b)
  const before = planned(b)
  await b.say(`계속해 ${TODO_NOW} ⟦계획 {"done":["시험으로 그 사이 한 것"],"again_sec":600}⟧`)
  await b.until('그 사이 계획', () => planned(b) > before)
  const saved = journalOf(b)
  check('계획이 [1] 번호로 일지 파일에 적힘', saved?.todo === 1 && JSON.stringify(saved?.done).includes('시험으로 그 사이 한 것'), JSON.stringify(saved))
})

await part('계획 담당이 다른 일로 먼저 살핀 뒤에도 todo 로 다시 연 일이 계속하는 일로 보임(번호 함수가 지금 값을 읽음)', async () => {
  const b = await brain('todo번호함수')
  // 계획 담당의 첫 살피기를 계속하는 일이 없는 일로 낸다(act 로 깸). 계획 담당의 도구 묶음은 이때 한 번 만들어져 그때 받은 번호 함수를 붙든다.
  await b.say(`메모 하나 ⟦act ${ACT}⟧ ⟦계획 {"now":["시험으로 꾸민 다른 일"],"again_sec":600}⟧`)
  await b.until('첫 살피기의 계획', () => planned(b) === 1)
  await keptWithPlan(b, '시험으로 꾸민 일 하기')
  await idleStop(b)
  await b.say(`계속해 ${TODO_NOW} ⟦계획 {"quiet":true}⟧`)
  await b.until('다시 연 뒤의 계획', () => planned(b) === 3)
  const quiet = b.taps().filter((t) => t.role === 'planner' && t.tool === 'plan').at(-1)?.text ?? ''
  check('todo 로 다시 연 뒤 계획 담당의 "계획할 것 없음" 이 거절됨(첫 살피기 때의 값이 아니라 지금 값)', quiet.includes('계속하는 일이라 계획을 그만둘 수 없다'), quiet)
})

await part('todo 로 다른 목표와 함께 다시 열면 이어받지 않고, 뒤이은 keep 은 다시 부르지 않음', async () => {
  const b = await brain('todo목표')
  await keptWithPlan(b, '시험으로 꾸민 일 하기')
  await idleStop(b)
  await b.say(`다른 걸로 해 ⟦todo {"items":[{"id":1,"what":"시험으로 꾸민 다른 목표 하기","state":"now"}]}⟧ ⟦keep {"id":1}⟧ ⟦reflex ${PRESS}⟧`)
  check('이어받지 않음(이어받음 줄 없음)과 사실 줄의 첫 계획 없음', REOPENED(b) === 0 && b.toolText('todo').includes(`${OPENED} 첫 계획이 아직 없고 계획 담당이 살피고 있다.`), b.toolText('todo').slice(-300))
  check('뒤이은 keep 의 글에 todo 로 다시 열 때 첫 계획이 없었다는 사실', b.toolText('keep').includes('todo 로 다시 열 때 첫 계획이 없었다.'), b.toolText('keep'))
  check('첫 누르는 규칙은 돌려보내짐', b.calls('reflex') === 0 && b.toolText('reflex').includes(RETURNED), b.toolText('reflex'))
})

await part('준비 중이던 일지면 todo 로 다시 열어도 이어받지 않음', async () => {
  const b = await brain('todo준비중')
  await keptWithPlan(b, '시험으로 꾸민 일 하기', ',"preparing":true')
  await idleStop(b)
  await b.say(`계속해 ${TODO_NOW} ⟦reflex ${PRESS}⟧`)
  check('이어받을 계획 없음 줄과 돌려보냄', b.errors.includes('번호로 다시 연 계속하는 일 1: 이어받을 계획 없음') && b.toolText('reflex').includes(RETURNED), b.toolText('reflex'))
})

await part('todo 로 다시 열기가 일어나지 않는 때', async () => {
  // 계속하는 일이 아니었던 멈춘 할 일
  const a = await brain('todo보통')
  await a.say('⟦todo {"items":[{"what":"시험으로 꾸민 보통 일","state":"paused"}]}⟧')
  await a.say(`다시 ${TODO_NOW}`)
  check('계속하는 일이 아니었던 멈춘 할 일을 하는 중으로: 다시 열기 없음', REOPENED(a) === 0 && !a.errors.some((l) => l.startsWith('번호로 다시 연')) && !a.toolText('todo').includes('을 다시 열었다'), a.toolText('todo'))
  a.stop()
  // 차례를 기다림(later)으로
  const b = await brain('todo나중')
  await keptWithPlan(b, '시험으로 꾸민 일 하기')
  await idleStop(b)
  await b.say('나중에 ⟦todo {"items":[{"id":1,"state":"later"}]}⟧')
  check('멈춘 계속하는 일을 차례를 기다림으로: 다시 열기 없음', REOPENED(b) === 0 && !b.toolText('todo').includes('을 다시 열었다'), b.toolText('todo'))
  b.stop()
  // 다른 계속하는 일이 도는 중
  const c = await brain('todo다른keep')
  await keptWithPlan(c, '시험으로 꾸민 일 하기')
  await idleStop(c)
  await c.say(`새 일 ${KEEP('시험으로 꾸민 다른 일 하기')}`)
  await c.say(`앞의 것도 ${TODO_NOW}`)
  check('다른 계속하는 일이 도는 중이면 다시 열기 없음(도는 일의 일지를 바꾸지 않음)', REOPENED(c) === 0 && !c.toolText('todo').includes('을 다시 열었다'), c.toolText('todo'))
  c.stop()
  // 계속하는 중인 일을 하는 중으로: 지금처럼 끝내기 물음이 섬
  const d = await brain('todo도는일')
  await d.say(`400점 넘을 때까지 해 줘 ${GOAL}`)
  await d.say(`이제 그냥 해 ${TODO_NOW}`)
  check('계속하는 중인 일을 하는 중으로 바꾸면 끝내기 물음이 섬(지금과 같음)', asks(d).length === 1 && REOPENED(d) === 0, `물음 ${asks(d).length}번`)
})

await part('다음 사용자 말 차례에는 적어 둔 번호가 지워져 keep 이 지금처럼 판정됨', async () => {
  const b = await brain('todo지움')
  await keptWithPlan(b, '시험으로 꾸민 일 하기')
  await idleStop(b)
  await b.say(`계속해 ${TODO_NOW}`)
  await b.say('계속 반복해 ⟦keep {"id":1}⟧')
  check('다음 차례의 keep 은 다시 판정함(이어받음 줄 둘)', REOPENED(b) === 2 && !b.toolText('keep').includes('todo 로 다시 열 때'), `이어받음 줄 ${REOPENED(b)}개, ${b.toolText('keep')}`)
})

// ---- 정지 뒤 목소리(항목 2 덧, 설계 stop-voice-design.md) ----
// 꾸민 앱이 말마다 지금 일의 기준 번호(base)와 기준별 목소리 사실(heard)을 싣는다. 마이크 말은 표(빈 표 포함), 글 칸은 'typed', 앱 소식은 없음.

const MIC = (heard: Record<string, string>, base?: number) => ({ spoken: true, extra: { heard, ...(base !== undefined && { base }) } })
const TYPED = (base?: number) => ({ extra: { heard: 'typed', ...(base !== undefined && { base }) } })
const NOTOPEN = '다시 열지 않았다'
/** 기준 1 로 계속하는 일 [1] 을 시키고 기준 1 로 멈춘 두뇌. */
async function boundBrain(name: string) {
  const b = await brain(name)
  await b.say(`일 해 줘 ${KEEP('시험으로 꾸민 일 하기')}`, TYPED(1))
  b.write({ t: 'interrupt', base: 1 })
  await b.sleep(200)
  return b
}

await part('정지 뒤 마지막 분명한 목소리가 다름이면 keep 번호로 다시 열지 않음(가릴 수 없는 말이 덮지 않음)', async () => {
  const b = await boundBrain('목소리막음')
  await b.say('빨리 잡아.', MIC({ 1: 'other' }))
  check('목소리 사실은 기록에만 남고 비서 본문에는 싣지 않음', b.errors.some((l) => l.startsWith('정지 뒤 목소리 사실:')) && !b.roleTexts('assistant').some((t) => t.includes('(목소리:')))
  await b.say('어 그래. ⟦keep {"id":1}⟧', MIC({ 1: 'unsure' }))
  const text = b.toolText('keep')
  check('keep 번호의 다시 열기가 막히고 그 까닭(마지막 분명한 목소리)이 돌아옴', text.includes(NOTOPEN) && text.includes('"빨리 잡아."') && text.includes('그보다 짧은 말과 여러 목소리가 섞인 덩어리는 이 판정을 바꾸지 않는다') && text.includes('글 칸이나 알약의 이어 하기 단추로 넣은 말이 오면 열린다'), text)
  check('막았으면 이어받기를 부르지 않음', !b.errors.some((l) => l.startsWith('번호로 다시 연 계속하는 일 1')))
  const list = await listOf(b)
  check('막힌 일은 멈춤 그대로', list.includes('[1] 멈춤'), list)
})

await part('정지 뒤 다름이면 todo 의 now·later 도 막고 그 부름의 다른 항목도 적지 않음, 끝내기 물음 없음', async () => {
  const b = await brain('목소리todo')
  await b.say(`일 해 줘 ${KEEP('시험으로 꾸민 일 하기')} ⟦todo {"items":[{"what":"시험으로 둘째 일","state":"now"}]}⟧`, TYPED(1))
  b.write({ t: 'interrupt', base: 1 })
  await b.sleep(200)
  await b.say('빨리 잡아.', MIC({ 1: 'other' }))
  await b.say('⟦todo {"items":[{"id":1,"state":"now"},{"id":2,"state":"later"},{"what":"시험으로 셋째 일","state":"later"}]}⟧', MIC({ 1: 'unsure' }))
  const text = b.toolText('todo')
  check('now 와 later 둘 다 막힘', text.includes(`[1] '시험으로 꾸민 일 하기' 은 ${NOTOPEN}`) && text.includes(`[2] '시험으로 둘째 일' 은 ${NOTOPEN}`) && text.includes('이 부름의 다른 항목도 적지 않았다'), text)
  check('막힌 부름에는 끝내기 물음이 없음', asks(b).length === 0, `물음 ${asks(b).length}번`)
  const list = await listOf(b)
  check('막힌 부름의 어느 항목도 적히지 않음', list.includes('[1] 멈춤') && list.includes('[2] 멈춤') && !list.includes('시험으로 셋째 일'), list)
  await b.say('⟦todo {"items":[{"id":2,"state":"later"}]}⟧', MIC({ 1: 'unsure' }))
  check('later 하나만 적어도 막힘', b.toolText('todo').includes(NOTOPEN), b.toolText('todo'))
})

await part('마지막 분명한 목소리: 같음·글 칸이면 열리고, 앱 소식은 바꾸지 않고, 표에 번호가 없으면 풀림, 멈춤 낱말의 다름은 다름', async () => {
  const opens = async (name: string, then: (b: Brain) => Promise<void>) => {
    const b = await boundBrain(name)
    await b.say('빨리 잡아.', MIC({ 1: 'other' }))
    await then(b)
    await b.say('⟦keep {"id":1}⟧', MIC({ 1: 'unsure' }))
    const open = !b.toolText('keep').includes(NOTOPEN)
    b.stop()
    return open
  }
  check('다름 뒤 같음이면 열림', await opens('같음', (b) => b.say('다시 시작해 줘', MIC({ 1: 'known' })).then(() => {})))
  check('다름 뒤 글 칸이면 열림', await opens('글칸', (b) => b.say('계속해', TYPED()).then(() => {})))
  check('다름 뒤 앱 소식은 바꾸지 않아 막힘', !(await opens('앱소식', (b) => b.say('[앱 알림] 시험으로 꾸민 소식', { fromApp: true }).then(() => {}))))
  check('다름 뒤 표에 그 번호가 없는 마이크 말(빈 표)이면 풀려 열림', await opens('빈표', (b) => b.say('음', MIC({})).then(() => {})))
  const h = await boundBrain('멈춤낱말')
  await h.say('그만해', { halted: true, extra: { heard: { 1: 'other' } } })
  await h.say('⟦keep {"id":1}⟧', MIC({ 1: 'unsure' }))
  check('멈춤 낱말 말의 다름도 다름으로 적혀 막힘(글 칸으로 읽지 않음)', h.toolText('keep').includes(NOTOPEN), h.toolText('keep'))
})

await part('정지 뒤 목소리로 막지 않는 것', async () => {
  const a = await boundBrain('가릴수없음만')
  await a.say('어 그래. ⟦keep {"id":1}⟧', MIC({ 1: 'unsure' }))
  check('가릴 수 없는 말만 온 일은 열림', !a.toolText('keep').includes(NOTOPEN) && a.errors.some((l) => l.startsWith('번호로 다시 연 계속하는 일 1')), a.toolText('keep'))
  a.stop()
  const n = await brain('기준없음')
  await n.say(`일 해 줘 ${KEEP('시험으로 꾸민 일 하기')}`, TYPED())
  n.write({ t: 'interrupt' })
  await n.sleep(200)
  await n.say('빨리 잡아. ⟦keep {"id":1}⟧', MIC({}))
  check('기준 번호 없이 멈춘 일은 묶이지 않아 열림', !n.toolText('keep').includes(NOTOPEN), n.toolText('keep'))
  n.stop()
  const b = await boundBrain('새일')
  await b.say('빨리 잡아.', MIC({ 1: 'other' }))
  await b.say(`메모장 열어 줘 ${KEEP('시험으로 꾸민 새 일 하기')}`, MIC({ 1: 'other' }))
  const fresh = await listOf(b)
  check('번호 없는 새 keep 은 막지 않음(새 계속하는 일이 목록에 섬)', fresh.includes('멈출 때까지 계속하는 중: 시험으로 꾸민 새 일 하기') && !b.toolText('keep').includes(NOTOPEN), fresh)
  await b.say('끝났어 ⟦todo {"items":[{"id":1,"state":"done"}]}⟧', MIC({ 1: 'other' }))
  check('멈춘 일을 완료로 적는 것은 막지 않음', b.toolText('todo').includes('[1] 완료'), b.toolText('todo'))
})

// 리뷰(d27a9aa) 6절의 덧 판: 비서가 todo 로 멈추거나 취소한 일, 기준 없는 정지.
await part('비서가 todo 로 멈추거나 취소한 일도 그때 사용자 말의 기준으로 묶이고, 기준 없는 정지에 앞 기준이 남지 않음', async () => {
  const p = await brain('리뷰비서멈춤')
  await p.say(`일 해 줘 ${KEEP('시험으로 꾸민 일 하기')}`, MIC({}, 1))
  await p.say('그만해 ⟦todo {"items":[{"id":1,"state":"paused"}]}⟧', { halted: true, extra: { heard: { 1: 'unsure' }, base: 1 } })
  await p.say('빨리 잡아.', MIC({ 1: 'other' }))
  await p.say('어 그래. ⟦keep {"id":1}⟧', MIC({ 1: 'unsure' }))
  check('멈춤 낱말 뒤 비서가 todo paused 로 멈춘 일도 막힘', p.toolText('keep').includes(NOTOPEN), p.toolText('keep'))
  p.stop()
  const c = await brain('리뷰취소')
  await c.say(`일 해 줘 ${KEEP('시험으로 꾸민 일 하기')}`, MIC({}, 1))
  await c.say('그거 취소해 ⟦todo {"items":[{"id":1,"state":"cancelled"}]}⟧', MIC({ 1: 'known' }, 1))
  await c.say('빨리 잡아.', MIC({ 1: 'other' }))
  await c.say('어 그래. ⟦todo {"items":[{"id":1,"state":"now"}]}⟧', MIC({ 1: 'unsure' }))
  check('취소된 일을 todo now 로 살리는 것도 막힘', c.toolText('todo').includes(NOTOPEN), c.toolText('todo'))
  c.stop()
  const s = await brain('리뷰낡은기준')
  await s.say(`일 해 줘 ${KEEP('시험으로 꾸민 일 하기')}`, MIC({}, 1))
  s.write({ t: 'interrupt', base: 1 })
  await s.sleep(200)
  await s.say('글로 시킨 일 ⟦todo {"items":[{"what":"시험으로 글로 시킨 일","state":"now"}]}⟧', TYPED())
  s.write({ t: 'interrupt' })
  await s.sleep(200)
  await s.say('빨리 잡아.', MIC({ 1: 'other' }))
  await s.say('⟦todo {"items":[{"id":2,"state":"now"}]}⟧', MIC({ 1: 'unsure' }))
  check('기준 번호 없이 멈춘 글 칸 일은 앞 일의 기준에 묶이지 않아 열림', !s.toolText('todo').includes(NOTOPEN), s.toolText('todo'))
})


await part('멈춤 대기 사이에 들어온 다른 목소리 말의 사실도 남음, 막기는 끝내기 물음보다 먼저', async () => {
  // 정지 단추로 묶인 일 [1] 이 있는 채, 다른 일을 하는 차례 중 멈춤 낱말 → 그 차례가 끝나기를 기다리는 사이 다른 목소리 말.
  const b = await boundBrain('멈춤대기')
  await b.say('메모 써 줘 ⟦글대기⟧', { ...MIC({ 1: 'unsure' }, 1), hold: true })
  b.write({ t: 'user', text: '그만', screen, fromApp: false, halted: true, heard: { 1: 'unsure' }, base: 1 })
  b.write({ t: 'user', text: '빨리 잡아.', screen, fromApp: false, heard: { 1: 'other' }, base: 1 })
  await b.until('멈춤 대기가 끝남', () => b.out().some((m) => m.t === 'halted'))
  await b.sleep(500)
  await b.say('어 그래. ⟦keep {"id":1}⟧', MIC({ 1: 'unsure' }))
  check('멈춤 대기로 미룬 다른 목소리 말의 다름이 적혀 짧은 말로 열리지 않음', b.toolText('keep').includes(NOTOPEN), b.toolText('keep'))
  b.stop()
  // 계속하는 일 [2] 가 도는 중에, 그 일을 끝내며 다름이 적힌 멈춘 일 [1] 을 살리는 todo.
  const c = await boundBrain('물음앞')
  await c.say('빨리 잡아.', MIC({ 1: 'other' }))
  await c.say(`새 일 ${KEEP('시험으로 꾸민 둘째 일 하기')}`, MIC({ 1: 'other' }, 1))
  await c.say('⟦todo {"items":[{"id":2,"state":"done"},{"id":1,"state":"now"}]}⟧', MIC({ 1: 'unsure' }, 1))
  check('막기를 끝내기 물음보다 먼저 봄(물음 없이 막힘)', c.toolText('todo').includes(NOTOPEN) && asks(c).length === 0, `물음 ${asks(c).length}번, ${c.toolText('todo').slice(0, 120)}`)
})

await part('허락된 다시 열기 뒤 묶음이 풀리고 다시 멈추면 새 기준으로, 이미 묶인 일은 다시 멈춰도 앞 묶음 그대로', async () => {
  const b = await boundBrain('다시묶음')
  b.write({ t: 'interrupt', base: 2 })
  await b.sleep(200)
  await b.say('빨리 잡아.', MIC({ 1: 'other', 2: 'known' }))
  await b.say('⟦keep {"id":1}⟧', MIC({ 1: 'unsure', 2: 'unsure' }))
  check('이미 묶인 일은 다시 멈춰도 앞 기준(1)으로 막힘', b.toolText('keep').includes(NOTOPEN), b.toolText('keep'))
  await b.say('다시 시작해 줘 ⟦keep {"id":1}⟧', MIC({ 1: 'known', 2: 'known' }))
  check('같음이면 열림', !b.toolText('keep').includes(NOTOPEN), b.toolText('keep'))
  b.write({ t: 'interrupt', base: 2 })
  await b.sleep(200)
  await b.say('빨리 잡아.', MIC({ 1: 'known', 2: 'other' }))
  await b.say('⟦keep {"id":1}⟧', MIC({ 1: 'unsure', 2: 'unsure' }))
  check('다시 멈추면 그때의 기준(2)으로 새로 묶여 막힘', b.toolText('keep').includes(NOTOPEN), b.toolText('keep'))
})

// ---- 정지 전에 시각이 된 일정 ----

const entry = (id: number, at: number) => ({ id, what: `시험으로 꾸민 일정 ${id}`, at, repeat: 'none', level: 'normal', allowed: '', made: at - 60_000 })

await part('정지 전 시각 일정: 묶고, 다른 앱 글은 통과, 막힌 동안 다시 알리지 않음, 풀릴 때 사실 줄과 함께 다시 알림', async () => {
  const b = await brain('묶음', { schedule: [entry(1, Date.now() - 120_000)] })
  await b.until('일정 알림', () => b.dues(1).length === 1)
  const first = b.dues(1)[0]!
  await b.interrupt(false)
  await b.sleep(200)
  b.write({ t: 'began', id: 1 })
  await b.sleep(300)
  check('막힌 동안 시작한 정지 전 일정은 소모하지 않음(일정 파일에 남음)', b.schedule().some((e) => e.id === 1), JSON.stringify(b.schedule()))
  await b.say(`[앱 알림] 시험으로 꾸민 다른 소식 ⟦act ${ACT}⟧`, { fromApp: true })
  check('그 일정 글이 아닌 다른 앱 글은 버리지 않음', b.roleTexts('assistant').some((t) => t.includes('시험으로 꾸민 다른 소식')))
  check('묶은 일정의 시작으로는 풀리지 않음(act 막힘)', b.calls('act') === 0 && b.toolText('act').includes(BLOCKED), b.toolText('act'))
  await b.sleep(3500)
  check('막힌 동안에는 묶은 일정을 다시 알리지 않음', b.dues(1).length === 1, `알림 ${b.dues(1).length}번`)
  await b.say(`새로 시킬게 ⟦act ${ACT}⟧`)
  check('정지 뒤 사용자 말로 풀려 act 가 앱에 감', b.calls('act') === 1, `act 요청 ${b.calls('act')}개`)
  await b.until('묶은 일정을 다시 알림', () => b.dues(1).length === 2, 4500)
  const again = b.dues(1)[1]!
  check('다시 알리는 일정 글에 원래 시각과 정지 때문에 미뤄졌다는 사실 줄이 있음', again !== first && again.includes('원래') && again.includes('멈춘 동안'), again)
  const late = await b.say(first, { fromApp: true, dropped: true })
  check('풀린 뒤 늦게 온 옛 일정 글은 비서에게 넘기지 않음', late === '' && b.out().filter((m) => m.t === 'idle').length > 0)
  b.write({ t: 'began', id: 1 })
  await b.sleep(300)
  check('다시 알린 일정이 시작되면 소모됨', !b.schedule().some((e) => e.id === 1), JSON.stringify(b.schedule()))
  const body = await b.say(again, { fromApp: true })
  check('다시 알린 일정 글은 비서에게 감', body.includes('멈춘 동안'))
})

await part('묶인 한가할 때 되풀이 일정이 풀릴 때 5분 넘게 늦었어도 다시 알림', async () => {
  // 5분에서 2.5초 모자라게 늦은 일정: 두뇌가 뜨자마자 알리고, 묶인 사이에 5분을 넘긴다.
  const b = await brain('한가되풀이', { schedule: [{ ...entry(1, Date.now() - 5 * 60_000 + 2500), repeat: 'daily', level: 'idle' }] })
  await b.until('일정 알림', () => b.dues(1).length === 1)
  await b.interrupt(false)
  await b.sleep(200)
  b.write({ t: 'began', id: 1 })
  await b.sleep(3000)
  await b.say('새로 시킬게')
  await b.until('묶은 일정을 다시 알림', () => b.dues(1).length === 2, 4500)
  check('5분 넘게 늦었어도 미뤄진 일정은 건너뛰지 않고 사실 줄과 함께 다시 알림', b.dues(1)[1]?.includes('멈춘 동안') === true, b.dues(1)[1])
})

await part('묶여 시작하지 않은 일정의 미리 허락한 범위', async () => {
  const b = await brain('허락범위', { schedule: [{ ...entry(1, Date.now() - 120_000), allowed: '시험으로 꾸민 범위: 임시 파일 지우기' }] })
  await b.until('일정 알림', () => b.dues(1).length === 1)
  await b.interrupt(false)
  await b.sleep(200)
  b.write({ t: 'began', id: 1 })
  await b.sleep(200)
  const asked = () => b.roleTexts('advisor').filter((t) => t.startsWith('[미리 허락]')).length
  const answers = () => b.out().filter((m) => m.t === 'permitted')
  b.write({ t: 'permit', what: '시험으로 꾸민 동작', allowed: '시험으로 꾸민 범위: 임시 파일 지우기' })
  await b.until('미리 허락 답', () => answers().length === 1)
  check('묶여 시작하지 않은 일정의 범위로 온 물음은 감독에게 묻지 않고 범위 밖으로 답함', answers()[0]!.ok === false && asked() === 0, `답 ${JSON.stringify(answers()[0])}, 감독에게 물음 ${asked()}번`)
  b.write({ t: 'permit', what: '시험으로 꾸민 동작', allowed: '다른 범위' })
  await b.until('두 번째 미리 허락 답', () => answers().length === 2)
  check('다른 범위의 물음은 그대로 감독에게 감', asked() === 1, `감독에게 물음 ${asked()}번`)
  await b.say('새로 시킬게')
  await b.until('묶은 일정을 다시 알림', () => b.dues(1).length === 2, 4500)
  b.write({ t: 'permit', what: '시험으로 꾸민 동작', allowed: '시험으로 꾸민 범위: 임시 파일 지우기' })
  await b.until('세 번째 미리 허락 답', () => answers().length === 3)
  check('풀려 다시 알렸어도 실제로 다시 시작하기 전에는 그 범위를 쓰지 않음', answers()[2]!.ok === false && asked() === 1, `감독에게 물음 ${asked()}번`)
  b.write({ t: 'began', id: 1 })
  await b.sleep(300)
  b.write({ t: 'permit', what: '시험으로 꾸민 동작', allowed: '시험으로 꾸민 범위: 임시 파일 지우기' })
  await b.until('네 번째 미리 허락 답', () => answers().length === 4)
  check('그 일정이 실제로 다시 시작한 뒤에는 원래대로 감독에게 물음', asked() === 2, `감독에게 물음 ${asked()}번`)
})

await part('정지 전 시각 일정의 글이 막힌 동안 옴', async () => {
  const b = await brain('묶음글', { schedule: [entry(1, Date.now() - 120_000)] })
  await b.until('일정 알림', () => b.dues(1).length === 1)
  await b.interrupt(false)
  await b.sleep(200)
  b.write({ t: 'began', id: 1 })
  await b.sleep(200)
  const got = await b.say(b.dues(1)[0]!, { fromApp: true, dropped: true })
  check('묶은 일정의 그 글은 비서에게 넘기지 않고 쉬는 것으로 돌림', got === '')
})

await part('정지 뒤 시각 일정은 묶지 않음', async () => {
  const b = await brain('뒤일정', { schedule: [entry(1, Date.now() + 1500)] })
  await b.interrupt(false)
  await b.until('일정 알림', () => b.dues(1).length === 1, 5000)
  b.write({ t: 'began', id: 1 })
  await b.sleep(300)
  check('정지 뒤 시각 일정의 시작은 소모됨', !b.schedule().some((e) => e.id === 1), JSON.stringify(b.schedule()))
  await b.say(`[앱 알림] 시험으로 꾸민 소식 ⟦act ${ACT}⟧`, { fromApp: true })
  check('정지 뒤 시각 일정의 시작으로 풀려 act 가 앱에 감', b.calls('act') === 1, `act 요청 ${b.calls('act')}개`)
})

await part('묶인 일정이 있는 채로 두뇌가 다시 뜸', async () => {
  const b = await brain('다시뜸', { schedule: [entry(1, Date.now() - 120_000)] })
  await b.until('일정 알림', () => b.dues(1).length === 1)
  await b.interrupt(false)
  await b.sleep(200)
  b.write({ t: 'began', id: 1 })
  await b.sleep(300)
  b.stop()
  const c = await brain('다시뜸', { home: b.home })
  await c.until('새 두뇌의 일정 알림', () => c.dues(1).length === 1)
  check('새 두뇌가 그 일정을 늦은 일정으로 다시 알림(사실 줄 없음)', !c.dues(1)[0]!.includes('멈춘 동안'), c.dues(1)[0])
})

// ---- 조작이 멈춘 구간의 활동 알림(doing) ----
// 두뇌가 지금 맨 앞의 활동 하나를 종류로 알리고(바뀔 때만), 조작이 나가거나 차례가 끝나면 빈 것으로 지우는지 본다.

const PLANNED = '⟦계획 {"now":["시험으로 꾸민 할 것"],"again_sec":600}⟧'
const seq = (b: Brain) => JSON.stringify(b.doings())

await part('활동: 판정하는 동안 review 가 나가고 판정이 끝나면 빠짐', async () => {
  const b = await brain('활동판정')
  await b.say(`일 해 줘 ⟦판정 act ${ACT}⟧ ⟦판정느림⟧ ${PLANNED}`)
  await b.until('활동이 비워짐', () => b.doing() === '', 3000)
  const out = b.out()
  const review = out.findIndex((m) => m.t === 'doing' && m.what === 'review')
  const look = out.findIndex((m, i) => i > review && m.t === 'call' && m.name === 'look')
  const idle = out.findIndex((m) => m.t === 'idle')
  const after = out.findIndex((m, i) => i > review && m.t === 'doing' && m.what !== 'review')
  check('review 가 감독의 look 요청보다 먼저 나가고 그 요청 때 맨 앞임', review >= 0 && look > review && b.doingBefore(look) === 'review', seq(b))
  check('review 에 누구(advisor)가 실림', review >= 0 && out[review]!.who === 'advisor', JSON.stringify(out[review]))
  check('판정이 끝나면 차례가 끝나기(idle) 전에 review 가 빠짐', review >= 0 && after > look && after < idle, seq(b))
  check('판정 차례의 활동이 생각 → 조작(빈 것) → 생각 → 검토 → 생각 → 빈 것 차례로 나감', seq(b) === JSON.stringify(['think', '', 'think', 'review', 'think', '']), seq(b))
})

await part('활동: 조작과 조작 사이의 생각', async () => {
  const b = await brain('활동사이')
  await b.say(`일 해 줘 ⟦act ${ACT}⟧⟦sleep {"ms":300}⟧⟦act ${ACT}⟧ ${PLANNED}`)
  await b.until('활동이 비워짐', () => b.doing() === '', 3000)
  const out = b.out()
  const acts = out.flatMap((m, i) => (m.t === 'call' && m.name === 'act' ? [i] : []))
  const peek = out.findIndex((m) => m.t === 'call' && m.name === 'peek')
  const first = out.slice(0, acts[0] ?? 0).filter((m) => m.t === 'doing').map((m) => m.what)
  check('첫 조작 앞에 think 가 나가고, 조작 요청 바로 앞의 활동은 빈 것', acts.length === 2 && JSON.stringify(first) === JSON.stringify(['think', '']), `조작 ${acts.length}번, 첫 조작 앞 ${JSON.stringify(first)}`)
  check('비서의 조작 요청마다 바로 앞 줄이 빈 활동', acts.length === 2 && acts.every((i) => out[i - 1]?.t === 'doing' && out[i - 1]!.what === ''), JSON.stringify(acts.map((i) => out[i - 1])))
  check('계획 담당의 peek 요청 앞은 빈 것이 아님(비서의 조작이 아니므로 지우지 않음)', peek > 0 && b.doingBefore(peek) === 'think', `peek 앞 ${b.doingBefore(peek)}`)
  check('think 에 누구(assistant)가 실림', out.some((m) => m.t === 'doing' && m.what === 'think' && m.who === 'assistant'), seq(b))
  check('결과가 돌아오면 다시 think, 차례가 끝나면 빈 것(차례가 열린 동안 계획 담당은 맨 앞에 안 나옴)', seq(b) === JSON.stringify(['think', '', 'think', '', 'think', '']), seq(b))
})

await part('활동: 계획 담당은 차례가 끝난 뒤에만 맨 앞에 나옴', async () => {
  const b = await brain('활동겹침')
  await b.say(`일 해 줘 ⟦판정 act ${ACT}⟧ ⟦판정느림⟧ ⟦계획느림 {"now":["시험으로 꾸민 할 것"],"again_sec":600}⟧`)
  const out = b.out()
  const look = out.findIndex((m) => m.t === 'call' && m.name === 'look')
  const plan = out.findIndex((m) => m.t === 'doing' && m.what === 'plan')
  check('판정 중에는 뒤에서 계획 담당이 돌아도 think·plan 이 아니라 review', look > 0 && b.doingBefore(look) === 'review', `look 앞 ${b.doingBefore(look)}`)
  check('차례가 열린 동안 plan 은 나가지 않고, 차례가 끝난 뒤 아직 도는 계획 담당이 plan 으로 나옴', seq(b) === JSON.stringify(['think', '', 'think', 'review', 'think', 'plan']), seq(b))
  check('plan 에 누구(planner)가 실림', plan >= 0 && out[plan]!.who === 'planner', JSON.stringify(out[plan]))
  await b.until('계획 담당이 적음', () => b.out().some((m) => m.t === 'step' && String(m.text).startsWith('계획:')), 4000)
  await b.sleep(200)
  check('계획 담당이 끝나면 빈 것', seq(b) === JSON.stringify(['think', '', 'think', 'review', 'think', 'plan', '']), seq(b))
})

await part('활동: 판정 도중 정지', async () => {
  const b = await brain('활동정지')
  await b.say(`일 해 줘 ⟦판정대기 act ${ACT}⟧ ⟦판정느림⟧ ${PLANNED}`, { hold: true })
  await b.until('판정 활동이 나감', () => b.doing() === 'review')
  // 감독이 화면을 보는 요청(look)까지 나간 뒤에 센다.
  await b.until('감독이 판정을 받음', () => b.roleTexts('advisor').some((t) => /^\[판정\]$/m.test(t)))
  const before = b.out().filter((m) => m.t === 'call').length
  await b.interrupt()
  await b.sleep(200)
  check('정지 뒤 앱으로 나간 조작 요청 0', b.out().filter((m) => m.t === 'call').length === before, `정지 앞 ${before}개, 지금 ${b.out().filter((m) => m.t === 'call').length}개`)
  check('멈춘 차례가 끝나면 활동이 남지 않음(마지막이 빈 것)', b.doings().includes('review') && b.doing() === '', seq(b))
})

for (const [name, said, seen] of [
  ['빈 판정', `일 해 줘 ⟦판정 act ${ACT}⟧ ⟦판정없음⟧ ${PLANNED}`, 'review'],
  ['판정 뒤 오류', `일 해 줘 ⟦판정오류 act ${ACT}⟧ ${PLANNED}`, 'review'],
  ['차례가 오류로 끝남', '일 해 줘 ⟦대기오류⟧', 'think'],
] as const) {
  await part(`활동: ${name}에도 끝이 빠지지 않음`, async () => {
    const b = await brain('활동끝')
    if (seen === 'think') {
      await b.say(said, { hold: true })
      await b.until('생각 활동이 나감', () => b.doing() === 'think')
      await b.interrupt()
    } else await b.say(said)
    await b.sleep(300)
    check(`${name}: ${seen} 이 나갔고 마지막 활동은 빈 것`, b.doings().includes(seen) && b.doing() === '', seq(b))
  })
}

await part('활동: 상담은 consult 로, 웹 조사는 search 로, 미리 허락 판단은 permit 으로 나감', async () => {
  const b = await brain('활동감싸기')
  await b.say('도와줘 ⟦consult {"question":"시험으로 꾸민 물음"}⟧')
  const out = b.out()
  const look = out.findIndex((m) => m.t === 'call' && m.name === 'look')
  check('consult 가 감독의 look 요청보다 먼저 나가고 답이 오면 빠짐', look > 0 && b.doingBefore(look) === 'consult' && seq(b) === JSON.stringify(['think', 'consult', 'think', '']), seq(b))
  check('consult 에 누구(advisor)가 실림', out.some((m) => m.t === 'doing' && m.what === 'consult' && m.who === 'advisor'), seq(b))
  const from = b.doings().length
  await b.say('찾아봐 ⟦web {"query":"시험으로 꾸민 검색","ms":200}⟧⟦web {"query":"시험으로 꾸민 둘째 검색","ms":100,"post":false}⟧⟦look {}⟧')
  check('비서의 웹 조사는 뒤 훅에서 끝나고, 뒤 훅이 안 와도 다음 조작이 나갈 때 닫힘', JSON.stringify(b.doings().slice(from)) === JSON.stringify(['think', 'search', 'think', 'search', '', 'think', '']), JSON.stringify(b.doings().slice(from)))
  check('비서의 search 에 누구(assistant)가 실림', b.out().some((m) => m.t === 'doing' && m.what === 'search' && m.who === 'assistant'), seq(b))
  const then = b.doings().length
  b.write({ t: 'permit', what: '시험으로 꾸민 동작', allowed: '시험으로 꾸민 범위' })
  await b.until('미리 허락 판단이 돌아옴', () => b.out().some((m) => m.t === 'permitted'))
  await b.sleep(100)
  const last = b.out().findLastIndex((m) => m.t === 'permitted')
  check('미리 허락 판단 동안 permit 이 나가고 답이 나갈 때에는 빠져 있음', JSON.stringify(b.doings().slice(then)) === JSON.stringify(['permit', '']) && b.doingBefore(last) === '', JSON.stringify(b.doings().slice(then)))
})

await part('활동: 인수인계는 차례가 끝난 뒤 시작해도 지워지지 않고 handoff 로 나감', async () => {
  const b = await brain('활동인수인계', { env: { LIPSYNC_MAX_IMAGES: '1' } })
  await b.say('이거 해 줘', { image: true })
  await b.until('인수인계 활동이 나감', () => b.doing() === 'handoff', 3000)
  const out = b.out()
  const idle = out.findIndex((m) => m.t === 'idle')
  const handoff = out.findIndex((m) => m.t === 'doing' && m.what === 'handoff')
  check('handoff 는 idle 뒤에 나가 남아 있음(차례 닫힘과 idle 허리띠에 지워지지 않음)', handoff > idle && idle > 0 && out[handoff]!.who === 'assistant', seq(b))
  await b.interrupt(false)
  await b.until('인수인계가 끝나 활동이 비워짐', () => b.doing() === '', 3000)
  check('인수인계가 끝나면 빈 것', b.doing() === '', seq(b))
})

await part('활동 장부(두뇌를 띄우지 않음): 겹침 차례와 빠진 끝', async () => {
  const a = await import('../src/activity.ts')
  const lines: { what: string; who?: string }[] = []
  a.sendWith((m) => { if (m.t === 'doing') lines.push(m) })
  const whats = () => lines.map((l) => l.what)
  const last = () => lines.at(-1)?.what ?? '(없음)'
  /** 그 일을 한 뒤 새로 나간 줄의 종류들. */
  const after = (run: () => void) => {
    const from = lines.length
    run()
    return JSON.stringify(whats().slice(from))
  }
  const same = (got: string, want: string[]) => got === JSON.stringify(want)

  let got = after(() => a.turnOpened())
  check('장부: 차례가 열리면 think', same(got, ['think']) && lines.at(-1)?.who === 'assistant', got)
  let plan = 0
  got = after(() => { plan = a.begin('planner', 'plan'); a.end(plan) })
  check('장부: 맨 앞이 안 바뀌면 줄이 안 나감(차례가 열린 동안의 계획 담당)', same(got, []), got)
  got = after(() => { a.opOut(); a.opBack() })
  check('장부: 비서의 조작이 나가면 빈 것, 돌아오면 think', same(got, ['', 'think']), got)

  let review = 0
  got = after(() => { review = a.begin('advisor', 'review'); a.searchBegan('advisor', '가') })
  check('장부: 판정 중 감독이 웹을 찾으면 search 가 맨 앞', same(got, ['review', 'search']) && lines.at(-1)?.who === 'advisor', got)
  got = after(() => a.end(review))
  check('장부: 감독의 search 가 뒤 훅 없이 남은 채 판정이 끝나면 함께 지워짐(search 로 돌아가지 않음)', same(got, ['think']), got)
  got = after(() => { a.end(review); a.end(review); a.searchEnded('advisor', '가') })
  check('장부: 끝을 여러 번 불러도 줄이 안 나감', same(got, []), got)

  got = after(() => { review = a.begin('advisor', 'review'); a.turnClosed() })
  check('장부: 판정이 열린 채 차례가 닫히면 빈 것(끊긴 차례의 판정이 남지 않음)', same(got, ['review', '']), got)
  let fresh = 0
  got = after(() => { a.end(review); a.turnOpened(); fresh = a.begin('advisor', 'review'); a.end(review) })
  check('장부: 늦게 온 옛 끝은 줄을 내지 않고 새 차례의 같은 종류를 지우지 않음', same(got, ['think', 'review']) && last() === 'review', got)
  got = after(() => { a.end(fresh); a.turnClosed() })
  check('장부: 새 판정이 끝나면 think, 차례가 닫히면 빈 것', same(got, ['think', '']), got)

  got = after(() => { a.turnOpened(); a.searchBegan('assistant', '나'); a.opOut(); a.opBack() })
  check('장부: 비서의 search 가 뒤 훅 없이 남으면 다음 조작이 나갈 때 닫힘', same(got, ['think', 'search', '', 'think']), got)
  got = after(() => { a.searchBegan('assistant', '다'); a.searchBegan('assistant', '라'); a.searchEnded('assistant', '다'); a.searchEnded('assistant', '라') })
  check('장부: 비서의 다음 앞 훅이 앞선 search 를 닫고, 옛 것의 늦은 끝은 새 것을 지우지 않음', same(got, ['search', 'think']), got)
  got = after(() => { a.searchBegan('assistant', '마'); a.turnClosed() })
  check('장부: 비서의 search 는 차례가 닫히면 지워짐', same(got, ['search', '']), got)

  let wrap = 0
  got = after(() => { wrap = a.begin('advisor', 'wrap'); a.turnClosed(); a.idled() })
  check('장부: 차례가 닫힌 뒤 시작한 wrap 은 닫힘과 허리띠에 지워지지 않음', same(got, ['wrap']), got)
  got = after(() => a.end(wrap))
  check('장부: wrap 은 제 끝으로 빠짐', same(got, ['']), got)

  let permit = 0
  got = after(() => { permit = a.begin('advisor', 'permit'); a.turnOpened(); a.turnClosed() })
  check('장부: permit 은 차례에 묶이지 않아 닫힘에 남음', same(got, ['permit']), got)
  got = after(() => a.end(permit))
  check('장부: permit 은 제 끝으로 빠짐', same(got, ['']), got)

  got = after(() => { plan = a.begin('planner', 'plan'); a.turnOpened(); review = a.begin('advisor', 'review'); a.searchBegan('planner', '바'); a.end(review); a.turnClosed() })
  check('장부: 뒤에서 도는 plan 은 차례가 닫혀 있을 때만 맨 앞, 계획 담당의 search 도 뒤에서 도는 것', same(got, ['plan', 'think', 'review', 'think', 'search']) && lines.at(-1)?.who === 'planner', got)
  got = after(() => a.end(plan))
  check('장부: 계획 살피기가 끝나면 계획 담당의 search 도 함께 지워짐', same(got, ['']), got)

  got = after(() => { a.turnOpened(true); a.turnOpened(true); a.turnOpened() })
  check('장부: 말을 받아 차례를 열 때는 맨 앞이 같아도 한 번 다시 보냄(차례 시작 알림에서는 다시 보내지 않음)', same(got, ['think', 'think']), got)

  let handoff = 0
  got = after(() => { a.turnClosed(); a.idled(); handoff = a.begin('assistant', 'handoff'); a.turnOpened(); a.idled() })
  check('장부: 닫힘 → 허리띠 → 인수인계 시작 차례에서 방금 시작한 handoff 가 남음', same(got, ['', 'handoff']), got)
  got = after(() => { a.turnClosed(); a.end(handoff) })
  check('장부: handoff 는 그 차례가 닫히면 지워지고 늦은 끝은 줄을 내지 않음', same(got, ['']), got)

  got = after(() => { a.searchBegan('advisor', '사'); a.searchBegan('planner', '아'); a.searchBegan('assistant', '자') })
  check('장부: 주인 활동이 없는 감독·계획 담당의 search, 차례가 닫힌 뒤의 비서 search 는 시작하지 않음', same(got, []), got)
  a.sendWith(null)
})

// ---- 쓰는 동안의 기록 중(record) ----
// 노트·사용법을 적는 도구 호출이 써지는 동안(부분 메시지의 덩이 시작부터 끝까지) record 가 나가는지 본다.

const NOTE = '⟦learn {"app":"메모","add":[{"kind":"방법","text":"시험으로 꾸민 노트 한 줄"}],"remove":[]}⟧'

await part('기록: 비서가 노트를 쓰는 동안 record 가 나갔다 빠짐', async () => {
  const b = await brain('기록비서')
  await b.say(`적어 줘 ${NOTE} ⟦기록느림⟧`)
  const out = b.out()
  const record = out.findIndex((m) => m.t === 'doing' && m.what === 'record')
  const wrote = out.findIndex((m) => m.t === 'step' && String(m.text).startsWith('배운 것을 적었어요'))
  check('비서의 노트 쓰기: think → record → think, 차례가 끝나면 빈 것', seq(b) === JSON.stringify(['think', 'record', 'think', '']), seq(b))
  check('record 에 누구(assistant)가 실리고, 적은 뒤의 글(배운 것을 적었어요)은 record 가 빠진 뒤에 그대로 나감', record >= 0 && out[record]!.who === 'assistant' && wrote > record && b.doingBefore(wrote) === 'think', `record ${record}, 적음 ${wrote}, 그 앞 ${b.doingBefore(wrote)}`)
  const from = b.doings().length
  await b.say(`일 해 줘 ⟦act ${ACT}⟧ ⟦기록느림⟧ ${PLANNED}`)
  await b.sleep(300)
  check('기록 도구가 아닌 act 와 계획 담당의 plan 을 쓰는 동안에는 record 가 나가지 않음', !b.doings().slice(from).includes('record') && b.calls('act') === 1 && b.out().some((m) => m.t === 'step' && String(m.text).startsWith('계획:')), JSON.stringify(b.doings().slice(from)))
})

await part('기록: 감독이 판정 중 노트를 쓰는 동안 record 가 나갔다 review 로 돌아옴', async () => {
  const b = await brain('기록감독')
  await b.say(`일 해 줘 ⟦판정 act ${ACT}⟧ ⟦판정기록⟧ ${PLANNED}`)
  await b.until('활동이 비워짐', () => b.doing() === '', 3000)
  const record = b.out().find((m) => m.t === 'doing' && m.what === 'record')
  check('감독의 노트 쓰기: review → record → review → 생각 → 빈 것', seq(b) === JSON.stringify(['think', '', 'think', 'review', 'record', 'review', 'think', '']) && record?.who === 'advisor', seq(b))
})

await part('기록: 쓰기 시작 뒤 끝 사건 없이 오류로 끝남', async () => {
  const b = await brain('기록오류')
  await b.say('적어 줘 ⟦기록오류 learn⟧')
  await b.sleep(300)
  check('끝 사건이 없어도 record 가 남지 않음(마지막이 빈 것)', b.doings().includes('record') && b.doing() === '', seq(b))
})

await part('기록: 쓰는 도중 정지', async () => {
  const b = await brain('기록정지')
  await b.say('적어 줘 ⟦기록대기 learn⟧', { hold: true })
  await b.until('기록 활동이 나감', () => b.doing() === 'record')
  await b.interrupt()
  await b.sleep(200)
  check('끊긴 차례가 끝나면 record 가 남지 않음(마지막이 빈 것)', b.doing() === '', seq(b))
})

await part('기록: 부분 메시지는 비서·감독·계획 담당의 이어 쓰는 대화에만 켬', async () => {
  const b = await brain('기록켬')
  await b.say(`일 해 줘 ⟦판정 act ${ACT}⟧ ${PLANNED}`)
  await b.say('좋아', { spoken: true })
  b.write({ t: 'judge', text: '응 해', what: '시험으로 꾸민 동작', qid: 1, uid: 99 })
  await b.until('승인 판단이 돌아옴', () => b.out().some((m) => m.t === 'judged'))
  const opened = (role: string) => b.taps().filter((t) => t.role === role && t.open)
  const on = (role: string) => opened(role).filter((t) => t.partial === true).length
  check('비서와 계획 담당의 대화는 켜짐', opened('assistant').length >= 1 && on('assistant') === opened('assistant').length && opened('planner').length >= 1 && on('planner') === opened('planner').length, `비서 ${on('assistant')}/${opened('assistant').length}, 계획 담당 ${on('planner')}/${opened('planner').length}`)
  check('감독의 이어 쓰는 대화는 켜지고 한 번 묻는 승인 판단 대화는 꺼짐', opened('advisor').length >= 2 && on('advisor') === 1 && opened('advisor')[0]!.partial === true, JSON.stringify(opened('advisor')))
  check('듣는 담당의 대화는 꺼짐', opened('listener').length >= 1 && on('listener') === 0, JSON.stringify(opened('listener')))
})

await part('활동 장부(두뇌를 띄우지 않음): record', async () => {
  const a = await import('../src/activity.ts')
  const lines: { what: string; who?: string }[] = []
  a.sendWith((m) => { if (m.t === 'doing') lines.push(m) })
  const after = (run: () => void) => {
    const from = lines.length
    run()
    return JSON.stringify(lines.slice(from).map((l) => l.what))
  }
  const same = (got: string, want: string[]) => got === JSON.stringify(want)
  const start = (name: string, index: number) => ({ type: 'content_block_start', index, content_block: { type: 'tool_use', name } })
  const stop = (index: number) => ({ type: 'content_block_stop', index })

  let got = after(() => { a.turnOpened(); a.streamed('assistant', start('mcp__mac__learn', 1)); a.streamed('assistant', stop(1)); a.streamed('assistant', stop(1)) })
  check('장부: 기록 도구의 덩이 시작에 record, 같은 번호의 끝에 빠지고 늦은 끝은 줄 없음', same(got, ['think', 'record', 'think']), got)
  got = after(() => { a.streamed('assistant', start('mcp__mac__save_guide', 2)); a.streamed('assistant', stop(3)); a.streamed('assistant', { type: 'message_start' }) })
  check('장부: 사용법 저장도 record, 다른 번호의 끝에는 안 빠지고 다음 message_start 에서 닫힘', same(got, ['record', 'think']), got)
  got = after(() => { a.streamed('assistant', start('mcp__mac__act', 1)); a.streamed('assistant', start('mcp__desk__plan', 2)); a.streamed('assistant', { type: 'content_block_start', index: 3, content_block: { type: 'text' } }) })
  check('장부: 기록 도구가 아닌 도구와 글 덩이에는 record 가 안 나감', same(got, []), got)
  got = after(() => { a.streamed('assistant', start('mcp__mac__learn', 1)); a.opOut(); a.opBack() })
  check('장부: 끝 없이 남은 비서의 record 는 다음 조작이 나갈 때 닫힘', same(got, ['record', '', 'think']), got)
  got = after(() => { a.streamed('assistant', start('mcp__mac__learn', 1)); a.turnClosed(); a.streamed('assistant', stop(1)); a.streamed('assistant', start('mcp__mac__learn', 2)) })
  check('장부: 비서의 record 는 차례가 닫히면 지워지고, 닫힌 뒤의 시작 사건으로는 열지 않음', same(got, ['record', '']), got)

  let review = 0
  got = after(() => { a.streamed('advisor', start('mcp__eyes__learn', 1)); a.turnOpened(); review = a.begin('advisor', 'review'); a.streamed('advisor', start('mcp__eyes__learn', 1)); a.end(review) })
  check('장부: 감독의 record 는 감독 활동이 도는 동안에만 열리고, 끝 없이 남아도 그 활동이 끝나면 함께 지워짐', same(got, ['think', 'review', 'record', 'think']) && lines.at(-2)?.who === 'advisor', got)
  let plan = 0
  got = after(() => { a.turnClosed(); plan = a.begin('planner', 'plan'); a.streamed('planner', start('mcp__desk__learn', 1)); a.streamed('planner', stop(1)); a.turnOpened(); a.streamed('planner', start('mcp__desk__learn', 2)); a.turnClosed(); a.end(plan) })
  check('장부: 계획 담당의 record 는 뒤에서 도는 것이라 차례가 닫혀 있을 때만 맨 앞', same(got, ['', 'plan', 'record', 'plan', 'think', 'record', '']) && lines.at(-2)?.who === 'planner', got)
  a.sendWith(null)
})

// ---- 리뷰가 짚은 배선: 장부 판만으로는 부르는 자리를 못 잡는 것 ----

await part('기록: 계획 담당이 차례가 끝난 뒤 노트를 쓰면 계획 담당의 record 로 나감', async () => {
  const b = await brain('기록계획')
  await b.say(`일 해 줘 ⟦act ${ACT}⟧ ⟦계획느림 {"now":["시험으로 꾸민 할 것"],"again_sec":600}⟧ ⟦계획기록⟧`)
  await b.until('계획 담당이 적음', () => b.out().some((m) => m.t === 'step' && String(m.text).startsWith('계획:')), 5000)
  await b.sleep(200)
  const record = b.out().find((m) => m.t === 'doing' && m.what === 'record')
  check('차례가 닫힌 뒤 plan → record(계획 담당) → plan → 빈 것', seq(b) === JSON.stringify(['think', '', 'think', 'plan', 'record', 'plan', '']) && record?.who === 'planner', `${seq(b)} ${JSON.stringify(record)}`)
})

await part('활동: 기준 정하기는 aim 으로 나감', async () => {
  const b = await brain('활동기준')
  await b.say(`400점 넘을 때까지 해 줘 ${GOAL}`)
  const out = b.out()
  const aim = out.findIndex((m) => m.t === 'doing' && m.what === 'aim')
  const look = out.findIndex((m, i) => i > aim && m.t === 'call' && m.name === 'look')
  const idle = out.findIndex((m) => m.t === 'idle')
  const after = out.findIndex((m, i) => i > aim && m.t === 'doing' && m.what !== 'aim')
  check('aim 이 감독의 look 요청보다 먼저 나가 그 요청 때 맨 앞이고, 차례가 끝나기 전에 빠짐', aim >= 0 && out[aim]!.who === 'advisor' && look > aim && b.doingBefore(look) === 'aim' && after > look && after < idle, seq(b))
})

await part('활동: 말이 둘 쌓이면 둘째 차례에도 think 가 다시 나감', async () => {
  const b = await brain('활동쌓임')
  await b.say('첫 말 ⟦sleep {"ms":400}⟧', { hold: true })
  await b.say('둘째 말 ⟦sleep {"ms":300}⟧', { hold: true })
  await b.until('두 차례가 끝남', () => b.out().filter((m) => m.t === 'idle').length === 2)
  check('둘째 말을 받을 때 같은 think 를 한 번 다시 보내고, 첫 차례가 닫힌 뒤 둘째 차례의 시작 알림에서 다시 think', seq(b) === JSON.stringify(['think', 'think', '', 'think', '']), seq(b))
})

await part('act 의 script 표시와 넣을 글이 앱까지 그대로 감', async () => {
  const b = await brain('스크립트표시')
  const TYPED = '{"steps":[{"action":"type","text":"첫 줄\\n둘째 줄"}],"risky":"시험으로 꾸민 위험","if_yes":"승인한 뒤","if_no":"취소한 뒤","script":true}'
  await b.say(`일 해 줘 ⟦act ${TYPED}⟧`)
  const sent = b.out().find((m) => m.t === 'call' && m.name === 'act')?.args as { steps?: { text?: string }[]; risky?: string; if_yes?: string; if_no?: string; script?: boolean } | undefined
  check('script 가 켜진 채로 앱에 감', sent?.script === true, JSON.stringify(sent))
  check('승인하거나 취소하면 어떻게 되는지가 앱까지 감', sent?.if_yes === '승인한 뒤' && sent?.if_no === '취소한 뒤', JSON.stringify(sent))
  check('넣을 글과 risky 는 바뀌지 않음', sent?.steps?.[0]?.text === '첫 줄\n둘째 줄' && sent?.risky === '시험으로 꾸민 위험', JSON.stringify(sent))
  const plain = await brain('스크립트표시없음')
  await plain.say(`일 해 줘 ⟦act ${ACT}⟧`)
  const bare = plain.out().find((m) => m.t === 'call' && m.name === 'act')?.args as { script?: boolean } | undefined
  check('켜지 않은 act 에는 script 가 붙지 않음', bare !== undefined && bare.script === undefined, JSON.stringify(bare))
})

console.log(`점검 ${checked}개 가운데 실패 ${failed}개 (${((Date.now() - began) / 1000).toFixed(1)}초)`)
process.exit(failed ? 1 : 0)
