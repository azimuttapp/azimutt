import {describe, expect, test} from "vitest"
import {NodeEnv, startServer} from "../index"
import {buildConfig} from "../plugins/config"
import {isOriginAllowed, parseList, refuseRequest} from "./origins"

describe('origins', () => {
    test('parseList', () => {
        expect(parseList(undefined)).toEqual([])
        expect(parseList(' https://Azimutt.app/, localhost,')).toEqual(['https://azimutt.app', 'localhost'])
        expect(parseList('https://azimutt.app///,//')).toEqual(['https://azimutt.app'])
    })
    test('isOriginAllowed', () => {
        const allowed = parseList('https://azimutt.app,localhost,https://azimutt.mycompany.com/home')
        const ok = ['https://azimutt.app', 'http://localhost', 'http://localhost:4000', 'https://azimutt.mycompany.com']
        const ko = ['http://azimutt.app', 'https://azimutt.app:8080', 'https://azimutt.app.other.com', 'https://other-azimutt.app', 'https://localhost.other.com', 'https://sub.azimutt.app', 'null', '']
        expect(ok.filter(o => !isOriginAllowed(allowed, o))).toEqual([])
        expect(ko.filter(o => isOriginAllowed(allowed, o))).toEqual([])
        expect(isOriginAllowed(['*'], 'https://other.com')).toEqual(true)
    })
    test('refuseRequest', () => {
        const origins = ['https://azimutt.app'], hosts = ['localhost', '127.0.0.1', '[::1]']
        const host = 'localhost:4177'
        expect(refuseRequest({host, origin: 'https://azimutt.app'}, origins, hosts)).toBeUndefined()
        expect(refuseRequest({host: '[::1]:4177'}, origins, hosts)).toBeUndefined()
        expect(refuseRequest({host}, origins, hosts)).toBeUndefined() // not a browser
        expect(refuseRequest({host, 'sec-fetch-site': 'none'}, origins, hosts)).toBeUndefined() // opened by the user
        expect(refuseRequest({host, 'sec-fetch-site': 'cross-site'}, origins, hosts)).toContain('not allowed')
        expect(refuseRequest({host, 'sec-fetch-site': 'cross-site'}, origins, hosts, true)).toBeUndefined()
        expect(refuseRequest({host, origin: 'https://other.com'}, origins, hosts, true)).toContain('not allowed')
        expect(refuseRequest({host, origin: 'https://other.com'}, origins, hosts)).toContain('not allowed')
        expect(refuseRequest({host: 'other.com:4177', 'sec-fetch-site': 'same-origin'}, origins, hosts)).toContain('not allowed')
        expect(refuseRequest({}, origins, hosts)).toContain('not allowed')
        expect(refuseRequest({host: 'gateway.azimutt.app', origin: 'https://other.com', 'sec-fetch-site': 'cross-site'}, ['*'], [])).toBeUndefined()
    })
    test('server', async () => {
        const server = await startServer(buildConfig({NODE_ENV: NodeEnv.test, LOG_LEVEL: 'silent', API_HOST: 'localhost', API_PORT: '1235', CORS_ALLOW_ORIGIN: 'https://azimutt.app,localhost', ALLOWED_HOSTS: 'localhost'}))
        const call = (method: 'GET' | 'OPTIONS', origin: string) => server.inject({method, path: '/ping', headers: {host: 'localhost:1235', origin, ...(method === 'OPTIONS' ? {'access-control-request-method': 'POST', 'access-control-request-private-network': 'true'} : {})}})
        for (const origin of ['https://azimutt.app', 'http://localhost:4000']) {
            const get = await call('GET', origin)
            expect([get.statusCode, get.headers['access-control-allow-origin']]).toEqual([200, origin])
            const options = await call('OPTIONS', origin)
            expect([options.statusCode, options.headers['access-control-allow-origin'], options.headers['access-control-allow-private-network']]).toEqual([204, origin, 'true'])
        }
        for (const method of ['GET', 'OPTIONS'] as const) {
            const res = await call(method, 'https://other.com')
            expect([res.statusCode, res.headers['access-control-allow-origin']]).toEqual([403, undefined])
        }
        await server.close()
    })
})
