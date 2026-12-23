import { send, type ToApp } from './wire.ts'

/**
 * 지금 도는 활동의 장부. 조작이 나가지 않는 동안 두뇌가 실제로 하고 있는 일을 앱에 사실로 알린다.
 * 맨 앞 활동 하나만 정해, 바뀔 때만 doing 한 줄을 보낸다. 글이 아니라 종류를 보내고 낱말은 앱이 정한다.
 * 화면도 모델도 모르고 값만 다룬다. 기다리지 않고 시계도 쓰지 않는다.
 */
export type Who = 'assistant' | 'advisor' | 'planner'
export type What = 'review' | 'consult' | 'aim' | 'wrap' | 'permit' | 'think' | 'search' | 'plan' | 'handoff'

/** key 는 웹 조사의 도구 부름 번호. 늦게 온 옛 끝이 새 조사를 지우지 않게 한다. */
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

/** 뒤에서 도는 것: 계획 살피기와 계획 담당의 웹 조사. 그 밖의 활동은 조작을 막는다. */
const behind = (e: Entry) => e.who === 'planner'
/** 비서의 차례에 묶인 것. 차례가 닫히면 끝 신호가 없어도 지운다. */
const bound = (e: Entry) => e.what === 'review' || e.what === 'consult' || e.what === 'aim' || e.what === 'handoff' || (e.what === 'search' && e.who === 'assistant')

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

/** 활동 하나를 지운다. 감독이나 계획 담당의 활동이 끝나면 그 주인의 웹 조사도 함께 지운다(뒤 훅이 안 올 수 있다). */
function drop(e: Entry) {
  open = open.filter((o) => o !== e && !(e.what !== 'search' && e.who !== 'assistant' && o.what === 'search' && o.who === e.who))
}

/** 활동을 시작한다. 돌려준 번호로 끝낸다. */
export function begin(who: Who, what: Exclude<What, 'think' | 'search'>): number {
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
export async function during<T>(who: Who, what: Exclude<What, 'think' | 'search'>, run: () => Promise<T>): Promise<T> {
  const id = begin(who, what)
  try {
    return await run()
  } finally {
    end(id)
  }
}

/**
 * 웹 조사가 시작됐다(앞 훅). 같은 주인의 앞선 조사는 닫는다.
 * 감독·계획 담당의 조사는 그 주인의 활동이 도는 동안에만, 비서의 조사는 차례가 열려 있을 때만 시작한다(끊긴 뒤 늦게 온 훅이 남지 않게).
 */
export function searchBegan(who: Who, key: string) {
  if (who === 'assistant' ? !turning : !open.some((e) => e.who === who && e.what !== 'search')) return
  open = open.filter((e) => !(e.what === 'search' && e.who === who))
  open.push({ id: nextId++, who, what: 'search', key })
  update()
}

/** 웹 조사가 끝났다(뒤 훅, 실패 훅). 그 부름의 것이 남아 있을 때만 지운다. */
export function searchEnded(who: Who, key: string) {
  const e = open.find((o) => o.what === 'search' && o.who === who && o.key === key)
  if (!e) return
  drop(e)
  update()
}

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

/** 비서의 조작이 앱에 나간다. 뒤 훅 없이 남은 비서의 웹 조사는 여기서 닫는다. */
export function opOut() {
  out++
  open = open.filter((e) => !(e.what === 'search' && e.who === 'assistant'))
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
