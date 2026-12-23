import { constants } from 'node:os'
import * as brake from './brake.ts'
import { createInterface } from 'node:readline'

export type AppTool = 'act' | 'look' | 'peek' | 'menus' | 'reflex' | 'watch' | 'unwatch' | 'speak' | 'watch_me' | 'hide' | 'voice'

export interface Screen { image?: string; text: string }

/** 조작이 끝났을 때 앞에 있던 창. document 는 파일 경로나 웹 주소. */
export interface Place { app: string; window: string; document: string }

/** 앞 말이 끝나고 after 초 만에 이어진 말이다. 한 문장이 쉬는 사이에 끊겼을 수 있다. */
export interface Follow { before: string; after: number }

/** 앱이 들고 있는 기준 목소리 번호마다 이 말의 목소리: 같음(known), 다름(other), 가릴 수 없음(unsure). 글 칸·화면 단추로 넣은 말은 'typed'. */
export type Heard = Record<string, 'known' | 'other' | 'unsure'> | 'typed'

export type FromApp =
  /**
   * spoken 은 마이크로 들은 말이다. 글로 입력한 말과 달리 비서에게 한 말이 아닐 수 있다.
   * voices 는 그 말 한 덩어리 안에서 목소리가 바뀌었을 때만 온다. 어느 부분이 누구 목소리로 들렸는지 앱이 소리로 재어 적은 한 줄이다.
   * base 는 앱이 지금 일의 기준 목소리(주인, 또는 일을 시킨 목소리)에 붙인 번호다. 두뇌가 멈추는 일에 묶는다.
   * heard 는 마이크 말이면 늘 온다(앱이 기준을 하나도 들고 있지 않으면 빈 표). 글 칸·화면 단추로 넣은 말은 'typed', 앱이 보낸 소식에는 없다. 그래서 마이크 말·글 칸·앱 소식을 이것으로 가른다(spoken 은 멈춤 낱말 말에서 거짓이라 가르지 못함).
   */
  | { t: 'user'; text: string; screen: Screen; fromApp?: boolean; follow?: Follow; halted?: boolean; uid?: number; spoken?: boolean; voices?: string; base?: number; heard?: Heard }
  /** 승인을 기다리는 중에 들린 말. qid 는 물음 번호, uid 는 말 번호이고 판정에 그대로 돌려준다. follow 는 듣는 담당에게만 준다. */
  | { t: 'judge'; text: string; what: string; qid?: number; uid?: number; follow?: Follow }
  | { t: 'result'; id: number; text: string; image?: string; film?: string; error?: boolean; place?: Place }
  | { t: 'forget' }
  | { t: 'watched'; id: number; ok: boolean }
  | { t: 'note'; said: string; place?: Place }
  /** base: 멈출 때 하던 일의 기준 목소리 번호. */
  | { t: 'interrupt'; base?: number }
  /** 설정 창에서 일정을 취소했다. */
  | { t: 'unschedule'; id: number }
  /** 설정 창에서 허락한 사이트를 지웠다. */
  | { t: 'untrust'; host: string }
  | { t: 'began'; id: number }
  | { t: 'permit'; what: string; allowed: string }

export type ToApp =
  | { t: 'ready' }
  /** 이 계정으로 쓸 수 있는 모델과 지금 쓰는 것. 설정 창이 보여 준다. */
  | { t: 'models'; items: { value: string; name: string; about: string; efforts: string[] }[]; model: string; effort: string }
  | { t: 'busy' }
  | { t: 'idle' }
  | { t: 'halted' }
  | { t: 'judged'; ok: boolean | null; text: string; qid?: number; uid?: number }
  /** 들은 말 하나를 비서가 자기에게 한 말로 받아들였는지. 앱이 주인 목소리를 익히는 데 쓴다. */
  /** voice 는 목소리가 섞인 말을 받아들였을 때, 듣는 담당이 지시였다고 본 목소리의 차례(첫째가 1)다. 가리지 못했으면 없다. */
  | { t: 'heard'; uid: number; heeded: boolean; voice?: number }
  /** 듣는 담당이 가리지 못해 비서가 직접 읽고 있는 말. 판정은 뒤에 heard 로 따로 온다. */
  | { t: 'weighing'; uid: number }
  | { t: 'todos'; items: { what: string; state: string; note: string }[] }
  | { t: 'continue'; text: string; after?: number }
  | { t: 'say'; text: string }
  | { t: 'step'; text: string }
  /**
   * 조작이 나가지 않는 동안 두뇌가 지금 하고 있는 일(맨 앞 하나). what 은 종류이고 화면 낱말은 앱이 정한다. 빈 글이면 보일 활동이 없다.
   * 종류: review(끝내도 되는지 판정) consult(상담) aim(기준 정하기) wrap(한도에 닿아 마무리) permit(미리 허락 판단) think(비서의 생각) search(웹 조사) record(노트·사용법을 쓰는 중) plan(계획 살피기) handoff(인수인계 쓰기).
   * who 는 그 일을 하는 쪽이다.
   */
  | { t: 'doing'; what: string; who?: 'assistant' | 'advisor' | 'planner' }
  | { t: 'call'; id: number; name: AppTool; args: unknown }
  | { t: 'error'; message: string; auth: boolean }
  | { t: 'schedule'; next: number | null; count: number }
  | { t: 'due'; id: number; text: string; what: string; level: string; allowed: string; late: number; force: boolean }
  | { t: 'undue'; id: number }
  | { t: 'permitted'; ok: boolean }

/** 끝나는 중이면 더 내보내지 않는다. */
let leaving = false

export function send(message: ToApp): void {
  if (leaving) return
  process.stdout.write(JSON.stringify(message) + '\n')
}

/**
 * 두뇌를 끝낸다. process.exit 로 나가야 SDK 가 띄운 claude 자식을 끈다. 신호의 기본 처리로 죽으면 하던 차례의 자식이 남는다.
 * 아직 다 내보내지 못한 줄이 있으면 마저 내보내고 나간다. 앱이 읽지 않으면 0.5초만 기다린다.
 */
function leave(code: number) {
  if (leaving) return
  leaving = true
  if (!process.stdout.writableLength) process.exit(code)
  setTimeout(() => process.exit(code), 500)
  process.stdout.write('', () => process.exit(code))
}

export function listen(onMessage: (m: FromApp) => void): void {
  const lines = createInterface({ input: process.stdin })
  lines.on('line', (line) => {
    if (!line.trim()) return
    try {
      onMessage(JSON.parse(line) as FromApp)
    } catch (e) {
      console.error('앱 메시지를 처리하지 못함:', e)
    }
  })
  // 앱이 죽으면 두뇌도 함께 끝난다.
  lines.on('close', () => leave(0))
  // 앱이 끄거나 터미널이 닫혀도 같은 길로 나간다. 두 번 받아도 한 번만 나간다.
  for (const sig of ['SIGTERM', 'SIGINT', 'SIGHUP'] as const) process.on(sig, () => leave(128 + constants.signals[sig]))
}

type Result = Extract<FromApp, { t: 'result' }>
const waiting = new Map<number, (r: Result) => void>()
let nextId = 1

/** 앱에 조작을 맡기는 단 한 곳. 사용자가 멈춘 뒤 막힘이 풀리기 전에는 맥을 바꾸는 조작을 앱에 보내지 않고 멈췄다는 사실을 돌려준다. */
export function callApp(name: AppTool, args: unknown): Promise<Result> {
  if (brake.blocks(name)) return Promise.resolve({ t: 'result', id: 0, text: brake.BLOCKED, error: true })
  const id = nextId++
  return new Promise((resolve) => {
    waiting.set(id, resolve)
    send({ t: 'call', id, name, args })
  })
}

export function settle(result: Result): void {
  waiting.get(result.id)?.(result)
  waiting.delete(result.id)
}
