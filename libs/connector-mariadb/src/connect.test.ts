import {describe, expect, test} from "@jest/globals";
import * as mariadb from "mariadb";
import {parseDatabaseUrl} from "@azimutt/models";
import {connect, enableSsl} from "./connect";
import {execQuery} from "./query";
import {application, logger} from "./constants.test";

// Use this test to troubleshoot database connection errors.
// If you don't succeed with the first one (Azimutt connect), try with the second one (raw lib) and once you found a way, tell us which config worked ;)
// Of course, you can contact us (contact@azimutt.app or https://github.com/azimuttapp/azimutt/issues) to do it together.
// More documentation available at: https://azimutt.notion.site/Database-connection-troubleshooting-c4c19ed28c7040ef9aaaeec96ce6ba8d
describe('connect', () => {
    // TODO 1: replace url & query with yours then unskip this test and run it using `npm run test -- src/connect.test.ts`
    test.skip('Azimutt connect', async () => {
        const parsedUrl = parseDatabaseUrl('mariadb://azimutt:azimutt@localhost:3307/mariadb_sample')
        const query = 'SELECT * FROM users LIMIT 2;'
        const results = await connect(application, parsedUrl, execQuery(query, []), {logger, logQueries: true})
        console.log('results', results)
    })

    // TODO 2: if previous test failed, debug connecting using row https://www.npmjs.com/package/mariadb: replace url & query, then unskip this test and run it
    // tip: check lib version in ../package.json, ping us if you need help
    test.skip('NodeJS connect', async () => {
        const config: mariadb.ConnectionConfig = {
            host: 'localhost',
            port: 3307,
            user: 'azimutt',
            password: 'azimutt',
            database: 'mariadb_sample'
        }
        const query = 'SELECT * FROM users LIMIT 2;'
        const connection: mariadb.Connection = await mariadb.createConnection(config)
        try {
            const results = await connection.query({sql: query, namedPlaceholders: true})
            console.log('results', results)
        } finally {
            await connection.end()
        }
    })
})

describe('enableSsl', () => {
    test('enables TLS as with the previous driver', () => {
        expect(enableSsl('mariadb://u:p@h/db?ssl=1&a=b')).toEqual('mariadb://u:p@h/db?ssl=true&a=b')
        expect(enableSsl('mariadb://u:p@h/db?a=b&ssl=require')).toEqual('mariadb://u:p@h/db?a=b&ssl=true')
        expect(enableSsl('mariadb://u:p@h/db?ssl={"rejectUnauthorized":false}')).toEqual('mariadb://u:p@h/db?ssl=true')
    })
    test('accepts upper case', () => expect(enableSsl('mariadb://u:p@h/db?ssl=TRUE')).toEqual('mariadb://u:p@h/db?ssl=true'))
    test('keeps other urls', () => {
        for (const params of ['', '?ssl=true', '?ssl=false', '?ssl=0', '?a=b']) expect(enableSsl(`mariadb://u:p@h/db${params}`)).toEqual(`mariadb://u:p@h/db${params}`)
    })
})
