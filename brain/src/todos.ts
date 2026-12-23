import { send, type Heard } from './wire.ts'

/** 여러 일이 겹쳤을 때 하나도 빠뜨리지 않도록 적어 두는 목록. 일이 하나뿐이면 만들지 않는다. */
export type State = 'new' | 'now' | 'later' | 'watch' | 'keep' | 'paused' | 'done' | 'failed' | 'cancelled'
export interface Todo {
  id: number
  what: string
  state: State
  note: string
  at: number
  /** watch 상태일 때 앱이 붙인 번호. */
  watch?: number
  /** keep 상태일 때 다음 차례까지 쉴 시간(초). */
  wait?: number
  /** keep 의 목표를 정한 사용자의 말. 글자 그대로 둔다. 목표를 바꾼 말이 있으면 뒤에 잇는다. */
  asked?: string
  /** 계속하는 동안 사용자가 덧붙인 지시. 대화가 새로 시작돼도 남는다. */
  orders?: string[]
  /** keep 상태일 때 감독이 정한, 이 일을 잘한다는 기준. */
  aim?: string
  /** keep 상태일 때 사용자가 정한 끝나는 때. */
  until?: number
  /** 사용자의 정지나 받은 말로 멈추거나 취소된 때와 그 길. 다른 상태로 바뀌면 지운다. */
  stop?: Stop
  /** 마지막으로 살아난 차례(열린 일이나 계속하는 일이 된 때). 말과 견줄 순번이다. */
  opened?: number
  /** 멈추거나 취소될 때 묶은, 그 일의 기준 목소리 번호(앱이 붙임). 다시 살아나면 지운다. */
  voiceBase?: number
  /** 묶은 뒤 비서에게 넘어간 사용자 말 가운데 마지막으로 분명했던 목소리. 가릴 수 없는 말은 바꾸지 않는다. */
  voiceLast?: Voiced
}

/** 분명했던 목소리 하나: 기준과 같음, 다름, 손으로 넣은 말(글 칸·화면 단추). */
export interface Voiced { fact: 'known' | 'other' | 'typed'; text: string; at: number }

/** filled 는 이 멈춤이 비어 있던 적어 둔 글에 채운 글이다. 멈춘 사실과 같은 뜻이라 사실을 넣는 글에서는 빼고 보인다. */
export interface Stop { at: number; by: string; filled?: string }

const NAMES: Record<State, string> = {
  new: '방금 들어옴', now: '하는 중', later: '차례를 기다림', watch: '끝나기를 기다리는 중',
  keep: '멈출 때까지 계속하는 중', paused: '멈춤', done: '완료', failed: '실패', cancelled: '취소',
}
const KEEP_MS = 2 * 60 * 60 * 1000
const MAX = 30

let items: Todo[] = []
let lastId = 0
/** 말이 넘어온 것과 일이 살아난 것의 앞뒤를 가르는 순번. 같은 밀리초에 일어나도 차례가 갈린다. */
let order = 0

const open = (t: Todo) => t.state === 'new' || t.state === 'now' || t.state === 'later'
const alive = (t: Todo) => open(t) || t.state === 'watch' || t.state === 'keep'

function changed() {
  const now = Date.now()
  items = items.filter((t) => alive(t) || now - t.at < KEEP_MS).slice(-MAX)
  send({ t: 'todos', items: items.filter(alive).map(({ what, state, note }) => ({ what, state, note: state === 'keep' ? note : '' })) })
}

export function add(what: string, state: State, extra: Partial<Todo> = {}): Todo {
  const t: Todo = { id: ++lastId, what: what.slice(0, 200), state, note: '', at: Date.now(), ...extra }
  if (alive(t)) t.opened = ++order
  items.push(t)
  changed()
  return t
}

/** 비서에게 넘어간 사용자의 말 가운데 마지막 것. 앱이 보낸 글은 넣지 않는다. 멈춘 사실의 근거로만 쓴다. */
let lastSaid: { text: string; order: number; typed: boolean } | null = null
/** 이번 차례에 사용자의 말이 넘어왔는지. */
let saidThisTurn = false

/** 앱이 지금 일의 기준 목소리로 알려 온 번호. 일이 멈추거나 취소될 때 그 일에 묶는다. */
let taskBase: number | undefined
export function base(b: number | undefined) {
  taskBase = b
}

/** 묶이지 않은 일이 멈출 때 지금 일의 기준 번호를 묶는다. 이미 묶인 일은 그대로 둔다. */
function bind(t: Todo) {
  if (t.voiceBase !== undefined || taskBase === undefined) return
  t.voiceBase = taskBase
  delete t.voiceLast
}
function unbind(t: Todo) {
  delete t.voiceBase
  delete t.voiceLast
}
const bound = (t: Todo) => t.voiceBase !== undefined && stopping(t.state)

/**
 * 사용자의 말이 비서에게 넘어갔다. typed 는 글 칸에 쓴 말이다(멈춘 사실의 글에 씀).
 * facts 는 앱이 잰 목소리 사실: 묶인 멈춘 일마다 분명한 것(같음, 다름, 손으로 넣은 말)만 적고, 가릴 수 없음은 앞의 것을 그대로 둔다.
 * 마이크 말의 표에 그 일의 번호가 없으면(빈 표 포함) 앱이 그 기준을 더 들고 있지 않은 것이라 묶음을 푼다. 표가 없는 말(앱 소식)은 아무것도 바꾸지 않는다.
 */
export function heard(text: string, typed: boolean, facts?: Heard) {
  lastSaid = { text, order: ++order, typed }
  saidThisTurn = true
  if (facts === undefined) return
  for (const t of items.filter(bound)) {
    const fact = facts === 'typed' ? 'typed' : facts[String(t.voiceBase)]
    if (fact === undefined) {
      unbind(t)
      continue
    }
    if (fact !== 'unsure') t.voiceLast = { fact, text: text.slice(0, 80), at: Date.now() }
  }
}

/** 기록에 남길 한 줄: 묶인 멈춘 일마다 이 말의 목소리. 묶인 일이 없거나 표가 없는 말이면 빈 글. heard 를 부른 뒤에 부른다. */
export function voiceLine(facts?: Heard): string {
  const list = items.filter(bound)
  if (facts === undefined || !list.length) return ''
  if (facts === 'typed') return '글 칸이나 화면 단추로 넣은 말'
  return list.map((t) => `[${t.id}] 기준 ${t.voiceBase}: ${{ known: '같음', other: '다름', unsure: '가릴 수 없음' }[facts[String(t.voiceBase)] ?? 'unsure']}`).join(', ')
}

/** 멈춘 일을 다시 살리려 할 때: 묶여 있고 마지막으로 분명했던 목소리가 다름이면 열지 않는 까닭을 돌려준다. 열어도 되면 null. */
export function reopenBlock(id: number): string | null {
  const t = items.find((i) => i.id === id)
  if (!t || !bound(t) || t.voiceLast?.fact !== 'other') return null
  const last = t.voiceLast
  console.error(`정지 뒤 다시 열기 막음: [${t.id}] 기준 ${t.voiceBase}, 마지막 분명한 목소리 다름 "${last.text}"`)
  return `[${t.id}] '${t.what}' 은 다시 열지 않았다: 멈춘 뒤 마지막으로 분명히 들린 목소리("${last.text}", ${ago(last.at)} 전)가 그 일의 기준 목소리(그 일을 시킨 목소리, 주인이 정해졌으면 주인 목소리)와 달랐다. 이 일은 멈춤 그대로다. 목소리는 1초쯤 넘게 이어진 말에서만 잴 수 있어, 그보다 짧은 말과 여러 목소리가 섞인 덩어리는 이 판정을 바꾸지 않는다. 그 일의 기준 목소리로 1초쯤 넘게 말한 말이 들리거나, 글 칸이나 알약의 이어 하기 단추로 넣은 말이 오면 열린다.`
}

/**
 * 비서의 차례가 끝났다. 사용자의 말 없이 끝난 차례(앱이 시킨 차례)면 마지막 말을 버린다.
 * 말이 넘어온 차례가 그 말을 읽기 전에 끝나도 말은 남아, 이어진 차례에서 멈출 때 쓰인다.
 */
export function turnEnded() {
  if (!saidThisTurn) lastSaid = null
  saidThisTurn = false
}
/** 상태의 한국어 이름. 목록 글과 같은 것. */
export const stateName = (s: State) => NAMES[s]

/** 정지 단추나 Esc 로 멈춘 사실. */
export const byButton = (at: number): Stop => ({ at, by: '사용자가 정지 단추나 Esc 로 멈춤' })

const stopping = (s?: State) => s === 'paused' || s === 'cancelled'

export function set(id: number, patch: Partial<Pick<Todo, 'what' | 'asked' | 'state' | 'note' | 'watch' | 'wait' | 'orders' | 'until'>>): Todo {
  const t = items.find((i) => i.id === id)
  if (!t) throw new Error(`할 일 ${id} 이(가) 없다.`)
  if (patch.state && !stopping(patch.state)) {
    delete t.stop
    unbind(t)
  }
  // 살아 있던 일이 멈추거나 취소될 때, 그 일이 마지막으로 살아난 뒤에 넘어온 말이 있으면 그 말에 따라 멈춘 것으로 적는다.
  // 누구 목소리였는지는 모르므로 받은 말 자체를 적는다.
  else if (stopping(patch.state) && alive(t) && lastSaid && lastSaid.order > (t.opened ?? 0)) {
    t.stop = { at: Date.now(), by: `${lastSaid.typed ? '글 칸에 쓴 말' : '들린 말'} "${lastSaid.text.slice(0, 80)}" 에 따라 비서가 ${patch.state === 'cancelled' ? '취소함' : '멈춤'}` }
  }
  // 살아 있던 일이 멈추거나 취소되면 그때의 기준 목소리 번호를 묶는다.
  if (stopping(patch.state) && alive(t)) bind(t)
  if (patch.state && !alive(t) && alive({ ...t, state: patch.state })) t.opened = ++order
  Object.assign(t, patch, { at: Date.now() })
  changed()
  return t
}

export const pending = () => items.filter(open)
export const keeping = () => items.find((t) => t.state === 'keep')
export const byId = (id: number) => items.find((t) => t.id === id)

/** 계속하는 일에 마감이 있으면 지금 얼마나 남았는지. 조작 결과에 붙여 비서가 때를 알게 한다. */
export function deadline(): string {
  const t = keeping()
  if (!t?.until) return ''
  const left = Math.round((t.until - Date.now()) / 1000)
  if (left <= 0) return '[마감 지남] 사용자가 정한 시간이 다 됐다. 새로 벌이지 말고 지금 하던 것만 마무리한 뒤(저장할 것은 저장) 결과를 알리고 끝낸다.'
  return `[마감] ${left >= 90 ? `${Math.round(left / 60)}분` : `${left}초`} 남음`
}

export function watched(watch: number | null, state: State) {
  for (const t of items) if (t.state === 'watch' && (watch === null || t.watch === watch)) Object.assign(t, { state, at: Date.now() })
  changed()
}

/**
 * 열린 일과 계속하는 일을 모두 멈춘다. 적어 둔 글이 비어 있으면 note 를 적는 것은 지금과 같다(듣는 담당이 받는 글이 바뀌지 않게).
 * 사용자가 멈춘 사실을 받으면 그것을 붙이고, 그때 채운 글(앞서 같은 글로 채운 것 포함)을 기억해 사실을 넣는 글에서 같은 뜻이 두 번 보이지 않게 한다.
 */
export function pauseAll(note: string, stop?: Stop) {
  for (const t of items) {
    if (!open(t) && t.state !== 'keep') continue
    if (stop) t.stop = t.stop ?? { ...stop, ...((!t.note || t.note === note) && { filled: note }) }
    bind(t)
    Object.assign(t, { state: 'paused', note: t.note || note, at: Date.now() })
  }
  changed()
}

export function forgetFinished() {
  items = items.filter(alive)
  changed()
}

function ago(at: number): string {
  const sec = Math.max(0, Math.round((Date.now() - at) / 1000))
  return sec < 90 ? `${sec}초` : sec < 90 * 60 ? `${Math.round(sec / 60)}분` : `${Math.round(sec / 3600)}시간`
}
const stopText = (t: Todo) => (t.stop && stopping(t.state) ? `(${t.stop.by}, ${ago(t.stop.at)} 전)` : '')

/** stops 가 참이면 멈춘 사실과 지난 시간을 상태 바로 뒤에 넣는다. 듣는 담당에게 가는 글에는 넣지 않는다. */
export function text(list = items, stops = false): string {
  return list.map((t) => `[${t.id}] ${NAMES[t.state]}${stops ? stopText(t) : ''}: ${t.what}${t.until ? ` (마감 ${new Date(t.until).toLocaleTimeString('sv-SE').slice(0, 5)})` : ''}${t.note && !(stops && stopText(t) && t.note === t.stop?.filled) ? ` (${t.note})` : ''}${t.asked ? `\n    목표를 정한 사용자의 말: ${t.asked}` : ''}${t.orders?.length ? `\n    목표를 이루는 데 필요하다고 본, 도중에 덧붙인 지시: ${t.orders.join(' / ')}` : ''}${t.aim ? `\n    잘한다는 기준(감독이 정함): ${t.aim}` : ''}`).join('\n')
}
