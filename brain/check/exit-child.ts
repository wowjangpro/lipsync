// exit-check 가 띄우는 자식. 두뇌의 연결(wire.ts)만 걸고, 정해진 차례대로 내보내고 신호를 보낸다.
// 신호에는 처리기를 달지 않는다. 달면 wire.ts 의 처리기가 빠져도 기본 처리로 죽지 않아 점검이 가려진다.
// 흔적은 파일에 바로 쓴다. 나가는 때의 표준 출력·오류는 다 나가지 못할 수 있다.
import { appendFileSync } from 'node:fs'
import { listen, send } from '../src/wire.ts'

const [trace, mode, sig] = process.argv.slice(2) as [string, string, NodeJS.Signals]
const began = Date.now()
const mark = (s: string) => appendFileSync(trace, `${s} ${Date.now() - began}\n`)
// exit 처리가 돌았다는 흔적. SDK 가 자식을 끄는 것도 이 사건이다.
process.on('exit', (code) => mark(`exit ${code}`))
listen(() => {})

/** 받는 쪽이 읽기 전에는 다 나가지 못할 만큼 큰 줄. */
const BIG = 'a'.repeat(300_000)

if (mode === 'close') process.stderr.write('준비\n')
if (mode === 'close-big' || mode === 'signal' || mode === 'stuck') {
  send({ t: 'say', text: BIG })
  mark(`남은 ${process.stdout.writableLength}`)
}
if (mode === 'close-big') process.stderr.write('준비\n')
if (mode === 'signal' || mode === 'stuck') {
  process.kill(process.pid, sig)
  mark('첫 신호')
}
if (mode === 'signal') {
  // 나가기를 미루는 사이에 같은 신호가 한 번 더 온다. 그 뒤에 보낸 줄은 나가면 안 된다.
  setTimeout(() => {
    process.kill(process.pid, sig)
    mark('둘째 신호')
    setImmediate(() => {
      send({ t: 'say', text: '신호 뒤에 보낸 줄' })
      process.stderr.write('준비\n')
    })
  }, 100)
}
// 무엇이 잘못돼도 오래 남지 않는다. 이 시계로 나가면 exit 처리 흔적의 값이 99 다.
setTimeout(() => process.exit(99), 4000).unref()
