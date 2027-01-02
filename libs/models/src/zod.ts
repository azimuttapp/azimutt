import type {ZodError, ZodType} from "zod";
import {limitDepth, getValueDeep, groupBy, pluralizeL, Result, stringify} from "@azimutt/utils";

type ZodIssue = ZodError["issues"][number]

export const zodParse = <T>(typ: ZodType<T>, label?: string) => (value: T): Result<T, string> => {
    const res = typ.safeParse(value)
    return res.success ? Result.success(res.data) : Result.failure(zodErrorToString(res.error, typ, label, value))
}

export const zodParseAsync = <T>(typ: ZodType<T>, label?: string) => (value: T): Promise<T> => zodParse(typ, label)(value).mapError(e => new Error(e)).toPromise()
export const zodStringify = <T>(typ: ZodType<T>, label?: string) => (value: T): string => JSON.stringify(zodParse(typ, label)(value).getOrThrow())

const toPath = (path: PropertyKey[]): (string | number)[] => path.map(p => typeof p === 'symbol' ? p.toString() : p)
const pathToString = (path: (string | number)[]): string => path.length === 0 ? '_root_' : `.${path.join('.')}`
const normalizePath = (path: (string | number)[]): string => pathToString(path.map(p => typeof p === 'number' ? '?' : p))

export function zodErrorToString<T>(e: ZodError, typ: ZodType<T>, label: string | undefined, value: any): string {
    const name = label || typ.description || 'ZodType'
    const len = e.issues.length
    if (len === 0) {
        return `Invalid ${name}, but no issue found...`
    } else if (len === 1) {
        return `Invalid ${name}, ${zodIssueToString(e.issues[0], value)}`
    } else if (len <= 10) {
        return `Invalid ${name}, ${len} issues:${e.issues.map(i => `\n- ${zodIssueToString(i, value)}`).join('')}`
    } else {
        const issuesGroups = groupBy(e.issues, i => i.message + ':' + normalizePath(toPath(i.path)))
        const formattedGroups = Object.entries(issuesGroups).map(([_, [issue, ...others]]) => {
            if (others.length === 0) {
                return `\n- ${zodIssueToString(issue, value)}`
            } else {
                return `\n- at ${normalizePath(toPath(issue.path))}: ${zodIssueMessageToString(issue, value)} (${pathToString(toPath(issue.path))} and ${others.length} more)`
            }
        })
        return `Invalid ${name}, ${len} issues found in ${pluralizeL(formattedGroups, 'group')}:${formattedGroups.join('')}`
    }
}

function zodIssueToString(issue: ZodIssue, value: any): string {
    return `at ${pathToString(toPath(issue.path))}: ${zodIssueMessageToString(issue, value)}`
}

function zodIssueMessageToString(issue: ZodIssue, value: any): string {
    const path = toPath(issue.path)
    if (issue.code === 'unrecognized_keys') {
        return `invalid additional key${issue.keys.length > 1 ? 's:' : ''} ${issue.keys.map(k => `'${k}' (${stringify(getValueDeep(value, path.concat(k)))})`).join(', ')}`
    } else if (issue.code === 'invalid_type') {
        const received = getValueDeep(value, path)
        return `expect '${issue.expected === 'record' ? 'object' : issue.expected}' but got '${typeName(received)}' (${stringify(received)})`
    } else if (issue.code === 'invalid_value') { // for literals and enums
        return `expect ${showOptions(issue.values)} but got ${stringify(getValueDeep(value, path))}`
    } else if (issue.code === 'invalid_union' && 'options' in issue && Array.isArray(issue.options)) { // for discriminated unions
        return `expect \`${issue.options.map(o => stringify(o)).join(' | ')}\` but got ${stringify(getValueDeep(value, path))}`
    } else if (issue.code === 'invalid_union') {
        return `invalid union for ${stringify(limitDepth(getValueDeep(value, path), 3))}`
    } else {
        return issue.message
    }
}

const showOptions = (values: unknown[]): string => values.length === 1 ? stringify(values[0]) : `\`${values.map(v => stringify(v)).join(' | ')}\``

function typeName(value: unknown): string {
    if (value === null) return 'null'
    if (Array.isArray(value)) return 'array'
    if (value instanceof Date) return 'date'
    if (Number.isNaN(value)) return 'nan'
    return typeof value
}
