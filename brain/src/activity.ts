import { send, type ToApp } from './wire.ts'

/**
 * 지금 도는 활동의 장부. 조작이 나가지 않는 동안 두뇌가 실제로 하고 있는 일을 앱에 사실로 알린다.
 * 맨 앞 활동 하나만 정해, 바뀔 때만 doing 한 줄을 보낸다. 글이 아니라 종류를 보내고 낱말은 앱이 정한다.
 * 화면도 모델도 모르고 값만 다룬다. 기다리지 않고 시계도 쓰지 않는다.
 */
export type Who = 'assistant' | 'advisor' | 'planner'
export type What = 'review' | 'consult' | 'aim' | 'wrap' | 'permit' | 'think' | 'search' | 'record' | 'plan' | 'handoff'

/** key 는 웹 조사의 도구 부름 번호, 기록 쓰기의 덩이 번호. 늦게 온 옛 끝이 새 것을 지우지 않게 한다. */
interface Entry { id: number; who: Who; what: What; key?: string }

/** 시작한 차례대로 든 활동. 비서의 생각(think)은 여기 넣지 않고 차례와 조작 수에서 끌어낸다. */
let open: Entry[] = []
let nextId = 1
/** 비서의 차례가 열려 있는지. 말을 넘길 때와 차례 시작 알림에서 열고, 결과와 대화 바꿈에서 닫는다. */
let turning = false
/** 앱에 나가 아직 돌아오지 않은 비서의 조작 수. */
let out = 0
/** 마지막으로 보낸 것(종류와 누구). */
let sent = ''
let emit: (m: ToApp) => void = send

/** 주인에 묶인 것: 웹 조사와 기록 쓰기. 끝 신호가 안 올 수 있어, 그 주인의 활동이 끝나거나(감독, 계획 담당) 차례가 닫히거나 다음 조작이 나갈 때(비서) 함께 지운다. */
const tied = (e: Entry) => e.what === 'search' || e.what === 'record'
/** 뒤에서 도는 것: 계획 살피기와 계획 담당의 웹 조사·기록 쓰기. 그 밖의 활동은 조작을 막는다. */
const behind = (e: Entry) => e.who === 'planner'
/** 비서의 차례에 묶인 것. 차례가 닫히면 끝 신호가 없어도 지운다. */
const bound = (e: Entry) => e.what === 'review' || e.what === 'consult' || e.what === 'aim' || e.what === 'handoff' || (tied(e) && e.who === 'assistant')

/** 맨 앞: 조작을 막는 활동 가운데 가장 늦게 시작한 것, 없으면 조작이 나가 있을 때는 없음, 차례가 열려 있으면 비서의 생각, 닫혀 있으면 뒤에서 도는 것. */
function front(): { who: Who; what: What } | undefined {
  const blocking = open.findLast((e) => !behind(e))
  if (blocking) return blocking
  if (out > 0) return undefined
  if (turning) return { who: 'assistant', what: 'think' }
  return open.findLast(behind)
}

/** 맨 앞을 다시 셈해 앞서 보낸 것과 다를 때만 보낸다. again 이면 같아도 보낸다. */
function update(again = false) {
  const now = front()
  const mark = now ? `${now.what} ${now.who}` : ''
  if (mark === sent && !again) return
  sent = mark
  emit(now ? { t: 'doing', what: now.what, who: now.who } : { t: 'doing', what: '' })
}

/** 활동 하나를 지운다. 감독이나 계획 담당의 활동이 끝나면 그 주인에 묶인 것(웹 조사, 기록 쓰기)도 함께 지운다. */
function drop(e: Entry) {
  open = open.filter((o) => o !== e && !(!tied(e) && e.who !== 'assistant' && tied(o) && o.who === e.who))
}

/** 주인에 묶인 것을 시작한다. 감독·계획 담당의 것은 그 주인의 활동이 도는 동안에만, 비서의 것은 차례가 열려 있을 때만 시작한다(끊긴 뒤 늦게 온 신호가 남지 않게). */
function tie(who: Who, what: 'search' | 'record', key: string) {
  if (who === 'assistant' ? !turning : !open.some((e) => e.who === who && !tied(e))) return
  open = open.filter((e) => !(e.what === what && e.who === who))
  open.push({ id: nextId++, who, what, key })
  update()
}

/** 주인에 묶인 것을 끝낸다. 그 부름(key)의 것이 남아 있을 때만 지운다. key 를 비우면 그 주인의 것을 모두 지운다. */
function untie(who: Who, what: 'search' | 'record', key?: string) {
  const before = open.length
  open = open.filter((o) => !(o.what === what && o.who === who && (key === undefined || o.key === key)))
  if (open.length !== before) update()
}

/** 활동을 시작한다. 돌려준 번호로 끝낸다. */
export function begin(who: Who, what: Exclude<What, 'think' | 'search' | 'record'>): number {
  const id = nextId++
  open.push({ id, who, what })
  update()
  return id
}

/** 활동을 끝낸다. 이미 지워진 번호면 아무 일도 하지 않는다(여러 번 불러도 되고, 늦게 온 끝이 새 차례의 것을 지우지 않는다). */
export function end(id: number) {
  const e = open.find((o) => o.id === id)
  if (!e) return
  drop(e)
  update()
}

/** 기다리는 일을 활동으로 감싸 돌린다. 오류로 끝나도 끝을 낸다. */
export async function during<T>(who: Who, what: Exclude<What, 'think' | 'search' | 'record'>, run: () => Promise<T>): Promise<T> {
  const id = begin(who, what)
  try {
    return await run()
  } finally {
    end(id)
  }
}

/** 웹 조사가 시작됐다(앞 훅). 같은 주인의 앞선 조사는 닫는다. */
export const searchBegan = (who: Who, key: string) => tie(who, 'search', key)

/** 웹 조사가 끝났다(뒤 훅, 실패 훅). */
export const searchEnded = (who: Who, key: string) => untie(who, 'search', key)

/** 쓰는 동안을 기록 중으로 알리는 도구(이름의 마지막 "__" 뒤). 노트와 사용법 저장이다. 일지(plan)를 쓰는 동안은 계획 중이 사실에 맞아 넣지 않는다. */
const RECORDS = new Set(['learn', 'save_guide'])

/** 부분 메시지의 흐름 사건 가운데 여기서 보는 칸. */
export interface StreamEvent { type: string; index?: number; content_block?: { type: string; name?: string } }

/**
 * 그 대화가 흘려보낸 사건 하나. 기록 도구의 호출이 써지기 시작하면(덩이 시작) 기록 쓰기를 열고, 같은 번호의 덩이 끝에서 닫는다.
 * 끊기거나 한도에 닿으면 덩이 끝이 안 올 수 있어, 같은 대화의 다음 메시지 시작에서도 닫는다. 시작한 것이면 true.
 */
export function streamed(who: Who, e: StreamEvent): boolean {
  if (e.type === 'message_start') untie(who, 'record')
  else if (e.type === 'content_block_stop') untie(who, 'record', String(e.index))
  else if (e.type === 'content_block_start' && e.content_block?.type === 'tool_use' && RECORDS.has((e.content_block.name ?? '').split('__').at(-1)!)) {
    tie(who, 'record', String(e.index))
    return true
  }
  return false
}

/** 그 대화의 차례가 끝났다(결과). 끝 없이 남은 기록 쓰기를 닫는다. */
export const recordsClosed = (who: Who) => untie(who, 'record')

/** 비서의 차례가 열렸다. again: 사용자의 말을 받아 여는 자리라 맨 앞이 같아도 한 번 다시 보낸다(정지 동안 앱이 버린 것과 어긋난 채 남지 않게). */
export function turnOpened(again = false) {
  turning = true
  update(again)
}

/** 비서의 차례가 닫혔다(결과, 오류, 대화 바꿈). 그 차례에 묶인 것은 끝 신호를 기다리지 않고 지운다. */
export function turnClosed() {
  turning = false
  for (const e of open.filter(bound)) drop(e)
  update()
}

/** 쉰다고 알리는 자리의 허리띠. 차례가 닫혀 있는데 차례에 묶인 것이 남아 있으면 지운다. */
export function idled() {
  if (turning) return
  for (const e of open.filter(bound)) drop(e)
  update()
}

/** 비서의 조작이 앱에 나간다. 끝 신호 없이 남은 비서의 웹 조사와 기록 쓰기는 여기서 닫는다. */
export function opOut() {
  out++
  open = open.filter((e) => !(tied(e) && e.who === 'assistant'))
  update()
}

/** 비서의 조작이 돌아왔다. */
export function opBack() {
  out = Math.max(0, out - 1)
  update()
}

/** 점검용: 보내는 곳을 바꾼다. null 이면 되돌린다. */
export function sendWith(f: ((m: ToApp) => void) | null) {
  emit = f ?? send
}
