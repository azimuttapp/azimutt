import {describe, expect, test} from "@jest/globals";
import {ConnectorSchemaOpts, DatabaseUrlParsed, parseDatabaseUrl} from "@azimutt/models";
import {Conn, connect} from "./connect";
import {getChecks, getConstraintColumns, getSchema} from "./mariadb";
import {application, logger} from "./constants.test";

describe('mariadb', () => {
    // local url from [README](../README.md#local-setup), launch it or replace it to test
    const url: DatabaseUrlParsed = parseDatabaseUrl('mariadb://azimutt:azimutt@localhost:3307/mariadb_sample')
    const opts: ConnectorSchemaOpts = {logger, logQueries: false, inferJsonAttributes: true, inferPolymorphicRelations: true}

    test.skip('getSchema', async () => {
        const schema = await connect(application, url, getSchema(opts), opts)
        console.log('schema', schema)
        expect(schema.entities?.length).toEqual(7)
    })
    test.skip('getConstraintColumns', async () => {
        const constraints = await connect(application, url, getConstraintColumns(opts), opts)
        console.log(`${constraints.length} constraints`, constraints)
        expect(constraints.length).toEqual(22)
    })
    test.skip('getChecks', async () => {
        const checks = await connect(application, url, getChecks(opts), opts)
        console.log(`${checks.length} checks`, checks)
        expect(checks.length).toEqual(4)
    })

    test('getChecks matches the table, and is empty when check constraints are not available', async () => {
        const checksQuery = async (available: boolean): Promise<string> => {
            const queries: string[] = []
            await getChecks(opts)({
                url,
                query: async (sql: string, parameters: any[] = [], name?: string): Promise<any[]> => {
                    if (name === 'hasCheckConstraints') return available ? [{column_name: 'TABLE_NAME'}] : []
                    queries.push(sql)
                    return []
                },
                queryArrayMode: async () => ({fields: [], rows: []})
            } as Conn)
            return queries.join('\n')
        }
        expect(await checksQuery(true)).toContain('ch.TABLE_NAME = c.TABLE_NAME')
        expect(await checksQuery(false)).toEqual('')
    })
})
