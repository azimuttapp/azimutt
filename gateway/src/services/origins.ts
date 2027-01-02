import {IncomingHttpHeaders} from "node:http"

/**
 * Parse allowed origins, separated with a comma. They can be:
 *  - `*`: everything is allowed
 *  - `https://azimutt.app`: only this exact origin
 *  - `azimutt.app`: this host with any protocol and port
 */
export function parseList(value: string | undefined): string[] {
    return (value || '').split(',').map(v => removeTrailingSlashes(v.trim()).toLowerCase()).filter(v => !!v)
}

function removeTrailingSlashes(value: string): string {
    let end = value.length
    while (value[end - 1] === '/') end--
    return value.slice(0, end)
}

export function isOriginAllowed(allowed: string[], origin: string): boolean {
    if (allowed.includes('*')) return true
    const url = parseUrl(origin)
    if (!url) return false // ex: 'null' for sandboxed iframes
    return allowed.some(a => a.includes('://') ? parseUrl(a)?.origin === url.origin : a === url.hostname)
}

/**
 * Tell why a request should be refused, if it should.
 * CORS only prevents websites from reading responses, not from sending requests: queries would still be executed.
 */
export function refuseRequest(headers: IncomingHttpHeaders, allowedOrigins: string[], allowedHosts: string[], allowLinks: boolean = false): string | undefined {
    // a website can target a local server with its own domain (DNS rebinding), requests are then seen as same-origin by the browser
    const host = parseUrl(`http://${headers.host}`)?.hostname
    if (allowedHosts.length > 0 && (!host || !allowedHosts.includes(host))) return `Host '${headers.host}' is not allowed`

    if (allowedOrigins.length === 0 || allowedOrigins.includes('*')) return undefined
    if (headers.origin !== undefined) return isOriginAllowed(allowedOrigins, headers.origin) ? undefined : `Origin '${headers.origin}' is not allowed`
    // browsers don't send the origin for simple GET requests (images, links...), but they tell when it's from another website
    const site = headers['sec-fetch-site']
    if (allowLinks) return undefined
    return site === 'cross-site' || site === 'same-site' ? 'Requests from other websites are not allowed' : undefined
}

function parseUrl(value: string): URL | undefined {
    try {
        return new URL(value)
    } catch {
        return undefined
    }
}
