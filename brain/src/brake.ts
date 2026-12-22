/**
 * 정지 뒤 조작을 앱에 넘기지 않는 그물(막힘)과, 두뇌가 아는 "CLI 의 차례가 돈다".
 * 정지 단추·Esc 나 멈춤 낱말을 받으면 서고, 정지 뒤에 받은 사용자 말이 비서에게 넘어가거나 정지 뒤에 시각이 된 일정이 시작되면 풀린다.
 * 정지 때 돌던 차례가 있으면 그 차례의 결과가 올 때까지 풀기를 미룬다. 끊기는 중인 옛 차례의 남은 조작이 새 말에 묻어 가지 않게 한다.
 * 화면도 모델도 모르고 값만 다룬다.
 */

/** 막는 조작: 맥을 바꾸거나 뒤에서 스스로 움직이게 하는 것. 보기(look, peek, menus)와 설정은 막지 않는다. */
const STOPS = new Set(['act', 'reflex', 'watch'])
export const BLOCKED = '사용자가 정지 단추나 멈추라는 말로 멈춘 뒤라 이 조작은 하지 않았다. 사용자가 다시 말할 때까지 조작하지 않는다.'

/** CLI 의 차례가 돌고 있는지. 차례 시작 알림에서 켜고 결과에서 끈다. 답을 기다리는 말 수(unanswered)는 결과 하나에 0 이 되어 결과 뒤 남은 말로 도는 차례를 모른다. */
let turning = false
/** 막힘. at 은 선 때(일정 시각과 견줌), order 는 선 차례(받은 말과 견줌), waiting 은 그때 돌던 차례가 아직 끝나지 않았는지, release 는 풀기를 미뤄 두었는지. */
let held: { at: number; order: number; waiting: boolean; release: boolean } | null = null
/** 앱에서 말을 받거나 정지를 받을 때마다 하나씩 올리는 순번. 같은 밀리초에 일어나도 앞뒤가 갈린다. */
let tick = 0
/** 지금의 순번을 하나 올려 돌려준다. 앱에서 말을 받은 때와 정지를 받은 때를 이것으로 적는다. */
export const stamp = () => ++tick
let onRelease = () => {}

export const whenReleased = (f: () => void) => void (onRelease = f)
export const running = () => turning
export const blocked = () => held !== null
/** 막힘이 선 때. 서 있지 않으면 undefined. */
export const since = () => held?.at
/** 이 조작을 앱에 넘기지 않을지. */
export const blocks = (name: string) => held !== null && STOPS.has(name)

export function turnStarted() {
  turning = true
}

/** 차례가 끝났다(결과, 오류, 대화 바꿈). 막힘이 설 때 돌던 차례였으면 미뤄 둔 풀기를 한다. */
export function turnEnded() {
  turning = false
  if (!held?.waiting) return
  held.waiting = false
  if (held.release) free()
}

/** 정지를 받았다. at: 그 시각, order: 그 순번(멈춤 낱말이면 그 말을 받은 순번), busy: 그때 돌던 차례(또는 답을 기다리는 말)가 있는지. 다시 받으면 그때부터 새로 선다. */
export function stop(at: number, order: number, busy: boolean) {
  held = { at, order, waiting: busy, release: false }
}

/** 사용자의 말이 비서에게 넘어갔다. received: 두뇌가 앱에서 그 말을 받은 순번. 정지와 같거나 뒤에 받은 말만 푼다. */
export function heard(received: number) {
  if (held && received >= held.order) want()
}

/** 일정이 시작됐다. at: 그 일정의 시각. 정지 뒤에 시각이 된 일정이면 푼다. */
export function began(at: number) {
  if (held && at > held.at) want()
}

function want() {
  if (!held) return
  if (held.waiting) held.release = true
  else free()
}

function free() {
  held = null
  onRelease()
}
