import {AttributePath, ConnectorSchemaOpts, EntityRef, SqlFragment} from "@azimutt/models";

// names and values can contain quotes, escape them to not change the query
export const sqlString = (value: string): SqlFragment => `'${value.replaceAll("'", "''")}'`
export const sqlName = (name: string): SqlFragment => `"${name.replaceAll('"', '""')}"`

export function buildSqlTable(ref: EntityRef): SqlFragment {
    const sqlSchema = ref.schema ? `${sqlName(ref.schema)}.` : ""
    return `${sqlSchema}${sqlName(ref.entity)}`
}

export function buildSqlColumn(path: AttributePath): SqlFragment {
    const [head, ...tail] = path
    return `${sqlName(head)}${tail.map((t) => `.${/^[a-zA-Z_][a-zA-Z0-9_$]*$/.test(t) ? t : sqlName(t)}`).join("")}`
}

export type ScopeOpts = ConnectorSchemaOpts & {oracleUsers: string[]}
export type ScopeFields = { database?: SqlFragment, catalog?: SqlFragment, schema?: SqlFragment, entity?: SqlFragment }

export function scopeWhere(fields: ScopeFields, opts: ScopeOpts): SqlFragment {
    const databaseFilter = fields.database && opts.database ? `${fields.database} ${scopeOp(opts.database)} ${sqlString(scopeValue(opts.database))}` : ''
    const catalogFilter = fields.catalog && opts.catalog ? `${fields.catalog} ${scopeOp(opts.catalog)} ${sqlString(scopeValue(opts.catalog))}` : ''
    const schemaFilter = fields.schema && opts.schema ? `${fields.schema} ${scopeOp(opts.schema)} ${sqlString(scopeValue(opts.schema))}` : fields.schema ? `${fields.schema} NOT IN (${opts.oracleUsers.map(u => `${sqlString(u)}`).join(', ')})` : ''
    const entityFilter = fields.entity && opts.entity ? `${fields.entity} ${scopeOp(opts.entity)} ${sqlString(scopeValue(opts.entity))}` : ''
    return [databaseFilter, catalogFilter, schemaFilter, entityFilter].filter(f => !!f).join(' AND ')
}

export function scopeOp(scope: string): SqlFragment {
    if (scope.startsWith('!')) {
        return scope.includes('%') ? 'NOT LIKE' : '!='
    } else {
        return scope.includes('%') ? 'LIKE' : '='
    }
}

export function scopeValue(scope: string): SqlFragment {
    return scope.startsWith('!') ? scope.slice(1) : scope
}
