import * as Sentry from "@sentry/browser";

// urls can have a project token or a database url with credentials, in their params or directly in error messages
const urlParams = /\b(https?:\/\/[^\s"'<>?#]*)[?#][^\s"'<>]*/gi
const pathParams = /^(\/[^\s"'<>?#]*)[?#].*$/s
const urlCredentials = /(:\/\/|%3A%2F%2F)[^/?#\s"]{1,120}?(:|%3A)[^\s"]{1,200}(@|%40)/gi
const paramsKeys = /(^|\.)(query|query_string|fragment|hash)$/ // ex: `url.query`, `http.fragment`, `request.query_string`

// copy the value instead of updating it, as some parts can be read-only
export function removeSecrets<T>(value: T): T {
    return clean(value, new Map()) as T
}

function clean(value: unknown, seen: Map<object, unknown>): unknown {
    if (typeof value === 'string') return cleanText(value)
    if (typeof value !== 'object' || value === null) return value
    if (seen.has(value)) return seen.get(value)
    if (Array.isArray(value)) {
        const res: unknown[] = []
        seen.set(value, res)
        value.forEach(v => res.push(clean(v, seen)))
        return res
    }
    const proto = Object.getPrototypeOf(value)
    if (proto !== Object.prototype && proto !== null) return value
    const res: Record<string, unknown> = {}
    seen.set(value, res)
    Object.entries(value).forEach(([key, v]) => {
        if (key === 'sdkProcessingMetadata') res[key] = v // used by Sentry but not sent
        else if (!paramsKeys.test(key) || typeof v === 'number') res[key] = clean(v, seen)
    })
    return res
}

const cleanText = (text: string): string => text
    .replace(urlCredentials, '$1***@')
    .replace(urlParams, '$1')
    .replace(pathParams, '$1')

export function initSentry(dsn: string): void {
    Sentry.init({
        dsn,
        integrations: [Sentry.browserTracingIntegration()],
        tracesSampleRate: 1.0,
        // send one transaction per page, with streamed spans `beforeSendTransaction` is ignored
        traceLifecycle: 'static',
        ignoreErrors: ['Non-Error promise rejection captured'],
        beforeSend: removeSecrets,
        beforeSendTransaction: removeSecrets,
        beforeSendSpan: Sentry.withStaticSpan(removeSecrets),
        dataCollection: {
            userInfo: false,
            cookies: false,
            httpHeaders: {request: {allow: ['User-Agent']}, response: false},
            httpBodies: [],
            urlQueryParams: false,
            databaseQueryData: false,
            stackFrameVariables: false
        }
    })
}
