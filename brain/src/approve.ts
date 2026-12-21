/**
 * 승인을 기다리는 중에 들린 말의 판정을 합치는 규칙. 무엇이 승인인지는 감독이 정하고, 여기서는 답을 읽고 합치기만 한다.
 * 모델을 부르는 일은 밖에서 넣어 준다. 그래서 답을 꾸며 넣어 규칙만 따로 점검할 수 있다.
 */

/** 감독의 답을 읽는다. 첫머리가 승인이면 true, 거절이면 false, 그 밖(빈 답 포함)은 모름이라 null. */
export function verdictOf(text: string): boolean | null {
  if (/^\s*승인/.test(text)) return true
  if (/^\s*거절/.test(text)) return false
  return null
}

/** 들린 말 하나. qid 는 물음 번호, uid 는 말 번호. */
export interface Said { text: string; what: string; qid?: number; uid?: number }
/** 내보내는 판정 하나. 번호는 받은 그대로 돌려준다. */
export interface Judged { ok: boolean | null; text: string; qid?: number; uid?: number }

export interface Judges<S extends Said> {
  /** 감독에게 묻는다. drop 을 부르면 답을 기다리지 않고 모름으로 끝낸다. */
  supervisor: (m: S) => { verdict: Promise<boolean | null>; drop: () => void }
  /** 듣는 담당에게 묻는다. 비서에게 한 말이면 true, 아니면 false, 가리지 못했으면 null. 듣는 담당을 두지 않으면 비운다. */
  listener?: (m: S) => Promise<boolean | null>
  /** 감독이 승인이나 거절로 답했는데 듣는 담당의 답이 아직이면 이만큼만 더 기다린다. */
  listenerMs: number
  emit: (j: Judged) => void
  log: (line: string) => void
}

/**
 * 들린 말 하나를 받는 함수를 만든다. 감독과 듣는 담당에게 동시에 묻고, 판정을 말 하나에 정확히 한 번 내보낸다.
 * 승인은 감독만 낸다. 듣는 담당은 무시로 보았을 때 모름으로 바꿀 수만 있고, 듣는 담당의 판정은 감독에게 가지 않는다.
 */
export function makeJudge<S extends Said>(d: Judges<S>): (m: S) => void {
  /** 지금 물음에서 들린 말들의 나간 판정. 들린 순서대로 있다. 물음 번호가 바뀌면 새로 시작한다. */
  let asked: { qid: number; out: Promise<boolean | null>[] } | null = null
  return (m) => {
    const began = Date.now()
    // 같은 물음에서 먼저 들린 말들. 번호가 없는 말은 묶지 않는다.
    let earlier: Promise<boolean | null>[] = []
    if (m.qid !== undefined) {
      if (asked?.qid !== m.qid) asked = { qid: m.qid, out: [] }
      earlier = [...asked.out]
    }
    let why = ''
    const supervisor = d.supervisor(m)
    /** 듣는 담당의 답. 아직 오지 않았으면 undefined. */
    let heeded: boolean | null | undefined
    const ear = d.listener?.(m).catch(() => null).then((v) => (heeded = v))
    const own = new Promise<boolean | null>((resolve) => {
      let settled = false
      const settle = (v: boolean | null, reason = '') => {
        if (settled) return
        settled = true
        why = reason
        resolve(v)
      }
      // 듣는 담당이 무시로 보면 감독의 답을 기다리지 않고 모름으로 끝내고, 감독에게 묻던 대화는 버린다.
      // 감독의 답이 이미 나간 뒤에 온 무시는 쓰지 않는다.
      void ear?.then((v) => {
        if (v !== false || settled) return
        settle(null, '듣는 담당이 무시함')
        supervisor.drop()
      })
      void supervisor.verdict.catch(() => null).then(async (v) => {
        if (v === null) return settle(null)
        if (ear && heeded === undefined) await Promise.race([ear, new Promise((r) => setTimeout(r, d.listenerMs))])
        if (heeded === false) settle(null, '듣는 담당이 무시함')
        else settle(v)
      })
    })
    // 승인은 같은 물음에서 먼저 들린 말의 판정이 다 난 뒤에 내보낸다. 뒤 말의 빠른 승인이 앞 말의 느린 거절을 앞지르지 않게 한다.
    // 앞 말이 거절로 끝났으면 뒤 말의 승인은 모름으로 바꾼다. 모름과 거절은 기다리지 않고 바로 내보낸다.
    let waited = 0
    const out = own.then(async (v) => {
      if (v !== true || !earlier.length) return v
      const from = Date.now()
      const before = await Promise.all(earlier)
      waited = (Date.now() - from) / 1000
      if (!before.includes(false)) return true
      why = '앞 말이 거절됨'
      return null
    })
    if (m.qid !== undefined && asked?.qid === m.qid) asked.out.push(out)
    void out.then((ok) => {
      d.log(`승인 대답 판정${m.qid === undefined ? '' : ` (물음 ${m.qid}, 말 ${m.uid ?? '?'})`}: ${ok === null ? '모름' : ok ? '승인' : '거절'}${why && ` (${why})`} ${((Date.now() - began) / 1000).toFixed(1)}초${waited ? `, 앞 말의 판정을 기다린 시간 ${waited.toFixed(1)}초` : ''} "${m.text.slice(0, 40)}"`)
      d.emit({ ok, text: m.text, ...(m.qid === undefined ? {} : { qid: m.qid }), ...(m.uid === undefined ? {} : { uid: m.uid }) })
    })
  }
}
