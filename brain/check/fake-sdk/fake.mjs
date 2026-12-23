// 꾸민 질의. 역할을 지침 글로 가려, 받은 글을 WIRE_TAP 파일에 한 줄씩(역할, 글) 적고 정해진 대로 답한다.
// 비서: 차례마다 차례 시작 알림(system init)을 먼저 낸다. 이번 말 칸(할 일 목록에 남은 지난 말은 읽지 않음)의 표시대로 움직인다.
//   ⟦도구 JSON⟧ 그 맥 도구를 직접 부르고 돌아온 글을 적은 뒤 차례를 마친다.
//   ⟦대기⟧ 멈추라는 신호(interrupt)가 올 때까지 기다렸다가 차례를 마친다. ⟦대기 도구 JSON⟧ 은 신호 뒤 0.3초 있다가 그 도구를 부르고 마친다.
//   ⟦대기오류⟧ 신호가 올 때까지 기다렸다가 결과 없이 오류로 끝난다(CLI 오류를 흉내 냄).
//   ⟦글대기⟧ 글을 쓴 뒤 신호를 기다리고, 신호 뒤 0.3초 있다가 마친다. ⟦한도대기⟧ 는 같되 주고받기 한도에 닿은 결과로 마친다.
//   ⟦늦은시작⟧ 차례 시작 알림을 내기 전에 신호를 기다린다(말을 넘겼는데 차례 시작 알림이 아직 안 온 틈). 신호 뒤 알림과 글을 내고 마친다.
//   ⟦판정 도구 JSON⟧ 그 맥 도구를 부르고 글을 쓴 뒤 끝내기 훅(Stop)을 불러 감독의 판정을 받고 마친다. ⟦판정대기 도구 JSON⟧ 은 판정 뒤 신호를 기다렸다가(판정 도중에 이미 왔으면 기다리지 않음) 0.3초 뒤 마친다. ⟦판정오류 도구 JSON⟧ 은 판정 뒤 결과 없이 오류로 끝난다.
//   ⟦창 도구 JSON⟧ 이 차례는 곧바로 마치고, 이어서 스스로 새 차례를 시작해(남은 말로 도는 차례를 흉내 냄) 신호가 오거나 1.5초가 지나면 그 도구를 부르고 마친다.
//   ⟦창늦은결과⟧ 이 차례는 곧바로 마치고 스스로 새 차례를 시작해, 신호를 받고도 2초 뒤에야 결과를 낸다(입력이 닫힌 옛 대화가 하던 차례를 늦게 마치는 것을 흉내 냄).
//   ⟦도구 JSON⟧ 표시가 여럿이면 적힌 차례대로 모두 부른다. ⟦sleep {"ms":N}⟧ 은 도구가 아니라 그만큼 쉰다.
//   ⟦web {"query":"글","ms":N,"post":false}⟧ 는 도구가 아니라 웹 검색의 앞 훅(PreToolUse)을 부르고 N 밀리초 뒤 뒤 훅(PostToolUse)을 부른다. post 가 false 면 뒤 훅 없이 끝난다(도구가 실패해 뒤 훅이 안 오는 것을 흉내 냄).
//   그 밖에는 짧은 물음으로 답하고 차례를 마친다(물음으로 끝내야 남은 할 일 알림이 쌓여 할 일이 저절로 멈추지 않는다).
//   인수인계 부탁을 받으면 신호가 올 때까지 기다렸다가 글을 쓰고 마친다.
//   옵션에 부분 메시지(includePartialMessages)가 켜져 있으면 도구를 부르기 앞뒤로 진짜 SDK 와 같은 꼴의 흐름 사건(stream_event)을 낸다:
//   그 도구 호출 덩이의 content_block_start(tool_use, 이름은 mcp__서버__도구, 덩이 번호)와 같은 번호의 content_block_stop. 꺼져 있으면 내지 않는다.
//   이번 말에 ⟦기록느림⟧ 이 있으면 둘 사이를 0.3초 쉰다. ⟦기록오류 도구⟧ 는 시작 사건만 내고 결과 없이 오류로 끝난다. ⟦기록대기 도구⟧ 는 시작 사건만 내고 신호를 기다렸다가 0.3초 뒤 끝 사건 없이 마친다.
//   감독은 판정에서 사용자의 말에 ⟦판정기록⟧ 이 있으면 답하기 전에 노트 도구(learn)를 부른다(사건도 같은 규칙).
//   계획 담당은 가장 최근에 들어온 말에 ⟦계획기록⟧ 이 있으면 계획을 적기 전에 노트 도구(learn)를 부른다(사건도 같은 규칙).
//   역할마다 대화를 열 때 부분 메시지가 켜져 있는지도 적는다(partial).
// 듣는 담당: 들린 말 칸에 ⟦들음⟧ 이면 (들음), ⟦무시⟧ 면 (무시), ⟦늦게⟧ 면 0.4초 뒤 (모름), 그 밖에는 곧바로 (모름).
// 감독: 늘 "예". 다만 판정([판정])에서 사용자의 말에 ⟦바로잡음⟧ 이 있으면 바로잡은 답을 붙여 통과시키고, ⟦판정없음⟧ 이면 빈 판정(받지 못함)을 낸다. ⟦판정느림⟧ 이면 0.6초 뒤에 낸다.
//   뜻풀이([뜻풀이])에서 가장 최근에 들어온 말에 ⟦뜻아니오⟧ 면 아니오와 까닭, ⟦뜻없음⟧ 이면 빈 답, ⟦뜻목표⟧ 면 물음에 "이 일의 목표가 이루어졌는가" 가 있을 때만 예(없으면 아니오)를 낸다.
// 계획 담당: 살피기([계획])에서 가장 최근에 들어온 말에 ⟦계획 JSON⟧ 이 있으면 계획 도구(plan)를 그 인자로 부르고 마친다(마지막 것). ⟦계획느림 JSON⟧ 은 2초 뒤에 부른다(앞 일을 보던 늦은 계획). 없으면 답하지 않는다.
// 그 밖의 역할: 답하지 않는다(받은 글만 적음).
// 멈추라는 신호를 받으면 그 사실도 적는다.
import { appendFileSync } from 'node:fs'

const FILE = process.env.WIRE_TAP
const put = (o) => { if (FILE) appendFileSync(FILE, JSON.stringify({ at: Date.now(), ...o }) + '\n') }
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

/** 도구 서버마다 그 도구들의 처리 함수를 이름으로 붙여 둔다. 비서는 자기 맥 도구 서버(mac)의 것만 부른다(감독의 look 등과 섞이지 않게). */
export function keepTools(server, opts) {
  server.handlers = new Map((opts?.tools ?? []).map((t) => [t.name, t.handler]))
  return server
}

function roleOf(system) {
  const s = typeof system === 'string' ? system : JSON.stringify(system ?? '')
  if (s.includes("'듣는 담당'")) return 'listener'
  if (s.includes('음성 비서의 감독이다')) return 'advisor'
  if (s.includes('계획 담당이다')) return 'planner'
  if (s.startsWith('당신은 사용자의 맥을 대신 조작하는 음성 비서다')) return 'assistant'
  return 'other'
}
const textOf = (c) => (typeof c === 'string' ? c : (c ?? []).filter((b) => b.type === 'text').map((b) => b.text).join('\n'))
/** 비서 본문에서 이번에 들어온 말(또는 앱 소식) 칸만 꺼낸다. 할 일 목록에 남은 지난 말의 표시는 읽지 않는다. */
function saidOf(body) {
  const m = body.match(/\n\[(?:사용자의 말|하던 일 도중에 들어온 사용자의 말|사용자가 말해서 앱이 조작을 멈췄다|앱이 보낸 소식)\]\n([\s\S]*?)\n\n\[현재 화면\]/)
  return m ? m[1] : ''
}
const answer = (text) => ({ type: 'assistant', message: { content: [{ type: 'text', text }] } })
const result = { type: 'result', subtype: 'success' }
const init = { type: 'system', subtype: 'init', tools: ['mcp__mac__act'] }

export function fakeQuery({ prompt, options }) {
  const role = roleOf(options?.systemPrompt)
  const partial = options?.includePartialMessages === true
  put({ role, open: true, partial })
  let release = null
  let signalled = false
  let webs = 0
  const hold = () => new Promise((r) => (release = r))
  /** 끝내기 훅(Stop)을 부른다. 진짜 CLI 처럼 차례를 마치려 할 때 한 번. */
  async function stopHooks(last) {
    for (const m of options?.hooks?.Stop ?? []) for (const h of m.hooks) await h({ hook_event_name: 'Stop', last_assistant_message: last }, undefined, { signal: new AbortController().signal })
    put({ role, judged: true })
  }
  async function call(name, json, server = 'mac') {
    const handler = options?.mcpServers?.[server]?.handlers?.get(name)
    const back = handler ? await handler(JSON.parse(json), {}) : { content: [{ type: 'text', text: `도구 ${name} 없음` }] }
    put({ role, tool: name, text: textOf(back?.content) })
  }
  let blocks = 0
  /** 도구 호출 덩이가 써지는 흐름 사건. 부분 메시지가 켜져 있을 때만 낸다. slow 면 시작과 끝 사이를 쉰다. half 면 시작만 낸다. */
  async function* writing(name, server = 'mac', slow = false, half = false) {
    if (!partial) return
    // 진짜 SDK 에서 도구 호출 하나만 든 메시지의 덩이 번호는 0 이었다(real-bench 로 본 꼴: mcp__mac__learn, 덩이 0).
    const index = 0
    blocks++
    const event = (e) => ({ type: 'stream_event', event: e, parent_tool_use_id: null })
    yield event({ type: 'content_block_start', index, content_block: { type: 'tool_use', id: `tool-${blocks}`, name: `mcp__${server}__${name}`, input: {} } })
    if (half) return
    if (slow) await sleep(300)
    yield event({ type: 'content_block_stop', index })
  }
  /** 웹 검색의 앞뒤 훅을 부른다. */
  async function web({ query = '시험으로 꾸민 검색', ms = 0, post = true }) {
    const input = { tool_name: 'WebSearch', tool_input: { query }, tool_use_id: `web-${++webs}` }
    const fire = async (event, more = {}) => {
      for (const m of options?.hooks?.[event] ?? []) for (const h of m.hooks) await h({ hook_event_name: event, ...input, ...more }, input.tool_use_id, { signal: new AbortController().signal })
    }
    await fire('PreToolUse')
    await sleep(ms)
    if (post) await fire('PostToolUse', { tool_response: [] })
    put({ role, web: query })
  }
  async function* run() {
    const source = typeof prompt === 'string' ? [{ message: { content: prompt } }] : prompt
    for await (const m of source) {
      signalled = false
      const text = textOf(m?.message?.content)
      put({ role, text })
      if (role === 'listener') {
        const heard = text.split('[들린 말]\n').at(-1) ?? ''
        if (heard.includes('⟦늦게⟧')) await sleep(400)
        yield answer(heard.includes('⟦들음⟧') ? '(들음)' : heard.includes('⟦무시⟧') ? '(무시)' : '(모름)')
        yield result
        continue
      }
      if (role === 'advisor') {
        if (/^\[뜻풀이\]$/m.test(text)) {
          const latest = text.match(/^(?:가장 최근에 들어온 말|사용자의 말[^:\n]*): ([\s\S]*?)(?:\n\n|$)/m)?.[1] ?? ''
          const no = '아니오\n시험으로 꾸민 까닭: 아직 끝낼 때가 아니다.'
          yield answer(latest.includes('⟦뜻없음⟧') ? '' : latest.includes('⟦뜻아니오⟧') ? no : latest.includes('⟦뜻목표⟧') && !text.includes('이 일의 목표가 이루어졌는가') ? no : '예\n시험으로 꾸민 까닭: 끝낼 때다.')
          yield result
          continue
        }
        if (/^\[판정\]$/m.test(text)) {
          if (text.includes('⟦판정느림⟧')) await sleep(600)
          if (text.includes('⟦판정기록⟧')) {
            yield* writing('learn', 'eyes', true)
            await call('learn', JSON.stringify({ add: [{ kind: '방법', text: '시험으로 꾸민 감독의 노트 한 줄' }], remove: [] }), 'eyes')
          }
          yield answer(text.includes('⟦판정없음⟧') ? '' : text.includes('⟦바로잡음⟧') ? '예\n답: 시험으로 바로잡은 답' : '예\n시험으로 꾸민 답')
        } else yield answer('예\n시험으로 꾸민 답')
        yield result
        continue
      }
      if (role === 'planner') {
        // 사실 묶음에서 가장 최근에 들어온 말만 본다(처음 시킨 말에 남은 표시를 다시 쓰지 않게).
        const latest = text.match(/^(?:가장 최근에 들어온 말|사용자의 말[^:\n]*): ([\s\S]*?)(?:\n\n|$)/m)?.[1] ?? ''
        const plan = [...latest.matchAll(/⟦계획(느림)? (\{[\s\S]*?\})⟧/g)].at(-1)
        if (!/^\[계획\]$/m.test(text) || !plan) continue
        if (plan[1]) await sleep(2000)
        if (latest.includes('⟦계획기록⟧')) {
          yield* writing('learn', 'desk', true)
          await call('learn', JSON.stringify({ add: [{ kind: '방법', text: '시험으로 꾸민 계획 담당의 노트 한 줄' }], remove: [] }), 'desk')
        }
        yield* writing('plan', 'desk')
        await call('plan', JSON.stringify({ done: [], now: [], later: [], ...JSON.parse(plan[2]) }), 'desk')
        yield answer('')
        yield result
        continue
      }
      if (role !== 'assistant') continue
      if (saidOf(text).includes('⟦늦은시작⟧')) {
        await hold()
        put({ role, init: true })
        yield init
        yield answer('시험으로 꾸민 늦게 시작한 차례의 글')
        yield result
        continue
      }
      put({ role, init: true })
      yield init
      if (text.startsWith('[앱 알림] 이 대화가 길어져')) {
        await hold()
        yield answer('시험으로 꾸민 인수인계')
        yield result
        continue
      }
      const said = saidOf(text)
      if (said.includes('⟦글대기⟧') || said.includes('⟦한도대기⟧')) {
        yield answer('시험으로 꾸민 끊긴 차례의 글')
        await hold()
        await sleep(300)
        yield said.includes('⟦한도대기⟧') ? { ...result, subtype: 'error_max_turns' } : result
        continue
      }
      if (said.includes('⟦대기오류⟧')) {
        await hold()
        throw new Error('시험으로 꾸민 CLI 오류')
      }
      const slow = said.includes('⟦기록느림⟧')
      let d = said.match(/⟦기록(오류|대기) (\w+)⟧/)
      if (d) {
        yield* writing(d[2], 'mac', false, true)
        if (d[1] === '오류') throw new Error('시험으로 꾸민 쓰는 도중의 CLI 오류')
        await hold()
        await sleep(300)
        yield result
        continue
      }
      d = said.match(/⟦대기(?: (\w+) ([\s\S]*?))?⟧/)
      if (d) {
        await hold()
        if (d[1]) { await sleep(300); await call(d[1], d[2]) }
        yield result
        continue
      }
      d = said.match(/⟦판정(대기|오류)? (\w+) ([\s\S]*?)⟧/)
      if (d) {
        yield* writing(d[2])
        await call(d[2], d[3])
        const last = '시험으로 꾸민 판정 받은 차례의 글'
        yield answer(last)
        await stopHooks(last)
        if (d[1] === '오류') throw new Error('시험으로 꾸민 판정 뒤 CLI 오류')
        if (d[1]) {
          if (!signalled) await hold()
          await sleep(300)
        }
        yield result
        continue
      }
      if (said.includes('⟦창늦은결과⟧')) {
        yield answer('알겠어요. 더 할 것이 있을까요?')
        yield result
        put({ role, init: true })
        yield init
        await hold()
        await sleep(2000)
        put({ role, late: true })
        yield result
        continue
      }
      d = said.match(/⟦창 (\w+) ([\s\S]*?)⟧/)
      if (d) {
        yield answer('알겠어요. 더 할 것이 있을까요?')
        yield result
        put({ role, init: true })
        yield init
        await Promise.race([hold(), sleep(1500)])
        await call(d[1], d[2])
        yield result
        continue
      }
      for (const [, name, json] of said.matchAll(/⟦(\w+) ([\s\S]*?)⟧/g)) {
        if (name === 'sleep') await sleep(JSON.parse(json).ms)
        else if (name === 'web') await web(JSON.parse(json))
        else {
          yield* writing(name, 'mac', slow)
          await call(name, json)
        }
      }
      // 물음으로 끝내 두뇌가 남은 할 일을 이어 시키지 않게 한다(앱 차례가 쌓여 할 일이 저절로 멈추지 않도록).
      yield answer('알겠어요. 더 할 것이 있을까요?')
      yield result
    }
  }
  // 멈추라는 신호는 기다리던 차례를 풀어 준다. 그 밖의 손잡이(모델 목록, 생각 깊이 등)는 빈 값을 돌려준다.
  return new Proxy(run(), {
    get(t, k) {
      if (k === 'interrupt') return () => { signalled = true; put({ role, interrupt: true }); release?.(); release = null; return Promise.resolve() }
      if (k === 'close') return () => release?.()
      if (k in t) { const v = t[k]; return typeof v === 'function' ? v.bind(t) : v }
      if (k === 'then') return undefined
      return () => Promise.resolve([])
    },
  })
}
