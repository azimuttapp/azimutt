import {DatabaseUrlParsed} from "@azimutt/models";

const storageKey = 'local-gateway-databases'

/** Gateways on internet, they can't access private networks. Others (self-hosted) may be able to. */
export const isHostedGateway = (gateway: string): boolean => {
    try {
        const host = new URL(gateway).hostname
        return host === 'gateway.azimutt.app' || host.endsWith('.clever-cloud.com')
    } catch {
        return false
    }
}

export function isPrivateHost(host: string | undefined): boolean {
    if (!host) return false // unknown, let the gateway answer
    const h = host.toLowerCase().replace(/^\[|]$/g, '')
    if (h === 'localhost' || h.endsWith('.localhost') || h === 'host.docker.internal' || h === '::1') return true
    const ip = h.match(/^(\d{1,3})\.(\d{1,3})\.\d{1,3}\.\d{1,3}$/)
    if (!ip) return false
    const [a, b] = [parseInt(ip[1]), parseInt(ip[2])]
    return a === 0 || a === 10 || a === 127 || (a === 169 && b === 254) || (a === 172 && b >= 16 && b <= 31) || (a === 192 && b === 168)
}

// no credentials here, it's stored in the browser
const databaseId = (db: DatabaseUrlParsed): string => `${db.kind || ''}://${db.host || ''}:${db.port || ''}/${db.db || ''}`

const allowed = new Set<string>() // for the current page only

/** Remember databases accessed with the local gateway: users don't expect to have them sent to another one. */
export function usedLocalGateway(db: DatabaseUrlParsed): void {
    const id = databaseId(db)
    const ids = readDatabases()
    if (!ids.includes(id)) writeDatabases([...ids, id].slice(-100))
}

/** When the local gateway was used for this database, ask before sending its url to another one. */
export function allowRemoteGateway(db: DatabaseUrlParsed, gateway: string, ask: (message: string) => boolean = m => window.confirm(m)): boolean {
    const id = databaseId(db)
    if (allowed.has(id) || !readDatabases().includes(id)) return true
    const ok = ask(`The local gateway is not accessible anymore.\n\nDo you want to use ${gateway} instead? Your database url, including its credentials, will be sent to it.`)
    if (ok) allowed.add(id)
    return ok
}

function readDatabases(): string[] {
    try {
        const ids = JSON.parse(window.localStorage.getItem(storageKey) || '[]')
        return Array.isArray(ids) ? ids : []
    } catch {
        return []
    }
}

function writeDatabases(ids: string[]): void {
    try {
        window.localStorage.setItem(storageKey, JSON.stringify(ids))
    } catch {
        // storage not available
    }
}
