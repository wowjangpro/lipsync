import { HEED, IGNORE } from './prompt.ts'

/**
 * 비서에게 넘기는 들린 말의 갈래.
 * ask: 마이크로 들은 말이라 듣는 담당이 먼저 가려야 함(듣는 담당을 끄면 이대로 비서에게 감).
 * heeded: 듣는 담당이 비서에게 한 말로 가림. unsure: 듣는 담당이 가리지 못함(모름, 시간 초과, 오류).
 * none: 듣는 담당을 거치지 않음(글 칸, 멈춤 낱말, 앱이 보낸 글).
 */
export type Gate = 'ask' | 'heeded' | 'unsure' | 'none'

/** 듣는 담당이 무시하지 않은 말의 갈래. 무시한 말은 비서에게 가지 않는다. */
export const gateAfter = (verdict: true | null): Gate => (verdict ? 'heeded' : 'unsure')

/**
 * 들린 말 뒤에 붙여 비서에게 주는 사실. 듣는 담당이 가리지 못했으면 그렇다고 알린다.
 * 하던 일 도중의 말은 대꾸 없이 일만 이어 가면 받아들였는지 알 수 없어 표시를 먼저 쓰게 한다. 가리지 못한 말이면 둘 다 붙인다.
 */
export function asideFor(gate: Gate, during: boolean, fromApp: boolean, halted: boolean): string {
  if (gate === 'heeded') return '\n(듣는 담당이 당신에게 한 말로 가렸다.)'
  const unsure = gate === 'unsure' ? '\n(마이크로 들린 말이다. 듣는 담당이 당신에게 한 말인지 가리지 못했다.)' : ''
  return unsure + (during && !fromApp && !halted ? `\n(당신에게 한 말이 아니면 ${IGNORE}, 당신에게 한 말이면 ${HEED} 이라고 먼저 한 번 쓴다. 그러고 나서 하던 일을 잇거나 그 말대로 한다.)` : '')
}
