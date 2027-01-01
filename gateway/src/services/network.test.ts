import net from "node:net"
import {AddressInfo} from "node:net"
import {afterAll, beforeAll, describe, expect, test} from "vitest"
import {parseDatabaseUrl} from "@azimutt/models"
import {getConnector} from "./connector"
import {blockPrivateNetworks, allowedDatabaseUrl, isPrivateAddress, publicLookup} from "./network"

describe('network', () => {
    test('isPrivateAddress', () => {
        const privates = ['127.0.0.1', '10.1.2.3', '172.16.0.1', '172.31.255.255', '192.168.1.1', '169.254.169.254', '100.64.0.1', '0.0.0.0', '::1', '::', 'fd00::1', 'fe80::1%eth0', '::ffff:10.0.0.1', '::ffff:a00:1', '64:ff9b::a00:1']
        const publics = ['8.8.8.8', '172.15.0.1', '172.32.0.1', '100.128.0.1', '2001:4860:4860::8888', '::ffff:8.8.8.8']
        expect(privates.filter(ip => !isPrivateAddress(ip))).toEqual([])
        expect(publics.filter(ip => isPrivateAddress(ip))).toEqual([])
    })
    test('publicLookup', () => {
        const resolve = (addresses: string[], all: boolean) => new Promise((res, rej) =>
            publicLookup((_h, o, cb) => o.all ? cb(null, addresses.map(address => ({address, family: 4}))) : cb(null, addresses[0], 4))('db.test', {all}, (err, r) => err ? rej(err) : res(r))
        )
        return Promise.all([
            expect(resolve(['8.8.8.8'], false)).resolves.toEqual('8.8.8.8'),
            expect(resolve(['8.8.8.8'], true)).resolves.toEqual([{address: '8.8.8.8', family: 4}]),
            expect(resolve(['10.0.0.1'], false)).rejects.toThrow('private network'),
            expect(resolve(['8.8.8.8', '10.0.0.1'], true)).resolves.toEqual([{address: '8.8.8.8', family: 4}]),
            expect(resolve(['10.0.0.1', '127.0.0.1'], true)).rejects.toThrow('private network'),
        ])
    })
    describe('blockPrivateNetworks', () => {
        let connections = 0
        const server = net.createServer(socket => {
            connections++
            socket.destroy()
        })
        beforeAll(async () => {
            await new Promise<void>(resolve => server.listen(0, '127.0.0.1', resolve))
            blockPrivateNetworks()
        })
        afterAll(() => {
            server.close()
        })

        const port = () => (server.address() as AddressInfo).port
        const error = (socket: net.Socket) => new Promise<string>(resolve => socket.on('error', e => resolve(e.message)))

        test('all connect signatures', async () => {
            expect(await error(net.connect(port(), '127.0.0.1'))).toContain('private network')
            expect(await error(net.connect({port: port(), host: 'localhost'}))).toContain('private network')
            expect(await error(net.connect(port()))).toContain('private network')
            expect(await error(new net.Socket().connect(port(), '127.0.0.1'))).toContain('private network')
            expect(await error(new net.Socket().connect('/tmp/test.sock'))).toContain('private network')
            expect(connections).toEqual(0)
        })
        test.each([
            ['postgres', 'postgres'], ['mysql', 'mysql'], ['mariadb', 'mariadb'], ['mongodb', 'mongodb'], ['sqlserver', 'sqlserver'],
        ])('%s connector', async (_name, protocol) => {
            for (const host of ['127.0.0.1', 'localhost']) {
                const options = protocol === 'mongodb' ? '?serverSelectionTimeoutMS=500' : ''
                const url = parseDatabaseUrl(`${protocol}://user:pass@${host}:${port()}/db${options}`)
                const logger = {debug: () => {}, log: () => {}, warn: () => {}, error: () => {}}
                await expect(getConnector(url)?.execute('test', url, 'SELECT 1', [], {logger})).rejects.toThrow()
            }
            expect(connections).toEqual(0)
        }, 30000)
        test('oracle connector', async () => {
            const url = parseDatabaseUrl(`oracle:thin:user/pass@127.0.0.1:${port()}/db`)
            const logger = {debug: () => {}, log: () => {}, warn: () => {}, error: () => {}}
            await expect(getConnector(url)?.execute('test', url, 'SELECT 1', [], {logger})).rejects.toThrow()
            expect(connections).toEqual(0)
        }, 30000)
        test('files & named instances', async () => {
            await expect(allowedDatabaseUrl(parseDatabaseUrl('bigquery://project?key=/path/key.json'))).rejects.toThrow('files')
            const full = (url: string) => allowedDatabaseUrl(parseDatabaseUrl(url)).then(u => u.full)
            await expect(full('postgres://u:p@db.test/db?sslrootcert=/path/ca.pem')).resolves.toEqual('postgres://u:p@db.test/db')
            await expect(full('postgres://u:p@db.test/db?sslcert=&sslmode=require&sslkey=/k&a=b')).resolves.toEqual('postgres://u:p@db.test/db?sslmode=require&a=b')
            await expect(full('mongodb://u:p@db.test/db?tlsCAFile=/path/ca.pem')).resolves.toEqual('mongodb://u:p@db.test/db')
            await expect(full('postgres://u:p@db.test/db?sslmode=no-verify')).resolves.toEqual('postgres://u:p@db.test/db?sslmode=no-verify')
            await expect(full('postgres://u:p@db.test/db?%73slrootcert=/path/ca.pem')).rejects.toThrow('files')
        })
        test('couchbase hosts', async () => {
            await expect(allowedDatabaseUrl(parseDatabaseUrl('couchbase://user:pass@127.0.0.1'))).rejects.toThrow('private network')
            await expect(allowedDatabaseUrl(parseDatabaseUrl('couchbases://user:pass@8.8.8.8'))).resolves.toBeDefined()
        })
    })
})
