// 재는 판: 두뇌 배선이 조작 길에 더하는 시간. 점검이 아니라 수치만 낸다(종료 값은 늘 0, 두뇌가 안 뜨면 1).
// wire-check 와 같은 꾸민 SDK 로 두뇌를 띄워 모델 시간을 빼고, 앱인 척 표준 입출력으로 두 가지를 잰다.
//   말→첫 조작: 말 줄을 넣은 때부터 비서의 첫 act 조작 요청 줄이 나온 때까지.
//   결과→다음 조작: 조작 결과 줄을 넣은 때부터 다음 act 조작 요청 줄이 나온 때까지(한 판에 여러 번, 판마다 가운데 값).
// 판마다 두뇌를 새로 띄우고 끝나면 끈다. 판 수는 첫 인자(기본 5, 많아도 5). LAG_DEBUG 를 주면 판마다 잰 간격을 모두 표준 오류에 적는다.
import { spawn } from 'node:child_process'
import { mkdtempSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { createInterface } from 'node:readline'

const BRAIN = join(import.meta.dirname, '..')
const REGISTER = join(import.meta.dirname, 'fake-sdk', 'register.mjs')
const ROUNDS = Math.min(Number(process.argv[2]) || 5, 5)
/** 한 판에 비서가 잇달아 부르는 조작 수. */
const ACTS = 31
const ACT = '{"steps":[{"action":"key","key":"space"}],"risky":""}'
const screen = { text: '이 모니터의 앞쪽 앱: 메모 / 창: 새로운 메모\n[1] 글 칸 (400,300) 빈 메모' }
const now = () => Number(process.hrtime.bigint()) / 1e6
const median = (xs: number[]) => {
  const s = [...xs].sort((a, b) => a - b)
  return s.length % 2 ? s[(s.length - 1) / 2]! : (s[s.length / 2 - 1]! + s[s.length / 2]!) / 2
}

async function round(n: number): Promise<{ first: number; gap: number; lines: number }> {
  const home = mkdtempSync(join(tmpdir(), 'lipsync-lag-bench-'))
  const env: Record<string, string | undefined> = { ...process.env, LIPSYNC_GUIDES: join(home, 'guides'), LIPSYNC_HISTORY: join(home, 'history') }
  for (const k of Object.keys(env)) if (k === 'CLAUDECODE' || k.startsWith('CLAUDE_CODE_')) delete env[k]
  const p = spawn(process.execPath, ['--import', REGISTER, join(BRAIN, 'src', 'main.ts')], { cwd: BRAIN, env, stdio: ['pipe', 'pipe', 'ignore'] })
  try {
    let saidAt = 0
    let repliedAt = 0
    let first = -1
    let lines = 0
    const gaps: number[] = []
    let ready = () => {}
    let idle = () => {}
    const isReady = new Promise<void>((r) => (ready = r))
    const isIdle = new Promise<void>((r) => (idle = r))
    createInterface({ input: p.stdout! }).on('line', (l) => {
      const at = now()
      let m
      try { m = JSON.parse(l) } catch { return }
      if (m.t === 'ready') return ready()
      if (!saidAt) return
      lines++
      if (m.t === 'idle') return idle()
      if (m.t !== 'call') return
      // 비서의 조작만 잰다. 계획 담당과 감독이 화면을 보는 요청은 답만 돌려준다.
      if (m.name === 'act') {
        if (first < 0) first = at - saidAt
        else gaps.push(at - repliedAt)
      }
      p.stdin!.write(JSON.stringify({ t: 'result', id: m.id, text: '1. 완료\n\n[현재 화면]\n' + screen.text }) + '\n')
      if (m.name === 'act') repliedAt = now()
    })
    const late = (what: string, ms: number) => new Promise<never>((_, no) => setTimeout(() => no(new Error(`${n}판: ${what} 를 ${ms / 1000}초 안에 보지 못함`)), ms).unref())
    await Promise.race([isReady, late('준비', 10000)])
    // 띄운 직후의 덥히기(감독·듣는 담당 대화 열기)가 끝나게 잠깐 둔다.
    await new Promise((r) => setTimeout(r, 300))
    const text = `재는 말 ${Array.from({ length: ACTS }, () => `⟦act ${ACT}⟧`).join('')}`
    saidAt = now()
    p.stdin!.write(JSON.stringify({ t: 'user', text, screen, fromApp: false }) + '\n')
    await Promise.race([isIdle, late('차례 끝', 20000)])
    if (process.env.LAG_DEBUG) console.error(gaps.map((g) => g.toFixed(3)).join(" "))
    return { first, gap: median(gaps), lines }
  } finally {
    p.kill('SIGKILL')
    await new Promise((r) => p.once('close', r))
    rmSync(home, { recursive: true, force: true })
  }
}

const firsts: number[] = []
const gaps: number[] = []
for (let n = 1; n <= ROUNDS; n++) {
  try {
    const r = await round(n)
    firsts.push(r.first)
    gaps.push(r.gap)
    console.log(`${n}판 | 말→첫 조작 ${r.first.toFixed(2)}ms | 결과→다음 조작(${ACTS - 1}번의 가운데) ${r.gap.toFixed(3)}ms | 나간 줄 ${r.lines}`)
  } catch (e) {
    console.error(e instanceof Error ? e.message : String(e))
    process.exit(1)
  }
}
console.log(`가운데 값(${ROUNDS}판) | 말→첫 조작 ${median(firsts).toFixed(2)}ms | 결과→다음 조작 ${median(gaps).toFixed(3)}ms`)
