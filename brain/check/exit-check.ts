// 점검: 두뇌가 끝나는 길. 입력이 닫히거나 SIGTERM, SIGINT, SIGHUP 을 받으면 exit 처리로 나가야 SDK 가 띄운 claude 자식을 끈다.
// 신호의 기본 처리로 죽으면 하던 차례의 자식이 고아로 남는다. 모델은 쓰지 않고 연결(wire.ts)만 자식으로 띄워 본다. 하나라도 어긋나면 종료 값이 1 이다.
import { spawn } from 'node:child_process'
import { existsSync, mkdtempSync, readFileSync, rmSync } from 'node:fs'
import { constants, tmpdir } from 'node:os'
import { join } from 'node:path'

let checked = 0
let failed = 0
function check(name: string, got: unknown, want: unknown) {
  checked++
  const [g, w] = [JSON.stringify(got), JSON.stringify(want)]
  if (g !== w) failed++
  console.log(`${g === w ? '통과' : '실패'} | ${name} | 기대 ${w} | 나온 것 ${g}`)
}

const CHILD = join(import.meta.dirname, 'exit-child.ts')
const BIG_LINE = JSON.stringify({ t: 'say', text: 'a'.repeat(300_000) }) + '\n'
const dir = mkdtempSync(join(tmpdir(), 'lipsync-exit-check-'))
// 도중에 끝나도 흔적 폴더를 남기지 않는다.
process.on('exit', () => rmSync(dir, { recursive: true, force: true }))
let n = 0

interface Run { code: number | null; signal: string | null; out: string; trace: string[]; ms: number }

/**
 * 자식 하나를 돌린다. 받는 쪽은 자식이 "준비" 를 표준 오류에 쓸 때까지 읽지 않는다. 그래서 큰 줄이 다 나가지 못한 채 신호를 받는다.
 * read 가 거짓이면 끝까지 읽지 않는다. closeOnReady 면 준비 때 입력을 닫는다.
 */
function run(mode: string, sig = '', { read = true, closeOnReady = false } = {}): Promise<Run> {
  const trace = join(dir, `${++n}.txt`)
  const began = Date.now()
  const p = spawn(process.execPath, [CHILD, trace, mode, sig], { stdio: ['pipe', 'pipe', 'pipe'] })
  p.stdout.pause()
  const chunks: Buffer[] = []
  let reading = false
  const resume = () => {
    if (!read || reading) return
    reading = true
    p.stdout.on('data', (d: Buffer) => chunks.push(d))
    p.stdout.resume()
  }
  let ready = false
  p.stderr.on('data', (d: Buffer) => {
    if (ready || !d.toString().includes('준비')) return
    ready = true
    if (closeOnReady) p.stdin.end()
    // 입력을 닫은 뒤에도 잠깐 읽지 않아, 다 나가지 못한 줄을 안고 나가는 길을 탄다.
    setTimeout(resume, closeOnReady ? 150 : 0)
  })
  // 자식이 끝내 나가지 않으면 끄고 실패로 남긴다.
  const guard = setTimeout(() => p.kill('SIGKILL'), 6000)
  let ms = 0
  // 나간 뒤에 파이프에 남은 것을 마저 읽는다. 읽지 않는 판은 버린다. close 는 나가고 파이프가 모두 닫힌 뒤에 온다.
  p.on('exit', () => {
    clearTimeout(guard)
    ms = Date.now() - began
    resume()
    if (!read) p.stdout.destroy()
    p.stdin.destroy()
  })
  return new Promise((resolve) => {
    p.on('close', (code, signal) => {
      const lines = existsSync(trace) ? readFileSync(trace, 'utf8').trim().split('\n') : []
      resolve({ code, signal, out: Buffer.concat(chunks).toString(), trace: lines, ms })
    })
  })
}

const exits = (r: Run) => r.trace.filter((l) => l.startsWith('exit ')).map((l) => Number(l.split(' ')[1]))
/** 흔적에서 그 줄이 몇 번째인지. 없으면 -1. 같은 밀리초에 찍혀도 적힌 차례는 일어난 차례다. */
const order = (r: Run, what: string) => r.trace.findIndex((l) => l.startsWith(what))
const left = (r: Run) => Number(r.trace.find((l) => l.startsWith('남은 '))?.split(' ')[1] ?? 0)

for (const sig of ['SIGTERM', 'SIGINT', 'SIGHUP'] as const) {
  const code = 128 + constants.signals[sig]
  {
    const r = await run('signal', sig)
    check(`${sig}: 신호로 죽지 않고 나감`, { code: r.code, signal: r.signal }, { code, signal: null })
    check(`${sig}: exit 처리가 한 번`, exits(r), [code])
    check(`${sig}: 첫 신호 때 다 나가지 못한 줄이 있었음(미루는 길을 탐)`, left(r) > 0, true)
    check(`${sig}: 미루는 사이에 둘째 신호가 닿은 뒤 나감`, order(r, '둘째 신호') >= 0 && order(r, 'exit') > order(r, '둘째 신호'), true)
    check(`${sig}: 큰 줄을 다 보냄`, r.out.length === BIG_LINE.length && r.out === BIG_LINE, true)
    check(`${sig}: 신호 뒤에 보낸 줄은 나가지 않음`, r.out.includes('신호 뒤에 보낸 줄'), false)
  }
  {
    const r = await run('stuck', sig, { read: false })
    check(`${sig}, 받는 쪽이 읽지 않음: 신호로 죽지 않고 나감`, { code: r.code, signal: r.signal }, { code, signal: null })
    check(`${sig}, 받는 쪽이 읽지 않음: exit 처리가 한 번`, exits(r), [code])
    check(`${sig}, 받는 쪽이 읽지 않음: 2초 안에 나감`, r.ms < 2000, true)
  }
}
{
  const r = await run('close', '', { closeOnReady: true })
  check('입력 닫힘: 0 으로 나감', { code: r.code, signal: r.signal }, { code: 0, signal: null })
  check('입력 닫힘: exit 처리가 한 번', exits(r), [0])
}
{
  const r = await run('close-big', '', { closeOnReady: true })
  check('입력 닫힘, 다 나가지 못한 줄: 0 으로 나감', { code: r.code, signal: r.signal }, { code: 0, signal: null })
  check('입력 닫힘, 다 나가지 못한 줄: exit 처리가 한 번', exits(r), [0])
  check('입력 닫힘, 다 나가지 못한 줄: 닫힐 때 남아 있었음', left(r) > 0, true)
  check('입력 닫힘, 다 나가지 못한 줄: 큰 줄을 다 보냄', r.out === BIG_LINE, true)
}

console.log(`점검 ${checked}개 가운데 실패 ${failed}개`)
process.exit(failed ? 1 : 0)
