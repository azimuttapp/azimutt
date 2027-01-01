import {AttributePath, ConnectorScopeOpts, EntityRef, SqlFragment} from "@azimutt/models";

// names and values can contain quotes, escape them to not change the query
export const sqlString = (value: string): SqlFragment => `'${value.replaceAll('\\', '\\\\').replaceAll("'", "''")}'`
export const sqlName = (name: string): SqlFragment => '`' + name.replaceAll('`', '``') + '`'

export function buildSqlTable(ref: EntityRef): SqlFragment {
    return (ref.schema ? sqlName(ref.schema) + '.' : '') + sqlName(ref.entity)
}

export function buildSqlColumn(path: AttributePath): SqlFragment {
    const [head, ...tail] = path
    return sqlName(head) + (tail.length > 0 ? `->>${sqlString(`$.${tail.join('.')}`)}` : '')
}


export type ScopeFields = { database?: SqlFragment, catalog?: SqlFragment, schema?: SqlFragment, entity?: SqlFragment }

export function scopeWhere(fields: ScopeFields, opts: ConnectorScopeOpts): SqlFragment {
    const databaseFilter = fields.database && opts.database ? `${fields.database} ${scopeOp(opts.database)} ${sqlString(scopeValue(opts.database))}` : ''
    const catalogFilter = fields.catalog && opts.catalog ? `${fields.catalog} ${scopeOp(opts.catalog)} ${sqlString(scopeValue(opts.catalog))}` : ''
    const schemaFilter = fields.schema && opts.schema ? `${fields.schema} ${scopeOp(opts.schema)} ${sqlString(scopeValue(opts.schema))}` : fields.schema ? `${fields.schema} NOT IN ('information_schema', 'performance_schema')` : ''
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
