// 꾸민 질의. 역할을 지침 글로 가려, 받은 글을 WIRE_TAP 파일에 한 줄씩(역할, 글) 적고 정해진 대로 답한다.
// 비서: 사용자의 말 칸에 ⟦대기⟧ 가 있으면 멈추라는 신호(interrupt)가 올 때까지 답하지 않는다. ⟦도구 이름 JSON⟧ 이 있으면 그 맥 도구를 직접 부르고 돌아온 글을 적는다. 그 밖에는 짧은 물음으로 답하고 차례를 마친다.
// 듣는 담당: 늘 (모름). 감독: 늘 "예". 계획 담당과 그 밖의 역할: 답하지 않는다(받은 글만 적음).
import { appendFileSync } from 'node:fs'

const FILE = process.env.WIRE_TAP
const put = (o) => { if (FILE) appendFileSync(FILE, JSON.stringify({ at: Date.now(), ...o }) + '\n') }
const tools = new Map()

/** 맥 도구의 처리 함수를 이름으로 들고 있는다. 대화를 새로 열 때마다 새로 만들어지므로 마지막 것을 쓴다. */
export function keepTool(def) {
  tools.set(def.name, def.handler)
  return def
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

export function fakeQuery({ prompt, options }) {
  const role = roleOf(options?.systemPrompt)
  put({ role, open: true })
  let release = null
  async function* run() {
    const source = typeof prompt === 'string' ? [{ message: { content: prompt } }] : prompt
    for await (const m of source) {
      const text = textOf(m?.message?.content)
      put({ role, text })
      if (role === 'listener') { yield answer('(모름)'); yield result; continue }
      if (role === 'advisor') { yield answer('예\n시험으로 꾸민 답'); yield result; continue }
      if (role !== 'assistant') continue
      const said = saidOf(text)
      if (said.includes('⟦대기⟧')) {
        await new Promise((r) => (release = r))
        release = null
        yield result
        continue
      }
      const call = said.match(/⟦(\w+) ([\s\S]*?)⟧/)
      if (call) {
        const handler = tools.get(call[1])
        const back = handler ? await handler(JSON.parse(call[2]), {}) : { content: [{ type: 'text', text: `도구 ${call[1]} 없음` }] }
        put({ role, tool: call[1], text: textOf(back?.content) })
      }
      // 물음으로 끝내 두뇌가 남은 할 일을 이어 시키지 않게 한다(앱 차례가 쌓여 할 일이 저절로 멈추지 않도록).
      yield answer('알겠어요. 더 할 것이 있을까요?')
      yield result
    }
  }
  // 멈추라는 신호는 기다리던 차례를 끝낸다. 그 밖의 손잡이(모델 목록, 생각 깊이 등)는 빈 값을 돌려준다.
  return new Proxy(run(), {
    get(t, k) {
      if (k === 'interrupt') return () => { release?.(); return Promise.resolve() }
      if (k === 'close') return () => release?.()
      if (k in t) { const v = t[k]; return typeof v === 'function' ? v.bind(t) : v }
      if (k === 'then') return undefined
      return () => Promise.resolve([])
    },
  })
}
