import {removeSecrets} from "./sentry";

describe('sentry', () => {
    test('remove url params', () => {
        expect(removeSecrets('https://azimutt.app/org/project?token=abc#x')).toEqual('https://azimutt.app/org/project')
        expect(removeSecrets('GET https://azimutt.app/a?url=postgres%3A%2F%2Fu%3Ap%40h failed')).toEqual('GET https://azimutt.app/a failed')
        expect(removeSecrets('/org/project?token=abc')).toEqual('/org/project')
        expect(removeSecrets('is it ok? yes #1')).toEqual('is it ok? yes #1')
    })
    test('remove database credentials', () => {
        expect(removeSecrets("Can't connect to postgres://user:pass@host:5432/db")).toEqual("Can't connect to postgres://***@host:5432/db")
        expect(removeSecrets('postgres%3A%2F%2Fuser%3Apass%40host%2Fdb')).toEqual('postgres%3A%2F%2F***%40host%2Fdb'.replace('%40', '@'))
    })
    test('clean events at any depth', () => {
        const event: any = {
            message: 'mysql://u:p@h/db',
            request: {url: 'https://azimutt.app/p?token=a', query_string: 'token=a', headers: {Referer: 'https://azimutt.app/q?token=b'}},
            breadcrumbs: [{data: {from: '/a?token=c', to: '/b', status_code: 200}}],
            contexts: {trace: {data: {'url.full': 'https://azimutt.app/p?token=a', 'url.query': '?token=a', 'http.fragment': '#a'}}},
            spans: [{description: 'GET https://azimutt.app/api?token=a', data: {url: 'https://azimutt.app/api?token=a'}}]
        }
        event.self = event
        event.sdkProcessingMetadata = {scope: Object.freeze({url: '/a?token=d'})}
        Object.freeze(event.request)
        const res: any = removeSecrets(event)
        expect(res.self).toBe(res)
        expect(res.sdkProcessingMetadata).toBe(event.sdkProcessingMetadata)
        delete res.self
        delete res.sdkProcessingMetadata
        expect(JSON.stringify(res)).not.toMatch(/token|u:p/)
        expect(res.request.url).toEqual('https://azimutt.app/p')
        expect(res.breadcrumbs[0].data.status_code).toEqual(200)
    })
})
