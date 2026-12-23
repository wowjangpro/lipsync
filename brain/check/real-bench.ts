// 재는 판(진짜 SDK): 두뇌만 진짜 SDK 로 띄워 실제 모델로 한 차례를 돌리고 시간을 잰다. 점검이 아니라 수치만 낸다.
// 화면·마우스·마이크·소리를 쓰지 않는다. 앱인 척 표준 입출력으로 말을 넣고, 조작 요청에는 꾸민 결과 글(그림 없음)을 돌려준다.
// 토큰을 넘기지 않는다. 이 맥의 claude 로그인으로 SDK 가 스스로 돌 때만 돈다. 노트·기록은 빈 임시 폴더에 두고 끝나면 지운다.
// 실제 모델을 부르므로 사용 한도를 쓴다. 판 수는 첫 인자(기본 1, 많아도 5). 판마다 두뇌를 새로 띄우고, 끝나면 두뇌와 그 자식 프로세스가 끝났는지 본다.
//   말→첫 조작: 말 줄을 넣은 때부터 비서의 첫 조작 요청 줄까지. 결과→다음 조작: 조작 결과를 돌려준 때부터 비서의 다음 조작 요청 줄까지.
//   비서의 조작 요청은 바로 앞 줄이 빈 활동(doing)인 요청으로 가른다(감독·계획 담당이 화면을 보는 요청과 섞이지 않게).
//   두뇌가 표준 오류에 적는 "차례 시간"(전체, API), "흐름 사건", "쓰기 시작" 줄도 함께 적는다.
// --note 를 주면 재는 말 대신 노트를 적게 되는 말을 넣는다(기록 도구의 쓰기 시작 사건이 실제로 오는 꼴과, record 활동이 나갔다 빠지는지 본다).
import { execFileSync, spawn } from 'node:child_process'
import { mkdtempSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { createInterface } from 'node:readline'

const BRAIN = join(import.meta.dirname, '..')
const args = process.argv.slice(2)
const NOTE = args.includes('--note')
const ROUNDS = Math.min(Number(args.find((a) => /^\d+$/.test(a))) || 1, 5)
const SAID = NOTE
  ? '메모 앱에서는 cmd+N 으로 새 메모를 만든다는 것을 메모 앱의 노트에 적어 줘. 화면은 조작하지 말고 노트에만 적어.'
  : '스페이스 키를 세 번 눌러 줘. 한 번에 한 번씩 따로 조작해.'
const screen = { text: '이 모니터의 앞쪽 앱: 메모 / 창: 새로운 메모\n[1] 글 칸 (400,300) 빈 메모' }
const now = () => Number(process.hrtime.bigint()) / 1e6
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms))
const median = (xs: number[]) => {
  const s = [...xs].sort((a, b) => a - b)
  return !s.length ? NaN : s.length % 2 ? s[(s.length - 1) / 2]! : (s[s.length / 2 - 1]! + s[s.length / 2]!) / 2
}
const span = (xs: number[]) => (xs.length ? `${median(xs).toFixed(0)}ms (최소 ${Math.min(...xs).toFixed(0)}, 최대 ${Math.max(...xs).toFixed(0)})` : '없음')
const alive = (pid: number) => { try { process.kill(pid, 0); return true } catch { return false } }
const kids = (pid: number): number[] => { try { return execFileSync('pgrep', ['-P', String(pid)], { encoding: 'utf8' }).trim().split('\n').filter(Boolean).map(Number) } catch { return [] } }

interface Round { first: number; gaps: number[]; calls: string[]; doings: string[]; says: number; notes: string[]; whole: number[]; api: number[]; streamed: number[] }

async function round(n: number): Promise<Round> {
  const home = mkdtempSync(join(tmpdir(), 'lipsync-real-bench-'))
  const env: Record<string, string | undefined> = { ...process.env, LIPSYNC_GUIDES: join(home, 'guides'), LIPSYNC_HISTORY: join(home, 'history'), LIPSYNC_MAX_RETURNS: '1', LIPSYNC_MAX_TURNS: '12', LIPSYNC_STREAM_LOG: '1' }
  // 이 점검을 돌리는 쪽의 Claude 환경값과 토큰 환경값은 넘기지 않는다.
  for (const k of Object.keys(env)) if (k === 'CLAUDECODE' || k.startsWith('CLAUDE_CODE_') || k.startsWith('ANTHROPIC_')) delete env[k]
  const p = spawn(process.execPath, [join(BRAIN, 'src', 'main.ts')], { cwd: BRAIN, env, stdio: ['pipe', 'pipe', 'pipe'] })
  const r: Round = { first: -1, gaps: [], calls: [], doings: [], says: 0, notes: [], whole: [], api: [], streamed: [] }
  let family: number[] = []
  try {
    let saidAt = 0
    let repliedAt = 0
    let last = ''
    let failed = ''
    let ready = () => {}
    let idle = () => {}
    const isReady = new Promise<void>((ok) => (ready = ok))
    const isIdle = new Promise<void>((ok) => (idle = ok))
    createInterface({ input: p.stderr! }).on('line', (l) => {
      const t = /^차례 시간: 전체 (\d+)ms, API (\d+)ms(?:, 흐름 사건 (\d+)줄)?/.exec(l)
      if (t) {
        r.whole.push(+t[1]!)
        r.api.push(+t[2]!)
        if (t[3]) r.streamed.push(+t[3])
      } else if (/^(쓰기 시작|기록 쓰기 시작|감독의 판정|.*오류)/.test(l)) r.notes.push(l.slice(0, 200))
    })
    createInterface({ input: p.stdout! }).on('line', (l) => {
      const at = now()
      let m
      try { m = JSON.parse(l) } catch { return }
      if (m.t === 'ready') return ready()
      if (m.t === 'error') failed = String(m.message)
      if (!saidAt) return
      if (m.t === 'doing') r.doings.push(String(m.what))
      if (m.t === 'say') r.says++
      if (m.t === 'idle') idle()
      if (m.t === 'call') {
        // 바로 앞 줄이 빈 활동이면 비서의 조작이다.
        const mine = last === 'doing:'
        r.calls.push(mine ? String(m.name) : `(${m.name})`)
        if (mine) {
          if (r.first < 0) r.first = at - saidAt
          else r.gaps.push(at - repliedAt)
        }
        p.stdin!.write(JSON.stringify({ t: 'result', id: m.id, text: '1. 완료\n\n[현재 화면]\n' + screen.text }) + '\n')
        if (mine) repliedAt = now()
      }
      last = m.t === 'doing' ? `doing:${m.what}` : String(m.t)
    })
    const late = (what: string, ms: number) => new Promise<never>((_, no) => setTimeout(() => no(new Error(`${n}판: ${what} 를 ${ms / 1000}초 안에 보지 못함`)), ms).unref())
    await Promise.race([isReady, late('준비', 30000)])
    // 띄운 직후의 덥히기(감독·듣는 담당 대화 열기)가 끝나게 둔다.
    await sleep(3000)
    saidAt = now()
    p.stdin!.write(JSON.stringify({ t: 'user', text: SAID, screen, fromApp: false }) + '\n')
    await Promise.race([isIdle, late('차례 끝', 240000)])
    // 차례 뒤에 마저 도는 계획 담당의 활동이 빠지는 것까지 잠깐 본다.
    await sleep(NOTE ? 3000 : 500)
    if (failed) throw new Error(`${n}판: 두뇌가 오류를 알림: ${failed}`)
    return r
  } finally {
    family = kids(p.pid!).flatMap((k) => [k, ...kids(k)])
    // 표준 입력을 닫으면 두뇌가 스스로 나가며 SDK 가 띄운 자식도 끈다. 안 나가면 신호를 보낸다.
    const gone = new Promise((ok) => p.once('close', ok))
    p.stdin!.end()
    await Promise.race([gone, sleep(5000).then(() => p.kill('SIGTERM'))])
    await Promise.race([gone, sleep(3000).then(() => p.kill('SIGKILL'))])
    await gone
    // 자식들이 스스로 끝날 틈을 5초까지 준다.
    for (let i = 0; i < 50 && family.some(alive); i++) await sleep(100)
    const left = family.filter(alive)
    for (const k of left) { try { process.kill(k, 'SIGTERM') } catch { /* 이미 끝남 */ } }
    console.log(`${n}판 끝 | 두뇌의 자식 프로세스 ${family.length}개 가운데 남은 것 ${left.length}개${left.length ? '(끝내라는 신호를 보냄)' : ''}`)
    rmSync(home, { recursive: true, force: true })
  }
}

const firsts: number[] = []
const gaps: number[] = []
const rest: number[] = []
for (let n = 1; n <= ROUNDS; n++) {
  try {
    const r = await round(n)
    if (r.first >= 0) firsts.push(r.first)
    gaps.push(...r.gaps)
    // 비서 차례의 전체 시간에서 모델을 부른 시간을 뺀 값. 차례가 여럿이면 첫 차례 것.
    if (r.whole.length) rest.push(r.whole[0]! - r.api[0]!)
    console.log(`${n}판 | 말→첫 조작 ${r.first.toFixed(0)}ms | 결과→다음 조작 ${r.gaps.map((g) => g.toFixed(0)).join(', ') || '없음'}ms | 요청 차례 ${r.calls.join(' ')} | 답 ${r.says}번`)
    console.log(`${n}판 | 활동 ${JSON.stringify(r.doings)}`)
    console.log(`${n}판 | 차례 시간 전체 ${r.whole.join(', ')}ms, API ${r.api.join(', ')}ms${r.streamed.length ? `, 흐름 사건 ${r.streamed.join(', ')}줄` : ''}`)
    for (const l of r.notes) console.log(`${n}판 | 두뇌 기록: ${l}`)
  } catch (e) {
    console.error(e instanceof Error ? e.message : String(e))
    process.exit(1)
  }
}
console.log(`가운데 값(${ROUNDS}판) | 말→첫 조작 ${span(firsts)} | 결과→다음 조작 ${span(gaps)} | 전체에서 API 를 뺀 시간 ${span(rest)}`)
