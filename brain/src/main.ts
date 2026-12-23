import { query, type Query, type SDKUserMessage } from '@anthropic-ai/claude-agent-sdk'
import { HEED, IGNORE, SYSTEM_PROMPT } from './prompt.ts'
import * as activity from './activity.ts'
import * as advisor from './advisor.ts'
import * as brake from './brake.ts'
import { makeJudge } from './approve.ts'
import { asideFor, gateAfter, type Gate } from './gate.ts'
import { index, reflexes } from './guides.ts'
import * as history from './history.ts'
import * as listener from './listener.ts'
import * as notes from './notes.ts'
import * as outgoing from './outgoing.ts'
import { makeMacServer, startTurn, whenForgotten } from './tools.ts'
import * as todos from './todos.ts'
import * as schedule from './schedule.ts'
import { webHooks, whenSearched } from './web.ts'
import * as work from './work.ts'
import { listen, send, settle, type Follow, type FromApp, type Heard, type Place, type Screen } from './wire.ts'

const MODEL = process.env.LIPSYNC_MODEL || 'claude-opus-5-6'
type Effort = 'low' | 'medium' | 'high' | 'xhigh' | 'max'
const DEPTH: Effort[] = ['low', 'medium', 'high', 'xhigh', 'max']
// 조작은 빠르게 한다. 깊이 생각할 일은 감독이 맡고, 감독이 되돌려 보낸 뒤에는 비서도 더 깊이 생각한다.
/** 한 차례에 모델이 주고받을 수 있는 횟수. 판단이 아니라 사용량을 지키는 한도다. */
const MAX_TURNS = Number(process.env.LIPSYNC_MAX_TURNS) || 100
const EFFORT = (process.env.LIPSYNC_EFFORT || 'low') as Effort
// 감독이 돌려보낸 뒤에는 한 단계 깊게 생각한다. 사용자가 더 깊게 골라 뒀으면 그대로 둔다.
const EFFORT_AFTER_RETURN = (process.env.LIPSYNC_EFFORT_RETURNED || DEPTH[Math.max(DEPTH.indexOf(EFFORT), 1)]) as Effort
let deeper = false
// 화면 이미지가 쌓이면 느려지고 사용량이 늘어, 이만큼 쌓이면 쉬는 틈에 새 세션으로 바꾼다.
const MAX_IMAGES = Number(process.env.LIPSYNC_MAX_IMAGES) || 40
const MEMORY_TURNS = 15

/** 실행 중에도 새 메시지를 밀어 넣을 수 있는 입력 흐름. */
class Inbox implements AsyncIterable<SDKUserMessage> {
  private queue: SDKUserMessage[] = []
  private wake: (() => void) | null = null
  private closed = false

  push(m: SDKUserMessage) {
    this.queue.push(m)
    this.wake?.()
  }

  close() {
    this.closed = true
    this.wake?.()
  }

  async *[Symbol.asyncIterator]() {
    while (true) {
      const next = this.queue.shift()
      if (next) {
        yield next
        continue
      }
      if (this.closed) return
      await new Promise<void>((r) => (this.wake = r))
      this.wake = null
    }
  }
}

/** 새 세션에 넘길 최근 일. 비서의 답은 실행 중에만 기억하고 파일에는 남기지 않는다. */
let recent: (history.Entry & { answer?: string })[] = []
let saids: string[] = []
/** 이번 일에서 받은 말 가운데 한 덩어리에 목소리가 섞여 있던 것의 표기. 감독과 계획 담당이 받은 일을 읽을 때만 붙인다. */
let mixedVoices: string[] = []
let answers: string[] = []
let forgetting = false
let renewSoon = false
/** 도구 없이 시작된 대화가 연달아 몇 번인지. */
let toolless = 0

function loadRecent() {
  try {
    history.prune()
    recent = history.all().slice(-MEMORY_TURNS)
  } catch (e) {
    console.error('작업 기록을 읽지 못함:', e)
  }
}

/** 한 명령이 끝났을 때 기록한다. 혼잣말로 보고 넘긴 말은 남기지 않는다. */
function closeTurn(): string {
  const entry = { at: new Date().toISOString(), said: saids.join(' / '), did: startTurn() }
  const answer = answers.join(' ')
  saids = []
  mixedVoices = []
  todos.turnEnded()
  answers = []
  if (forgetting) {
    forgetting = false
    return answer
  }
  if (!entry.said || (!entry.did.length && !answer)) return answer
  recent.push({ ...entry, answer })
  if (recent.length > MEMORY_TURNS) recent.shift()
  try {
    history.add(entry)
  } catch (e) {
    console.error('작업 기록을 저장하지 못함:', e)
  }
  return answer
}

/** 끝났다고 표시되지 않은 일이 있으면 앱에게 이어서 시키게 한다. Claude 가 잊어도 빠지지 않는다. */
let nudged = ''
let nudges = 0
let trouble = false
let troubles = 0
const KEEP_MARK = '[앱 알림] 계속하는 일의 다음 차례다.'
const NUDGE_MARK = '[앱 알림] 끝났다고 표시되지 않은 할 일이 있다.'
/** 사용자가 정지 단추나 Esc 두 번으로 전부 멈췄다. 사용자가 다시 시킬 때까지 스스로 이어 가지 않는다. */
let stopped = false
/** 정지 단추로 멈춘 때. 멈추는 사이 다시 열린 일을 다시 멈출 때 같은 때를 쓴다. */
let pressedAt = 0
/** 도는 차례가 정지 단추로 끊겼다. 그 차례의 결과에서 쥔 글과 바로잡은 답을 내보내지 않는다(사용자가 끊어 끝나지 않은 일을 답한 것처럼 전하지 않게). */
let cutByButton = false
/** 계속하는 일에서 아무것도 하지 않고 끝난 차례가 몇 번 이어졌는지. */
let idleTurns = 0
const keepText = (t: todos.Todo, more: string) =>
  `${KEEP_MARK}${more}\n${todos.text([t])}\n${work.planText() && work.planText() + '\n'}계획의 '지금 할 것' 맨 위부터 한다. 차례는 '지금 할 것'을 다 했거나 남은 것이 모두 기다려야 하는 것일 때 끝난다. 그때 새로 알게 된 것을 learn 으로 적고 keep 으로 진행을 적은 뒤 마친다. 크게 달라진 것이 없으면 (무시) 만 답한다.`
function afterTurn(answer: string) {
  if (stopped) {
    // 멈추는 사이 끝나 가던 차례가 일을 다시 열어 놓았을 수 있다. 다시 멈춤으로 적고, 이어서 시키지 않는다.
    todos.pauseAll('사용자가 멈춤', todos.byButton(pressedAt))
    nudges = 0
    trouble = false
    return
  }
  const left = todos.pending()
  if (!left.length) {
    nudges = 0
    const goal = todos.keeping()
    if (!goal) {
      trouble = false
      return
    }
    if (trouble) {
      trouble = false
      if (++troubles > 2) {
        troubles = 0
        todos.pauseAll('Claude 오류로 멈춤')
        say('Claude 오류가 이어져서 계속하던 일을 멈췄어요. "계속해"라고 하시면 다시 할게요.')
        return
      }
      send({ t: 'continue', text: keepText(goal, ''), after: 300 })
      return
    }
    troubles = 0
    // 사용자가 정한 시간이 다 됐으면 다음 차례를 시키지 않고 마무리하게 한다.
    if (goal.until && Date.now() >= goal.until) {
      todos.set(goal.id, { state: 'done' })
      send({ t: 'continue', text: `[앱 알림] 사용자가 정한 시간이 다 돼서 계속하던 일을 끝낸다: ${goal.what}\n하던 것을 마무리하고(저장할 것은 저장) 그동안 한 것을 짧게 알린다. 방금 이미 마무리하고 알렸으면 (무시) 만 답한다.` })
      return
    }
    // 물어봤어도 사용자가 자리를 비웠을 수 있다. 기다려 보고 안전한 쪽으로 이어 간다.
    const asked = /\?\s*$/.test(answer)
    // 아무것도 하지 않고 끝난 차례가 이어지면 다음 차례를 점점 늦춘다. 할 것이 없는데 몇 초마다 다시 부르면 헛돈다.
    idleTurns = !work.acted() && !answer.replaceAll(IGNORE, '').trim() ? idleTurns + 1 : 0
    const rest = idleTurns ? Math.min(300, 15 * 2 ** (idleTurns - 1)) : 0
    send({ t: 'continue', text: keepText(goal, asked ? ' 물어본 것에 대답이 없으니 돈이 들지 않고 되돌릴 수 있는 쪽으로 한다.' : ''), after: asked ? 60 : Math.max(goal.wait ?? 3, rest) })
    return
  }
  // 사용자에게 물어본 것이면 대답을 기다린다.
  if (/\?\s*$/.test(answer)) return
  const list = todos.text(left)
  nudges = list === nudged ? nudges + 1 : 1
  nudged = list
  if (nudges > 2) {
    todos.pauseAll('이어서 했지만 끝내지 못함')
    nudges = 0
    say(`아직 끝내지 못한 일이 있어요: ${left.map((t) => t.what).join(', ')}`)
    return
  }
  send({ t: 'continue', text: `${NUDGE_MARK} 이미 끝난 것은 todo 로 표시하고, 남은 것은 이어서 한다. 남은 것이 없으면 (무시) 만 답한다.\n${list}` })
}

/** 앱이 바로 처리한 명령. 다음 말과 함께 알려 준다. */
let asides: string[] = []
function onNote(said: string, place?: Place) {
  const where = place ? history.placeLine(place) : ''
  const entry = { at: new Date().toISOString(), said, did: where ? [where] : [] }
  recent.push(entry)
  if (recent.length > MEMORY_TURNS) recent.shift()
  asides.push(history.line(entry))
  if (asides.length > 10) asides.shift()
  try {
    history.add(entry)
  } catch (e) {
    console.error('작업 기록을 저장하지 못함:', e)
  }
}

function pastText(): string {
  if (!recent.length) return ''
  return `[지난 기록]\n${recent.map((e) => history.line(e) + (e.answer ? ` | 비서의 답: ${e.answer.slice(0, 300)}` : '')).join('\n')}\n\n`
}

let inbox: Inbox
let session: Query
let images = 0
let unanswered = 0
let carryOver = ''
let held = ''
let shownIndex: string | null = null

function childEnv(): Record<string, string | undefined> {
  const env: Record<string, string | undefined> = { ...process.env }
  // API 키가 있으면 장기 토큰보다 먼저 쓰이므로 제거한다.
  delete env.ANTHROPIC_API_KEY
  delete env.ANTHROPIC_AUTH_TOKEN
  env.CLAUDE_CODE_DISABLE_AUTO_MEMORY = '1'
  env.ENABLE_CLAUDEAI_MCP_SERVERS = 'false'
  return env
}

function open() {
  inbox = new Inbox()
  images = 0
  shownIndex = null
  notes.forgetShown()
  session = query({
    prompt: inbox,
    options: {
      model: MODEL,
      effort: EFFORT,
      systemPrompt: SYSTEM_PROMPT,
      tools: ['WebSearch', 'WebFetch'],
      hooks: { ...webHooks('assistant'), Stop: [work.finish] },
      // 도구 호출이 써지기 시작하는 때를 알려고 부분 메시지를 받는다. 완성된 메시지는 지금처럼 따로 온다.
      includePartialMessages: true,
      mcpServers: { mac: makeMacServer() },
      strictMcpConfig: true,
      allowedTools: ['mcp__mac', 'WebSearch', 'WebFetch'],
      // 헤매다가 끝없이 쓰지 않게 한다.
      maxTurns: MAX_TURNS,
      permissionMode: 'dontAsk',
      settingSources: [],
      persistSession: false,
      env: childEnv(),
      stderr: (line) => console.error(line),
    },
  })
  void read(session)
}

function say(raw: string) {
  // 상태 바는 마크다운을 그리지 않는다. 굵게 표시가 새어 나오면 걷어 낸다.
  const text = raw.replaceAll('**', '')
  answers.push(text)
  send({ t: 'say', text })
}

/** 이번 차례에 흘러든 부분 메시지 사건의 수. 기록에만 남긴다. */
let streamed = 0
/** 점검용: 켜면 도구 호출 덩이가 써지기 시작할 때마다 그 이름과 번호를 기록에 적는다. */
const STREAM_LOG = !!process.env.LIPSYNC_STREAM_LOG

async function read(current: Query) {
  try {
    for await (const m of current) {
      if (m.type === 'stream_event') {
        streamed++
        // 대화를 바꾼 뒤 옛 대화가 늦게 낸 사건과 하위 호출의 사건으로는 열지 않는다.
        if (current !== session || m.parent_tool_use_id !== null) continue
        const e = m.event as activity.StreamEvent
        if (STREAM_LOG && e.type === 'content_block_start' && e.content_block?.type === 'tool_use') console.error(`쓰기 시작: 비서 ${e.content_block.name} (덩이 ${e.index})`)
        activity.streamed('assistant', e)
      } else if (m.type === 'system' && m.subtype === 'init') {
        brake.turnStarted()
        activity.turnOpened()
        const tools = m.tools.filter((t) => t.startsWith('mcp__mac')).length
        console.error(`대화 시작: 맥 도구 ${tools}개`)
        if (tools) toolless = 0
        else if (++toolless <= 2) renewSoon = true
        else send({ t: 'error', message: '맥을 조작하는 도구가 연결되지 않았습니다. 앱을 껐다 켜 주세요.', auth: false })
      } else if (m.type === 'assistant') {
        if (m.error) {
          trouble = true
          send({ t: 'error', message: describe(m.error), auth: m.error === 'authentication_failed' })
          continue
        }
        // 들은 말을 자기에게 한 말로 받아들였는지 앱에 알린다. 무시한다고 쓰면 가장 먼저 들은 말을, 그 밖에 움직이거나 답하면 남은 말 모두를 가린다.
        clearTimeout(closing)
        if (heardOpen.length) {
          const texts = m.message.content.filter((b) => b.type === 'text').map((b) => b.text)
          const said = (mark: string) => texts.some((t) => t.includes(mark))
          const settle = (heeded: boolean) => {
            const { uid } = heardOpen.shift()!
            console.error(`들은 말 ${uid}: ${heeded ? '받아들임' : '무시함'}`)
            send({ t: 'heard', uid, heeded })
          }
          if (said(IGNORE)) settle(false)
          else if (heardOpen[0]!.during) {
            // 하던 일 도중의 말은 그 말을 보기 전에 정한 조작이 먼저 나올 수 있다. 표시를 했을 때만 받아들인 것으로 본다.
            if (said(HEED)) settle(true)
          } else if (m.message.content.some((b) => b.type === 'tool_use') || texts.some((t) => t.replaceAll(IGNORE, '').trim())) {
            while (heardOpen.length && !heardOpen[0]!.during) settle(true)
          }
        }
        for (const block of m.message.content) {
          if (block.type === 'tool_use') {
            images++
            held = ''
          }
          if (block.type !== 'text') continue
          const text = block.text.replaceAll(IGNORE, '').replaceAll(HEED, '').trim()
          if (!text) continue
          if (handing) {
            handoff += `${text}\n`
            continue
          }
          // 답은 차례가 끝날 때 한 번만 내보낸다. 뒤에 조작이 이어지면 그 글은 시작을 알리는 말이나 혼잣말이라 버린다.
          held = text
        }
      } else if (m.type === 'result') {
        // 차례가 끝났다. 정지 때 돌던 차례였으면 미뤄 둔 그물 풀기를 여기서 한다(멈춤 대기의 말을 넘기기 전에).
        brake.turnEnded()
        // 이 차례에 묶인 활동(판정, 상담, 인수인계 등)은 끝 신호가 늦더라도 여기서 지운다.
        activity.turnClosed()
        // SDK 가 결과에 실어 준 이 차례의 시간 두 칸과, 이 차례에 흘러든 부분 메시지 사건 수를 기록에 남긴다. 두 칸이 무엇을 재는지는 확인하지 못했다(API 쪽이 전체보다 크게 온 적이 있다). 견줄 때 서로 빼지 않는다.
        if (typeof m.duration_ms === 'number') console.error(`차례 시간: 전체 ${m.duration_ms}ms, API ${m.duration_api_ms}ms, 흐름 사건 ${streamed}줄`)
        streamed = 0
        // 단추로 끊긴 차례였는지는 여기서 꺼내 곧바로 내린다. 아래에서 답을 내보내기 전에 일찍 빠지는 갈래(인수인계, 멈춤 대기)가 있어, 답 곁에서 내리면 표시가 남아 다음 진짜 답이 버려진다.
        // 감독이 남긴 바로잡은 답과 확인 못함도 같은 까닭으로 여기서 꺼낸다. 남으면 다음 차례가 판정 없이 끝날 때 그 답에 묻어 나간다.
        const cut = cutByButton
        cutByButton = false
        const unseen = work.wentUnseen()
        const better = work.fixedAnswer()
        unanswered = 0
        // 비서가 어느 표시도 쓰지 않고 차례를 마친 말은 가리지 못한 것이다. 받아들인 것으로 세지 않고, 앱이 기다리지 않게 닫아 준다.
        // 차례가 끝날 때까지 가려지지 않은 말은 두 가지다. 비서가 읽고도 표시를 쓰지 않았거나, 차례가 먼저 끝나 아직 읽지 못했거나.
        // 뒤의 것이면 곧 그 말에 답하는 차례가 이어진다. 잠깐 기다려 이어지면 그 차례에서 가리고, 이어지지 않으면 가리지 못한 것으로 닫는다.
        const left = heardOpen
        for (const h of left) h.during = false
        clearTimeout(closing)
        if (left.length) closing = setTimeout(() => {
          for (const h of left) {
            const i = heardOpen.indexOf(h)
            if (i < 0) continue
            heardOpen.splice(i, 1)
            console.error(`들은 말 ${h.uid}: 가리지 못한 채 끝남`)
            send({ t: 'heard', uid: h.uid, heeded: false })
          }
        }, 5000)
        if (handing) {
          handing = false
          halting = false
          held = ''
          const left = handoff.trim().slice(0, 4000)
          console.error(`인수인계: ${left.slice(0, 300) || '(없음)'}`)
          renew()
          if (left) carryOver += `[인수인계. 앞 대화의 당신이 남긴 것이다. 화면은 그 뒤 바뀌었을 수 있으니 지금 화면을 믿는다]\n${left}\n\n`
          const queued = [...afterHandoff, ...afterHalt]
          afterHandoff = []
          afterHalt = []
          for (const run of queued) run()
          return
        }
        if (deeper) {
          deeper = false
          current.applyFlagSettings({ effortLevel: EFFORT }).catch((e) => console.error('생각 깊이를 되돌리지 못함:', e))
        }
        if (halting) {
          // 멈춘 차례의 답은 버린다. 한 일과 들은 말은 그대로 두고, 멈추게 한 말을 이어서 넘긴다.
          held = ''
          halting = false
          send({ t: 'halted' })
          const queued = afterHalt
          afterHalt = []
          for (const run of queued) run()
          continue
        }
        // 단추로 끊긴 차례의 글은 답으로 내보내지 않고 기록에도 남기지 않는다. 바로잡은 답과 확인 못함 덧붙임도 버린다.
        if (!cut) {
          if (better) held = better
          if (held) say(unseen ? `${held} 다만 결과를 따로 확인하지는 못했습니다.` : held)
        }
        held = ''
        const answer = closeTurn()
        // 한도에 닿아 끊겼을 때도 어디까지 했는지는 모델이 사실대로 말한다. 단추로 끊긴 차례면 마무리 말도 그 말을 쓰게 하는 감독 부름도 하지 않는다.
        // 계속하는 일은 한도에 닿아도 끊지 않는다. 일지가 이어 주므로 대화만 새로 바꿔 계속한다.
        if (m.subtype === 'error_max_turns') {
          if (todos.keeping()) renewSoon = true
          else if (!cut) send({ t: 'say', text: (await work.wrapUp()) || '너무 오래 걸려서 여기서 멈췄습니다.' })
        }
        work.rest()
        // 차례 닫힘 → 허리띠 → 인수인계 시작 차례를 지킨다. 아래에서 방금 시작한 인수인계가 지워지지 않는다.
        activity.idled()
        send({ t: 'idle' })
        afterTurn(answer)
        if (renewSoon) renew()
        else if (images >= MAX_IMAGES) askHandoff()
      }
    }
  } catch (e) {
    if (current !== session) return
    cutByButton = false
    // 끝내기 훅이 판정을 마친 뒤 오류로 끝났으면 감독이 남긴 바로잡은 답과 확인 못함이 남는다. 다음 진짜 답에 묻어 나가지 않게 꺼내 버린다.
    work.wentUnseen()
    work.fixedAnswer()
    const message = e instanceof Error ? e.message : String(e)
    send({ t: 'error', message, auth: /auth|401|token/i.test(message) })
    work.rest()
    activity.turnClosed()
    send({ t: 'idle' })
    unanswered = 0
    closeTurn()
    renew()
  }
}

function describe(error: string): string {
  switch (error) {
    case 'authentication_failed': return '토큰이 거부됐습니다. 메뉴에서 토큰을 바꿔 주세요.'
    case 'rate_limit': return '구독 사용 한도에 도달했습니다.'
    case 'overloaded': return 'Claude 서버가 혼잡합니다.'
    default: return `Claude 오류: ${error}`
  }
}

/**
 * 대화가 길어져 새로 열 때, 무엇을 넘길지는 코드가 고르지 않고 비서가 직접 쓴다.
 * 기록과 할 일 목록과 노트만으로는 그동안 이해한 것과 하려던 까닭이 넘어가지 않는다.
 */
const HANDOFF = `[앱 알림] 이 대화가 길어져 곧 새 대화로 넘어간다. 새 대화의 당신은 지금까지 본 화면과 한 일을 기억하지 못한다. 이어받을 수 있게 인수인계를 쓴다. 도구는 쓰지 않고 글만 쓴다. 사용자에게 전해지지 않는다.
- 사용자가 바라는 것과 지금까지 된 것
- 이 프로그램에 대해 이해한 것 가운데 노트에 아직 없는 것
- 지금 화면이 어떤 상태인지
- 다음에 하려던 것과 그 까닭, 해 봤는데 안 된 것
- 사용자가 한 말 가운데 계속 지켜야 할 것
스무 줄 안으로 쓴다.`
let handing = false
let handoff = ''
let afterHandoff: (() => void)[] = []

function askHandoff() {
  handing = true
  handoff = ''
  unanswered++
  activity.begin('assistant', 'handoff')
  inbox.push({ type: 'user', parent_tool_use_id: null, message: { role: 'user', content: [{ type: 'text' as const, text: HANDOFF }] } })
  activity.turnOpened()
}

function renew() {
  // 대화를 새로 열면 도는 차례는 없다. 오류로 끝난 차례(read 의 오류 처리가 끝에 여기로 옴)도 이것으로 끝난 것으로 친다.
  brake.turnEnded()
  activity.turnClosed()
  cutByButton = false
  const old = inbox
  renewSoon = false
  carryOver = pastText()
  asides = []
  open()
  old.close()
}

/** 사용자가 말로 멈췄을 때, 하던 차례가 실제로 끝난 뒤에 그 말을 넘긴다. */
let halting = false
let afterHalt: (() => void)[] = []
/** 비서가 아직 받아들였는지 무시했는지 드러내지 않은 말들. */
let heardOpen: { uid: number; during: boolean }[] = []
/** 차례가 끝난 뒤에도 가려지지 않은 말을 닫는 시계. */
let closing: ReturnType<typeof setTimeout> | undefined

/** 듣는 담당에게 물어 놓고 답을 기다리는 말의 수. */
let judging = 0

/**
 * gate: 마이크로 들은 말이라 듣는 담당이 먼저 가려야 하면 'ask', 이미 비서에게 한 말로 가렸으면 'heeded',
 * 듣는 담당이 가리지 못했으면 'unsure', 듣는 담당을 거치지 않았으면 'none'. 갈래마다의 뜻은 gate.ts 에 있다.
 * voices: 그 말 안에서 목소리가 바뀌었을 때 앱이 붙인, 어느 부분이 누구 목소리인지 적은 한 줄.
 * received: 두뇌가 앱에서 그 말을 받은 순번(brake.stamp). 미뤘다가 다시 불러도 처음 것을 그대로 넘긴다(정지 앞에 받은 말로는 그물을 풀지 않게).
 * again: 멈춤 대기에서 다시 넘기는 멈춤 낱말이라 정지를 다시 세우지 않는다.
 */
function onUser(text: string, screen: Screen, fromApp: boolean, follow?: Follow, halted = false, uid?: number, gate: Gate = 'none', voices?: string, facts?: Heard, received = brake.stamp(), again = false) {
  // 사용자가 멈춘 동안 시작하려 해 묶어 둔 일정의 글이면 비서에게 넘기지 않는다. 막힘이 풀릴 때 다시 알린다.
  if (fromApp && schedule.drops(text)) {
    if (unanswered === 0 && judging === 0 && !handing && !halting) send({ t: 'idle' })
    return
  }
  // 인수인계를 쓰는 동안 들어온 말은 새 대화에서 받는다.
  if (handing) {
    afterHandoff.push(() => onUser(text, screen, fromApp, follow, halted, uid, gate, voices, facts, received, again))
    return
  }
  // 마이크로 들은 말은 비서에게 넘기기 전에 듣는 담당이 가린다. 멈추라는 말은 기다리지 않고 바로 넘긴다.
  if (gate === 'ask' && !fromApp && !halted && uid !== undefined && listener.enabled) {
    judging++
    const heard: listener.Heard = {
      text,
      working: unanswered > 0,
      doing: saids.join(' / ') || (todos.keeping()?.what ?? ''),
      todos: todos.text(),
      lastAnswer: answers.at(-1) ?? recent.at(-1)?.answer ?? '',
      before: follow && { text: follow.before, after: follow.after },
      voices,
    }
    void listener.judge(heard).catch(() => null).then((verdict) => {
      judging--
      if (verdict === false) {
        console.error(`들은 말 ${uid}: 무시함`)
        send({ t: 'heard', uid, heeded: false })
        // 앱은 말을 넘기며 일하는 중으로 바꿔 두었다. 하던 일도, 가리는 중인 다른 말도 없으면 쉬는 것으로 되돌린다.
        if (unanswered === 0 && judging === 0 && !handing && !halting) send({ t: 'idle' })
        return
      }
      if (verdict === true) {
        // 앱이 하던 조작을 멈추고 이 말을 기다리게, 비서에게 넘기기 전에 먼저 알린다.
        console.error(`들은 말 ${uid}: 받아들임`)
        send({ t: 'heard', uid, heeded: true, ...(heard.voice && { voice: heard.voice }) })
      }
      onUser(text, screen, fromApp, follow, halted, uid, gateAfter(verdict), voices, facts, received)
    })
    return
  }
  // 멈추기 전에 예약해 둔 "이어서 하기"가 뒤늦게 오면 버린다. 사용자가 직접 시킨 말이 오면 멈춤은 풀린다.
  if (fromApp && stopped && (text.startsWith(KEEP_MARK) || text.startsWith(NUDGE_MARK))) return
  if (!fromApp) stopped = false
  if (!fromApp) idleTurns = 0
  if (halted && !again) {
    // 멈추라는 말: 답을 기다리는 말이 없어도 도는 차례가 있으면 끊어야 하므로 늘 끊고, 그물을 세운다.
    // 멈춤 대기는 끊긴 차례의 결과가 올 때만 풀리므로, 도는 차례가 있을 때만 세운다.
    const busy = unanswered > 0 || brake.running()
    brake.stop(Date.now(), received, busy)
    if (busy) halting = true
    session.interrupt().catch((e) => console.error('중단 실패:', e))
  }
  if (halting) {
    afterHalt.push(() => onUser(text, screen, fromApp, follow, halted, uid, gate, voices, facts, received, true))
    return
  }
  send({ t: 'busy' })
  // 이 말로 비서의 차례가 열린다. 정지 동안 앱이 버린 것과 어긋나지 않게 맨 앞이 같아도 한 번 다시 알린다.
  activity.turnOpened(true)
  const during = unanswered > 0 && saids.length > 0
  unanswered++
  // 멈춘 사실의 근거로 쓸 마지막 사용자 말. 듣는 담당이 무시한 말과 앱이 보낸 글은 여기까지 오지 않거나 넣지 않는다.
  // 정지 뒤에 받은 사용자 말이 비서에게 넘어가면 그물을 푼다(멈춤 낱말 자체도).
  if (!fromApp) {
    todos.heard(text, gate === 'none' && !halted, facts)
    brake.heard(received)
  }
  if (uid !== undefined && !fromApp && gate !== 'heeded') {
    heardOpen.push({ uid, during: during && !halted })
    // 비서가 표시 없이 그 말대로 움직이면 판정이 나가지 않는다. 비서에게 넘어갔다는 것은 먼저 알려, 앱이 들은 말을 보여 줄 수 있게 한다.
    send({ t: 'weighing', uid })
  }
  if (screen.image) images++
  const guides = index()
  // 바뀌었을 때만 다시 알려 준다.
  const known = guides === shownIndex ? '' : `[익힌 사용법 목록]\n${guides || '없음'}\n\n`
  shownIndex = guides
  const [, app = '', window = ''] = screen.text.match(/^이 모니터의 앞쪽 앱: (.*?)(?: \/ 창: (.*))?$/m) ?? []
  const own = notes.forPlace({ app, window, document: '' })
  // 앞에 있지 않은 프로그램에 대해 아는 것도 쓸 수 있게, 노트가 있는 프로그램의 이름을 알려 준다.
  const noted = notes.names()
  const have = noted.length ? `[노트가 있는 프로그램] ${noted.join(', ')}\n\n` : ''
  const lessons = own ? `${own}\n\n` : ''
  const quick = reflexes(app)
  const saved = quick ? `[저장해 둔 빠른 규칙. reflex 의 load 로 바로 돌린다]\n${quick}\n\n` : ''
  const done = asides.length ? `[앱이 바로 처리한 명령. 이미 끝났다]\n${asides.join('\n')}\n\n` : ''
  asides = []
  const todo = todos.text(undefined, true)
  const plan = todo ? `[할 일 목록]\n${todo}\n\n` : ''
  const label = fromApp ? '앱이 보낸 소식' : halted ? '사용자가 말해서 앱이 조작을 멈췄다' : during ? '하던 일 도중에 들어온 사용자의 말' : '사용자의 말'
  // 말이 끊겨 들어왔는지는 사실만 알려 주고 비서가 정한다.
  const aside = asideFor(gate, during, fromApp, halted)
  const gap = !fromApp && follow ? `\n(바로 앞에 들은 말: "${follow.before}". 그 말이 끝나고 ${follow.after.toFixed(1)}초 뒤에 이 말이 시작됐다.)` : ''
  // 한 덩어리 안에서 목소리가 바뀌었으면 어느 부분이 누구 목소리인지를 말 바로 아래에 둔다.
  const heardAs = voices && !fromApp ? `\n${voices}` : ''
  // 멈춘 일에 묶인 기준 목소리가 있으면 이 말의 목소리 사실을 기록에만 남긴다. 비서 본문에는 싣지 않는다(시험에서 그 줄이 다른 목소리의 새 일까지 막았다). 목소리 사실은 다시 열기 막기에만 쓴다.
  const voiceAs = fromApp ? '' : todos.voiceLine(facts)
  if (voiceAs) console.error(`정지 뒤 목소리 사실: "${text.slice(0, 40)}" ${voiceAs}`)
  const body = `${carryOver}${done}${known}${have}${lessons}${saved}${plan}[지금] ${new Date().toLocaleString('sv-SE')}\n\n[${label}]\n${text}${heardAs}${gap}${aside}\n\n[현재 화면]\n${screen.text}`
  carryOver = ''
  const repeat = text.startsWith(KEEP_MARK)
  if (!repeat) saids.push(fromApp ? text.split('\n')[0]!.slice(0, 360) : text)
  if (heardAs) mixedVoices.push(voices!)
  // 받은 말 자체에는 표기를 넣지 않는다. 할 일 목록과 지난 일 기록에 남는 글이다.
  work.begin(repeat ? `(앱이 시킨 다음 차례) 계속하는 일: ${todos.keeping()?.what ?? ''}` : saids.join(' / ') + mixedVoices.map((v) => `\n${v}`).join(''), app, repeat)
  inbox.push({
    type: 'user',
    parent_tool_use_id: null,
    message: {
      role: 'user',
      content: [
        ...(screen.image
          ? [{ type: 'image' as const, source: { type: 'base64' as const, media_type: 'image/jpeg' as const, data: screen.image } }]
          : []),
        { type: 'text' as const, text: body },
      ],
    },
  })
}

/**
 * 승인을 기다리는 중에 들린 말 하나. 감독과 듣는 담당에게 동시에 묻고 합치는 규칙은 approve.ts 에 있다.
 * 듣는 담당에게는 평소의 사실에, 앱이 묻고 대답을 기다리는 동작을 더해 준다. 바로 앞에 들은 말과 간격은 듣는 담당만 받는다.
 */
const onJudge = makeJudge<Extract<FromApp, { t: 'judge' }>>({
  supervisor: (m) => work.approval(m.what, m.text),
  ...(listener.enabled && {
    listener: (m) => listener.judge({
      text: m.text,
      working: unanswered > 0,
      doing: saids.join(' / ') || (todos.keeping()?.what ?? ''),
      todos: todos.text(),
      lastAnswer: answers.at(-1) ?? recent.at(-1)?.answer ?? '',
      before: m.follow && { text: m.follow.before, after: m.follow.after },
      asking: m.what,
    }),
  }),
  // 분명한 대답이 늦어지지 않게 하는 한도다.
  listenerMs: Number(process.env.LIPSYNC_JUDGE_LISTENER_MS) || 800,
  emit: (j) => send({ t: 'judged', ...j }),
  log: (line) => console.error(line),
})

whenForgotten((gone) => {
  recent = gone ? recent.filter((e) => !gone(e)) : []
  if (!gone) todos.forgetFinished()
  forgetting = true
  // 이 세션이 아직 기억하고 있으므로 끝나는 대로 새로 시작한다.
  renewSoon = true
})
loadRecent()
carryOver = pastText()
whenSearched((q) => work.record(`찾아봄: ${q}`))
work.whenReturned(() => {
  if (deeper || EFFORT_AFTER_RETURN === EFFORT) return
  deeper = true
  session.applyFlagSettings({ effortLevel: EFFORT_AFTER_RETURN }).catch((e) => console.error('생각 깊이를 올리지 못함:', e))
})
// 그물이 풀리면 멈춘 동안 묶어 둔 일정을 다시 알린다.
brake.whenReleased(() => schedule.unhold())
open()
advisor.warm()
listener.warm()
listen((m) => {
  switch (m.t) {
    case 'user':
      // 앱이 지금 일의 기준 목소리로 알려 온 번호(없으면 비움). 이 말 뒤에 멈추는 일에 묶는다.
      todos.base(typeof m.base === 'number' ? m.base : undefined)
      return onUser(m.text, m.screen, m.fromApp === true, m.follow, m.halted === true, m.uid, m.spoken === true ? 'ask' : 'none', typeof m.voices === 'string' && m.voices ? m.voices : undefined, m.heard)
    case 'judge': return onJudge(m)
    case 'watched': return todos.watched(m.id, m.ok ? 'done' : 'failed')
    case 'began': {
      // 사용자가 멈춘 동안 시작하려는 일정: 정지 전에 시각이 된 것은 소모하지 않고 묶고, 정지 뒤에 시각이 된 것은 그물을 푼다.
      const at = schedule.atOf(m.id)
      const since = brake.since()
      if (since !== undefined && at !== undefined && at <= since) return schedule.hold(m.id, since)
      if (at !== undefined) brake.began(at)
      return schedule.started(m.id)
    }
    case 'unschedule':
      try {
        schedule.remove(m.id)
      } catch (e) {
        console.error('일정을 취소하지 못함:', e)
      }
      return
    case 'untrust': return outgoing.untrust(m.host)
    case 'permit':
      // 사용자가 멈춘 동안 묶여 실제로 시작하지 않은 일정의 미리 허락한 범위로는 승인하지 않는다.
      // 앱은 그 일정을 도는 중으로 잡아 둔 채 사용자 일의 승인에 그 범위를 물을 수 있다. 범위 밖으로 답하면 사용자에게 묻게 된다.
      if (schedule.unstartedScope(m.allowed)) {
        console.error('묶여 시작하지 않은 일정의 미리 허락 범위라 쓰지 않음')
        send({ t: 'permitted', ok: false })
        return
      }
      void work.permitted(m.what, m.allowed).then((ok) => send({ t: 'permitted', ok }), () => send({ t: 'permitted', ok: false }))
      return
    case 'result': return settle(m)
    case 'note': return onNote(m.said, m.place)
    case 'forget':
      recent = []
      asides = []
      todos.forgetFinished()
      if (unanswered > 0) {
        forgetting = true
        renewSoon = true
      } else renew()
      return
    case 'interrupt':
      todos.base(typeof m.base === 'number' ? m.base : undefined)
      stopped = true
      pressedAt = Date.now()
      if (unanswered > 0 && saids.length && !todos.pending().length) todos.add(saids.join(' / '), 'now')
      todos.pauseAll('사용자가 멈춤', todos.byButton(pressedAt))
      // 답을 기다리는 말이 없어도 결과 뒤 남은 말로 도는 차례가 있을 수 있어 늘 끊는다. 앱에 조작을 넘기지 않는 그물을 세운다.
      // 도는 차례가 있을 때만 끊긴 차례로 표시한다. 없을 때 세우면 다음 진짜 차례의 답이 버려진다.
      // 말을 넘겼는데 차례 시작 알림이 아직 오지 않은 틈에도 그 말의 결과는 반드시 오므로 답을 기다리는 말 수도 함께 본다(그물과 같은 조건).
      const busy = unanswered > 0 || brake.running()
      if (busy) cutByButton = true
      brake.stop(pressedAt, brake.stamp(), busy)
      session.interrupt().catch((e) => console.error('중단 실패:', e))
  }
})
schedule.start()
send({ t: 'ready' })
session!.supportedModels().then(
  (all) => send({
    t: 'models',
    items: all.map((m) => ({ value: m.resolvedModel ?? m.value, name: m.displayName, about: m.description, efforts: m.supportsEffort === false ? [] : m.supportedEffortLevels ?? DEPTH })),
    model: MODEL,
    effort: EFFORT,
  }),
  (e) => console.error('모델 목록을 받지 못함:', e),
)
