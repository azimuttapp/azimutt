import {describe, expect, test} from "@jest/globals";
import {buildSqlColumn, buildSqlTable, scopeWhere} from "./helpers";

describe('helpers', () => {
    test('buildSqlTable', async () => {
        expect(buildSqlTable({entity: 'events'})).toEqual(`"events"`)
        expect(buildSqlTable({schema: '', entity: 'events'})).toEqual(`"events"`)
        expect(buildSqlTable({schema: 'public', entity: 'events'})).toEqual(`"public"."events"`)
    })
    test('buildSqlColumn', async () => {
        expect(buildSqlColumn(['name'])).toEqual(`"name"`)
        expect(buildSqlColumn(['data', 'email'])).toEqual(`"data"->'email'`)
    })
    test('escape names and values', () => {
        expect(buildSqlTable({schema: "a\"b", entity: "c\"d"})).toEqual("\"a\"\"b\".\"c\"\"d\"")
        expect(buildSqlColumn(["e\"f", "g'h"])).toEqual("\"e\"\"f\"->'g''h'")
        expect(scopeWhere({schema: 's.x'}, {schema: "it's"} as any)).toEqual("s.x = 'it''s'")
    })
})
