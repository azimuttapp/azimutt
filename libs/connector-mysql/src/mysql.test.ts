import {describe, expect, test} from "@jest/globals";
import {ConnectorSchemaOpts, DatabaseUrlParsed, parseDatabaseUrl} from "@azimutt/models";
import {Conn, connect} from "./connect";
import {getChecks, getColumns, getConstraintColumns, getSchema, getTables} from "./mysql";
import {application, logger} from "./constants.test";

describe('mysql', () => {
    // local url from [README](../README.md#local-setup), launch it or replace it to test
    const url: DatabaseUrlParsed = parseDatabaseUrl('mysql://azimutt:azimutt@localhost:3306/mysql_sample')
    const opts: ConnectorSchemaOpts = {logger, logQueries: false, inferJsonAttributes: true, inferPolymorphicRelations: true}

    test.skip('getSchema', async () => {
        const schema = await connect(application, url, getSchema(opts), opts)
        console.log('schema', schema)
        expect(schema.entities?.length).toEqual(7)
    })
    test.skip('getTables', async () => {
        const tables = await connect(application, url, getTables(opts), opts)
        console.log(`${tables.length} tables`, tables)
        expect(tables.length).toEqual(7)
    })
    test.skip('getColumns', async () => {
        const columns = await connect(application, url, getColumns(opts), opts)
        console.log(`${columns.length} columns`, columns)
        expect(columns.length).toEqual(28)
    })
    test.skip('getConstraintColumns', async () => {
        const constraints = await connect(application, url, getConstraintColumns(opts), opts)
        console.log(`${constraints.length} constraints`, constraints)
        expect(constraints.length).toEqual(22)
    })

    // fake connection: knows the optional system columns and records the other queries
    const fakeConn = (systemColumns: string[], queries: string[]): Conn => ({
        url,
        query: async (sql: string, parameters: any[] = [], name?: string): Promise<any[]> => {
            if (name === 'hasSystemColumn') return systemColumns.includes(parameters.join('.')) ? [{column_name: parameters[1]}] : []
            queries.push(sql)
            return []
        },
        queryArrayMode: async () => ({fields: [], rows: []})
    })
    test('getConstraintColumns reads index expressions only when available', async () => {
        const recent: string[] = []
        await getConstraintColumns(opts)(fakeConn(['STATISTICS.EXPRESSION'], recent))
        expect(recent).toHaveLength(1)
        expect(recent[0]).toContain('i.EXPRESSION')

        const old: string[] = []
        await getConstraintColumns(opts)(fakeConn([], old))
        expect(old).toHaveLength(1)
        expect(old[0]).not.toContain('EXPRESSION')
    })
    test('getConstraintColumns has no double quotes, they are identifiers with ANSI_QUOTES', async () => {
        const queries: string[] = []
        await getConstraintColumns(opts)(fakeConn(['STATISTICS.EXPRESSION'], queries))
        expect(queries[0]).not.toContain('"')
    })
    test('getChecks is empty when check constraints are not supported', async () => {
        const recent: string[] = []
        await getChecks(opts)(fakeConn(['CHECK_CONSTRAINTS.CHECK_CLAUSE'], recent))
        expect(recent).toHaveLength(1)
        expect(recent[0]).not.toContain('ch.TABLE_NAME')

        const old: string[] = []
        expect(await getChecks(opts)(fakeConn([], old))).toEqual([])
        expect(old).toHaveLength(0)
    })
    test('getChecks matches the table when available, as MariaDB check names are unique by table', async () => {
        const queries: string[] = []
        await getChecks(opts)(fakeConn(['CHECK_CONSTRAINTS.CHECK_CLAUSE', 'CHECK_CONSTRAINTS.TABLE_NAME'], queries))
        expect(queries[0]).toContain('ch.TABLE_NAME = c.TABLE_NAME')
    })
})
