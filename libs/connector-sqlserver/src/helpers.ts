import {AttributePath, ConnectorScopeOpts, EntityRef, SchemaName, SqlFragment} from "@azimutt/models";

// names and values can contain quotes, escape them to not change the query
export const sqlString = (value: string): SqlFragment => `'${value.replaceAll("'", "''")}'`
export const sqlName = (name: string): SqlFragment => `[${name.replaceAll(']', ']]')}]`

export function buildSqlTable(ref: EntityRef): SqlFragment {
    return (ref.schema ? sqlName(ref.schema) + '.' : '') + sqlName(ref.entity)
}

export function buildSqlColumn(path: AttributePath): SqlFragment {
    const [head, ...tail] = path
    if (tail.length > 0) {
        return `JSON_VALUE(${sqlName(head)}, ${sqlString(`$.${tail.join('.')}`)})`
    } else {
        return sqlName(head)
    }
}


export function buildColumnType(schema?: SchemaName): SqlFragment {
    const prefix = schema ? `${schema}.` : ''
    return `${prefix}DATA_TYPE
               + CASE
                     WHEN ${prefix}DATA_TYPE IN ('char', 'nchar', 'varchar', 'nvarchar', 'binary', 'varbinary')
                         AND ${prefix}CHARACTER_MAXIMUM_LENGTH > 0 THEN
                         COALESCE('(' + CONVERT(varchar, ${prefix}CHARACTER_MAXIMUM_LENGTH) + ')', '')
                     ELSE '' END
               + CASE
                     WHEN DATA_TYPE IN ('decimal', 'numeric') THEN
                         COALESCE('(' + CONVERT(varchar, ${prefix}NUMERIC_PRECISION) + ',' +
                                  CONVERT(varchar, ${prefix}NUMERIC_SCALE) +
                                  ')', '')
                     ELSE '' END`
}

export type ScopeFields = { database?: SqlFragment, catalog?: SqlFragment, schema?: SqlFragment, entity?: SqlFragment }

export function scopeWhere(fields: ScopeFields, opts: ConnectorScopeOpts): SqlFragment {
    const databaseFilter = fields.database && opts.database ? `${fields.database} ${scopeOp(opts.database)} ${sqlString(scopeValue(opts.database))}` : ''
    const catalogFilter = fields.catalog && opts.catalog ? `${fields.catalog} ${scopeOp(opts.catalog)} ${sqlString(scopeValue(opts.catalog))}` : ''
    const schemaFilter = fields.schema && opts.schema ? `${fields.schema} ${scopeOp(opts.schema)} ${sqlString(scopeValue(opts.schema))}` : fields.schema ? `${fields.schema} NOT IN ('information_schema', 'sys')` : ''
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
