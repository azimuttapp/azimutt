import dns, {LookupAddress} from "node:dns"
import net from "node:net"
import {DatabaseUrlParsed, parseDatabaseUrl} from "@azimutt/models"

// Networks only reachable from where the gateway is running, not from the internet.
const privateNetworks = new net.BlockList()
privateNetworks.addSubnet('0.0.0.0', 8, 'ipv4') // this host
privateNetworks.addSubnet('10.0.0.0', 8, 'ipv4') // private
privateNetworks.addSubnet('100.64.0.0', 10, 'ipv4') // carrier-grade NAT
privateNetworks.addSubnet('127.0.0.0', 8, 'ipv4') // loopback
privateNetworks.addSubnet('169.254.0.0', 16, 'ipv4') // link-local, including cloud metadata
privateNetworks.addSubnet('172.16.0.0', 12, 'ipv4') // private
privateNetworks.addSubnet('192.0.0.0', 24, 'ipv4') // protocol assignments
privateNetworks.addSubnet('192.168.0.0', 16, 'ipv4') // private
privateNetworks.addSubnet('198.18.0.0', 15, 'ipv4') // benchmarks
privateNetworks.addSubnet('224.0.0.0', 4, 'ipv4') // multicast
privateNetworks.addSubnet('240.0.0.0', 4, 'ipv4') // reserved & broadcast
privateNetworks.addSubnet('::', 96, 'ipv6') // unspecified, loopback & ipv4-compatible
privateNetworks.addSubnet('64:ff9b::', 96, 'ipv6') // NAT64
privateNetworks.addSubnet('64:ff9b:1::', 48, 'ipv6') // local NAT64
privateNetworks.addSubnet('2002::', 16, 'ipv6') // 6to4
privateNetworks.addSubnet('fc00::', 7, 'ipv6') // unique local
privateNetworks.addSubnet('fe80::', 10, 'ipv6') // link-local
privateNetworks.addSubnet('ff00::', 8, 'ipv6') // multicast

export function isPrivateAddress(address: string): boolean {
    const ip = address.replace(/%.*$/, '') // remove ipv6 zone
    const mapped = ip.match(/^::ffff:(\d+\.\d+\.\d+\.\d+)$/i)
    if (mapped) return isPrivateAddress(mapped[1])
    const family = net.isIP(ip)
    return family === 0 || privateNetworks.check(ip, family === 6 ? 'ipv6' : 'ipv4')
}

function privateNetworkError(host: string): Error {
    return new Error(`Can't access '${host}' from this gateway, it's in a private network. Use the local gateway instead: npx azimutt@latest gateway`)
}

type LookupCallback = (err: NodeJS.ErrnoException | null, address: string | LookupAddress[], family?: number) => void
type Lookup = (hostname: string, options: dns.LookupOptions, callback: LookupCallback) => void

// Check resolved addresses when connecting, so DNS can't return another one after the check.
export const publicLookup = (lookup: Lookup): Lookup => (hostname, options, callback) => {
    lookup(hostname, options, (err, address, family) => {
        if (err) return callback(err, address, family)
        const allowed = Array.isArray(address) ? address.filter(a => !isPrivateAddress(a.address)) : isPrivateAddress(address) ? '' : address
        if (allowed.length === 0) return callback(privateNetworkError(hostname), options.all ? [] : '')
        callback(null, allowed, family)
    })
}

let blocked = false

/**
 * Refuse every outgoing connection of this process to private networks & unix sockets.
 * It's done at the socket level to cover all connectors, whatever the way they get the host (url, options, SRV records, redirects...).
 */
export function blockPrivateNetworks(): void {
    if (blocked) return
    blocked = true
    const connect = net.Socket.prototype.connect as (this: net.Socket, ...args: unknown[]) => net.Socket
    net.Socket.prototype.connect = function (this: net.Socket, ...args: unknown[]): net.Socket {
        const {options, callback} = normalizeConnect(args)
        const host = options.host || 'localhost'
        if (options.path || (net.isIP(host) !== 0 && isPrivateAddress(host))) {
            process.nextTick(() => this.destroy(privateNetworkError(options.path || host)))
            return this
        }
        const lookup = publicLookup((options.lookup || dns.lookup) as Lookup)
        return connect.call(this, {...options, lookup}, ...(callback ? [callback] : []))
    } as typeof net.Socket.prototype.connect
}

type ConnectOptions = {host?: string, port?: number | string, path?: string, lookup?: unknown}

// see signatures in https://nodejs.org/api/net.html#socketconnect
function normalizeConnect(args: unknown[]): {options: ConnectOptions, callback?: unknown} {
    if (Array.isArray(args[0])) return normalizeConnect(args[0]) // `net.connect` sends already normalized args
    const callback = args.find(a => typeof a === 'function')
    const [first, second] = args
    if (typeof first === 'object' && first !== null) return {options: first, callback}
    if (typeof first === 'string' && !/^\d+$/.test(first)) return {options: {path: first}, callback}
    return {options: {port: first as number, host: typeof second === 'string' ? second : undefined}, callback}
}

/**
 * Get the url to use, or refuse the ones that can't be handled at the socket level.
 */
export async function allowedDatabaseUrl(url: DatabaseUrlParsed): Promise<DatabaseUrlParsed> {
    if (!blocked) return url
    // files would be read on the gateway, not on the user computer where they are: ignore them, most databases work without
    const withoutFiles = fileOptions.test(url.full) ? parseDatabaseUrl(removeFileOptions(url.full)) : url
    await checkDatabaseUrl(withoutFiles)
    return withoutFiles
}

function removeFileOptions(url: string): string {
    return url.replace(new RegExp(`([?&;])${fileOptionNames}=[^&;]*`, 'gi'), '$1').replace(/([?&;])[&;]+/g, '$1').replace(/[?&]$/, '')
}

async function checkDatabaseUrl(url: DatabaseUrlParsed): Promise<void> {
    if (url.kind === 'bigquery' || fileOptions.test(url.full) || fileOptions.test(safeDecode(url.full))) {
        return Promise.reject(new Error(`Can't use files from this gateway. Use the local gateway instead: npx azimutt@latest gateway`))
    }
    // SQL Server named instances are resolved with UDP
    if (url.kind === 'sqlserver' && (url.host?.includes('\\') || /instancename=/i.test(url.full))) {
        return Promise.reject(new Error(`Can't use named instances from this gateway, set the port instead.`))
    }
    // Couchbase uses a native client, not Node.js sockets, so its hosts have to be checked before
    if (url.kind !== 'couchbase') return
    const hosts = (url.host || 'localhost').split(',').map(h => h.trim())
    await Promise.all(hosts.map(async host => {
        const srv = await dns.promises.resolveSrv(`_${url.full.startsWith('couchbases') ? 'couchbases' : 'couchbase'}._tcp.${host}`).catch(() => [])
        const names = srv.length > 0 ? srv.map(r => r.name) : [host]
        const addresses = (await Promise.all(names.map(name => dns.promises.lookup(name, {all: true})))).flat()
        if (addresses.some(a => isPrivateAddress(a.address))) return Promise.reject(privateNetworkError(host))
    }))
}

const fileOptionNames = '(?:sslcert|sslkey|sslrootcert|tls\\w*file|ssl(?:ca|cert|key))'
const fileOptions = new RegExp(`[?&;]${fileOptionNames}=`, 'i')

function safeDecode(value: string): string {
    try {
        return decodeURIComponent(value)
    } catch {
        return value
    }
}
