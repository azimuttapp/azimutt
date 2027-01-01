/**
 * @jest-environment node
 */
import {parseDatabaseUrl} from "@azimutt/models";
import {allowRemoteGateway, isHostedGateway, isPrivateHost, usedLocalGateway} from "./gateway";

describe('gateway', () => {
    test('isPrivateHost', () => {
        const privates = ['localhost', 'LOCALHOST', '127.0.0.1', '10.1.2.3', '172.16.0.1', '192.168.1.1', '[::1]', 'host.docker.internal']
        const publics = ['db.example.com', '8.8.8.8', '172.32.0.1', '11.0.0.1', 'localhost.example.com', undefined, '']
        expect(privates.filter(h => !isPrivateHost(h))).toEqual([])
        expect(publics.filter(h => isPrivateHost(h))).toEqual([])
    })
    test('isHostedGateway', () => {
        expect(isHostedGateway('https://gateway.azimutt.app')).toBeTruthy()
        expect(isHostedGateway('https://azimutt-gateway.services.clever-cloud.com')).toBeTruthy()
        expect(isHostedGateway('https://gateway.mycompany.com')).toBeFalsy()
        expect(isHostedGateway('')).toBeFalsy()
    })
    test('allowRemoteGateway asks only for databases used with the local gateway', () => {
        const storage: Record<string, string> = {}
        ;(global as any).window = {localStorage: {getItem: (k: string) => storage[k] ?? null, setItem: (k: string, v: string) => storage[k] = v}}
        const db = parseDatabaseUrl('postgres://user:secret@db.example.com:5432/app')
        const other = parseDatabaseUrl('postgres://user:secret@other.example.com:5432/app')
        const gateway = 'https://gateway.azimutt.app'
        const ask = jest.fn(() => false)
        expect(allowRemoteGateway(db, gateway, true, ask)).toBeTruthy()
        usedLocalGateway(db)
        usedLocalGateway(other)
        expect(JSON.stringify(storage)).toContain('db.example.com')
        expect(JSON.stringify(storage)).not.toContain('secret')
        // never ask for statistics
        expect(allowRemoteGateway(db, gateway, false, ask)).toBeFalsy()
        expect(ask).not.toHaveBeenCalled()
        // ask once, and keep the answer
        expect(allowRemoteGateway(db, gateway, true, ask)).toBeFalsy()
        expect(allowRemoteGateway(db, gateway, true, ask)).toBeFalsy()
        expect(ask).toHaveBeenCalledTimes(1)
        ask.mockReturnValue(true)
        expect(allowRemoteGateway(other, gateway, true, ask)).toBeTruthy()
        expect(allowRemoteGateway(other, gateway, false, ask)).toBeTruthy()
        expect(ask).toHaveBeenCalledTimes(2)
    })
})
