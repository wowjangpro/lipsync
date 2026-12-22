// 점검: 두뇌(main.ts)가 멈춘 사실과 들린 말의 갈래를 각 역할에 제대로 잇는지. stop-check 가 보지 못하는 main.ts·tools.ts·work.ts 의 이음을 본다.
// 두뇌를 통째로 띄우되 SDK 의 query 를 꾸민 것(check/fake-sdk)으로 바꿔 모델을 부르지 않고 claude 프로세스도 띄우지 않는다.
// 앱인 척 표준 입력으로 말을 넣고, 각 역할이 받은 글과 도구가 돌려준 글을 견준다. 하나라도 어긋나면 종료 값이 1 이다.
import { spawn, type ChildProcess } from 'node:child_process'
import { mkdtempSync, readFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { createInterface } from 'node:readline'

let checked = 0
let failed = 0
function check(name: string, ok: boolean, detail = '') {
  checked++
  if (!ok) failed++
  console.log(`${ok ? '통과' : '실패'} | ${name}${ok || !detail ? '' : ` | ${detail}`}`)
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
const screen = { text: '이 모니터의 앞쪽 앱: 메모 / 창: 새로운 메모\n[1] 글 칸 (400,300) 빈 메모' }
interface Tap { role: string; text?: string; tool?: string; open?: boolean }

/** 꾸민 SDK 로 두뇌 하나를 띄운다. 판마다 새로 띄워 앞 판의 할 일이 남지 않게 한다. */
async function brain(name: string) {
  const home = mkdtempSync(join(dir, `${name}-`))
  const tap = join(home, 'tap.jsonl')
  const env: Record<string, string | undefined> = { ...process.env, WIRE_TAP: tap, LIPSYNC_GUIDES: join(home, 'guides'), LIPSYNC_HISTORY: join(home, 'history') }
  for (const k of Object.keys(env)) if (k === 'CLAUDECODE' || k.startsWith('CLAUDE_CODE_')) delete env[k]
  const p = spawn(process.execPath, ['--import', REGISTER, join(BRAIN, 'src', 'main.ts')], { cwd: BRAIN, env, stdio: ['pipe', 'pipe', 'pipe'] })
  alive = p
  const out: { t: string; [k: string]: unknown }[] = []
  let wake = () => {}
  createInterface({ input: p.stdout! }).on('line', (l) => {
    let m
    try { m = JSON.parse(l) } catch { return }
    // 앱에 조작을 맡기면 꾸민 결과를 곧바로 돌려준다(감독이 화면을 볼 때 등).
    if (m.t === 'call') p.stdin!.write(JSON.stringify({ t: 'result', id: m.id, text: '됨\n\n[현재 화면]\n' + screen.text }) + '\n')
    out.push(m)
    wake()
  })
  const errors: string[] = []
  createInterface({ input: p.stderr! }).on('line', (l) => errors.push(l))
  const taps = (): Tap[] => {
    try { return readFileSync(tap, 'utf8').trim().split('\n').filter(Boolean).map((l) => JSON.parse(l)) } catch { return [] }
  }
  /** 조건이 설 때까지 기다린다. 5초 넘으면 실패로 끝낸다. */
  async function until(what: string, ok: () => boolean) {
    const end = Date.now() + 5000
    while (!ok()) {
      if (Date.now() > end) throw new Error(`${name}: ${what} 를 5초 안에 보지 못함. 두뇌 표준 오류 끝: ${errors.slice(-3).join(' / ')}`)
      await new Promise<void>((r) => { wake = r; setTimeout(r, 50) })
    }
  }
  const idles = () => out.filter((m) => m.t === 'idle').length
  const bodies = () => taps().filter((t) => t.role === 'assistant' && t.text)
  let uid = 0
  /** 말 하나를 넣고 비서가 받을 때까지(쉬게 되면 쉴 때까지) 기다린다. */
  async function say(text: string, how: { spoken?: boolean; fromApp?: boolean; hold?: boolean } = {}) {
    const before = { bodies: bodies().length, idles: idles() }
    const m = { t: 'user', text, screen, fromApp: how.fromApp === true, ...(how.spoken && { spoken: true, uid: ++uid }) }
    p.stdin!.write(JSON.stringify(m) + '\n')
    await until(`비서가 "${text.slice(0, 20)}" 를 받음`, () => bodies().length > before.bodies)
    if (!how.hold) await until(`"${text.slice(0, 20)}" 의 차례가 끝남`, () => idles() > before.idles)
    return bodies().at(-1)!.text!
  }
  async function interrupt() {
    const before = idles()
    p.stdin!.write(JSON.stringify({ t: 'interrupt' }) + '\n')
    await until('멈춘 차례가 끝남', () => idles() > before)
  }
  await until('준비', () => out.some((m) => m.t === 'ready'))
  return {
    say, interrupt, taps,
    toolText: (tool: string) => taps().filter((t) => t.tool === tool).at(-1)?.text ?? '',
    roleTexts: (role: string) => taps().filter((t) => t.role === role && t.text).map((t) => t.text!),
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
  }
}

const began = Date.now()

await part('단추로 멈춘 뒤 마이크로 들린 옆 소리', async () => {
  const b = await brain('단추')
  await b.say('메일 정리해 줘 ⟦대기⟧', { hold: true })
  await b.interrupt()
  const body = await b.say('빨리 잡아.', { spoken: true })
  check('비서 본문의 할 일 목록에 단추로 멈춘 사실이 있음(main.ts 본문, interrupt 의 단추 사실)', body.includes(BUTTON), body.slice(0, 300))
  check('듣는 담당이 가리지 못한 말에 그 덧붙임이 있음(다시 부를 때의 갈래)', body.includes(UNSURE))
  const heard = b.roleTexts('listener').filter((t) => t.includes('[들린 말]'))
  check('듣는 담당이 그 말을 받았음', heard.some((t) => t.includes('빨리 잡아.')))
  check('듣는 담당이 받은 할 일 목록에는 멈춘 사실이 없음(지금 꼴 그대로)', heard.length > 0 && heard.every((t) => !t.includes('멈춤(') && t.includes('멈춤:')), heard.at(-1)?.slice(0, 300))
  // 계속하는 일을 새로 시작하면 감독이 기준을 정하며 사실 묶음(work.ts facts)을 받는다.
  await b.say('새 일 시작 ⟦keep {"what":"시험으로 꾸민 새 일 하기"}⟧')
  const aim = b.roleTexts('advisor').filter((t) => t.includes('[기준]'))
  check('감독이 받은 사실 묶음에 단추로 멈춘 사실이 있음(work.ts facts)', aim.some((t) => t.includes(BUTTON)), aim.at(-1)?.slice(0, 300))
  b.stop()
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
  b.stop()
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
  b.stop()
})

console.log(`점검 ${checked}개 가운데 실패 ${failed}개 (${((Date.now() - began) / 1000).toFixed(1)}초)`)
process.exit(failed ? 1 : 0)
