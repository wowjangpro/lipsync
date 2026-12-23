import type { HookCallbackMatcher, Options } from '@anthropic-ai/claude-agent-sdk'
import * as activity from './activity.ts'
import { send } from './wire.ts'
import * as outgoing from './outgoing.ts'

/**
 * 화면이나 웹페이지에 숨은 지시가 개인 정보를 주소에 실어 내보내지 못하게,
 * 검색 결과에 나온 사이트만 읽게 한다.
 */
const hosts = new Set<string>()
let onSearch: (query: string) => void = () => {}
/** 검색했을 때 부를 일. */
export const whenSearched = (f: typeof onSearch) => void (onSearch = f)

export function allowed(raw: string): boolean {
  let url: URL
  try {
    url = new URL(raw)
  } catch {
    return false
  }
  return url.protocol === 'https:' && !url.username && url.search.length <= 60 && hosts.has(url.hostname)
}

export function learnHosts(results: unknown) {
  for (const [, host] of JSON.stringify(results ?? '').matchAll(/https:\/\/([a-z0-9.-]+)/gi)) hosts.add(host!.toLowerCase())
}

const before = (who: activity.Who): HookCallbackMatcher => ({
  matcher: 'WebSearch|WebFetch',
  hooks: [
    async (input) => {
      if (input.hook_event_name !== 'PreToolUse') return {}
      const args = input.tool_input as { query?: string; url?: string }
      if (input.tool_name === 'WebSearch') {
        send({ t: 'step', text: `사용법 검색 중 ${args.query ?? ''}` })
        activity.searchBegan(who, input.tool_use_id)
        return {}
      }
      if (!allowed(args.url ?? '')) {
        return {
          hookSpecificOutput: {
            hookEventName: 'PreToolUse',
            permissionDecision: 'deny',
            permissionDecisionReason: '검색 결과에 나온 https 사이트만 읽을 수 있다. 먼저 WebSearch 로 찾는다.',
          },
        }
      }
      send({ t: 'step', text: `설명 읽는 중 ${new URL(args.url!).hostname}` })
      // 거절한 읽기는 뒤 훅이 없으므로 시작도 알리지 않는다. 여기까지 온 것만 알린다.
      activity.searchBegan(who, input.tool_use_id)
      return {}
    },
  ],
})

const after = (who: activity.Who): HookCallbackMatcher => ({
  matcher: 'WebSearch|WebFetch',
  hooks: [
    async (input) => {
      if (input.hook_event_name !== 'PostToolUse') return {}
      activity.searchEnded(who, input.tool_use_id)
      // 읽은 글에 걸린 링크도 따라가 볼 수 있다. 주소에 긴 값을 실어 보내는 것은 여전히 막힌다.
      learnHosts(input.tool_response)
      const args = input.tool_input as { query?: string; url?: string }
      onSearch(input.tool_name === 'WebSearch' ? (args.query ?? '') : `읽음 ${args.url ?? ''}`)
      if (input.tool_name === 'WebSearch') outgoing.log('검색', args.query ?? '')
      else outgoing.log('웹페이지 읽음', (args.url ?? '').split('?')[0]!)
      return {}
    },
  ],
})

/** 웹 도구가 실패하면 뒤 훅이 오지 않는다. 조사 활동의 끝만 낸다. */
const failed = (who: activity.Who): HookCallbackMatcher => ({
  matcher: 'WebSearch|WebFetch',
  hooks: [
    async (input) => {
      if (input.hook_event_name === 'PostToolUseFailure') activity.searchEnded(who, input.tool_use_id)
      return {}
    },
  ],
})

/** who: 이 훅을 다는 대화의 주인. 웹 조사가 누구 것인지 활동 알림에 싣는다. */
export const webHooks = (who: activity.Who): Options['hooks'] => ({ PreToolUse: [before(who)], PostToolUse: [after(who)], PostToolUseFailure: [failed(who)] })
