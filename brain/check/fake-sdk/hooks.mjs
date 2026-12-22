// SDK 를 부르는 곳에 감싼 모듈을 준다. 감싼 모듈은 진짜 SDK 를 모두 다시 내보내고 query 와 createSdkMcpServer 만 바꾼다.
const SDK = '@anthropic-ai/claude-agent-sdk'
const MARK = 'wire-check-sdk:'
export async function resolve(specifier, context, next) {
  if (specifier === SDK && !(context.parentURL ?? '').startsWith(MARK)) {
    const real = await next(specifier, context)
    return { url: MARK + encodeURIComponent(real.url), shortCircuit: true, format: 'module' }
  }
  return next(specifier, context)
}
export async function load(url, context, next) {
  if (!url.startsWith(MARK)) return next(url, context)
  const real = JSON.stringify(decodeURIComponent(url.slice(MARK.length)))
  const fake = JSON.stringify(new URL('./fake.mjs', import.meta.url).href)
  return {
    format: 'module',
    shortCircuit: true,
    source: `export * from ${real}\nimport { createSdkMcpServer as c } from ${real}\nimport { fakeQuery, keepTools } from ${fake}\nexport const query = fakeQuery\nexport const createSdkMcpServer = (o) => keepTools(c(o), o)\n`,
  }
}
