// 이음 점검(wire-check)이 두뇌를 띄울 때 --import 로 넣는다. SDK 의 query 와 createSdkMcpServer 만 꾸민 것으로 바꾸고 나머지는 진짜 SDK 를 그대로 쓴다.
// 두뇌 코드는 고치지 않는다. 모델을 부르지 않고 claude 프로세스도 띄우지 않는다.
import { register } from 'node:module'
register(new URL('./hooks.mjs', import.meta.url))
