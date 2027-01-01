import {ipcMain, IpcMainInvokeEvent} from "electron";
import {
    AttributeRef,
    Connector,
    ConnectorAttributeStats,
    ConnectorDefaultOpts,
    ConnectorEntityStats,
    Database,
    DatabaseQuery,
    DatabaseUrl,
    DatabaseUrlParsed,
    DesktopBridge,
    EntityRef,
    parseDatabaseUrl,
    QueryAnalyze,
    QueryResults
} from "@azimutt/models";
import {postgres} from "@azimutt/connector-postgres";
import {logger} from "./logger";

/* eslint @typescript-eslint/no-explicit-any: 0 */
// only Azimutt can use the bridge: it gives access to databases and other websites can be opened in the window
export const setupBridge = (azimuttUrl: string): void => {
    const azimuttOrigin = new URL(azimuttUrl).origin
    const handle = <T extends unknown[], R>(channel: string, exec: (...args: T) => R): void => {
        ipcMain.handle(channel, (e: IpcMainInvokeEvent, ...args: unknown[]) =>
            e.senderFrame && new URL(e.senderFrame.url).origin === azimuttOrigin ? exec(...args as T) : Promise.reject(new Error('Not allowed')))
    }
    // define a bridge object to benefit from TS typing, but don't forget to put these functions in `ipcMain.handle`
    const bridge: DesktopBridge = {
        versions: {node: (): string => "", chrome: (): string => "", electron: (): string => ""},
        ping: ping,
        getSchema: (url: DatabaseUrl): Promise<Database> =>
            withConnector(url, (conn, parsedUrl) => conn.getSchema(application, parsedUrl, {...opts, inferRelations: true, ignoreErrors: true})),
        getQueryHistory: (url: DatabaseUrl): Promise<DatabaseQuery[]> =>
            withConnector(url, (conn, parsedUrl) => conn.getQueryHistory(application, parsedUrl, opts)),
        // eslint-disable-next-line @typescript-eslint/no-explicit-any
        execute: (url: DatabaseUrl, query: string, parameters: any[]): Promise<QueryResults> =>
            withConnector(url, (conn, parsedUrl) => conn.execute(application, parsedUrl, query, parameters, opts)),
        // eslint-disable-next-line @typescript-eslint/no-explicit-any
        analyze: (url: DatabaseUrl, query: string, parameters: any[]): Promise<QueryAnalyze> =>
            withConnector(url, (conn, parsedUrl) => conn.analyze(application, parsedUrl, query, parameters, opts)),
        getEntityStats: (url: DatabaseUrl, ref: EntityRef): Promise<ConnectorEntityStats> =>
            withConnector(url, (conn, parsedUrl) => conn.getEntityStats(application, parsedUrl, ref, opts)),
        getAttributeStats: (url: DatabaseUrl, ref: AttributeRef): Promise<ConnectorAttributeStats> =>
            withConnector(url, (conn, parsedUrl) => conn.getAttributeStats(application, parsedUrl, ref, opts)),
    }
    handle('ping', () => bridge.ping())
    handle('getSchema', (url: DatabaseUrl) => bridge.getSchema(url))
    handle('getQueryHistory', (url: DatabaseUrl) => bridge.getQueryHistory(url))
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    handle('execute', (url: DatabaseUrl, query: string, parameters: any[]) => bridge.execute(url, query, parameters))
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    handle('analyze', (url: DatabaseUrl, query: string, parameters: any[]) => bridge.analyze(url, query, parameters))
    handle('getEntityStats', (url: DatabaseUrl, ref: EntityRef) => bridge.getEntityStats(url, ref))
    handle('getAttributeStats', (url: DatabaseUrl, ref: AttributeRef) => bridge.getAttributeStats(url, ref))
}
/* eslint @typescript-eslint/no-explicit-any: 2 */

const application = 'azimutt-desktop'
const opts: ConnectorDefaultOpts = {logger}

async function ping(): Promise<string> {
    return 'pong'
}

function withConnector<T>(url: DatabaseUrl, exec: (conn: Connector, parsedUrl: DatabaseUrlParsed) => Promise<T>): Promise<T> {
    // FIXME: got error: "Error: Could not locate the bindings file." :(
    const parsedUrl = parseDatabaseUrl(url)
    /* if (parsedUrl.kind === 'couchbase') {
        return exec(parsedUrl, couchbase)
    } else if (parsedUrl.kind === 'mongodb') {
        return exec(parsedUrl, mongodb)
    } else */ if (parsedUrl.kind === 'postgres') {
        return exec(postgres, parsedUrl)
    } else {
        return Promise.reject(`Not supported database: '${parsedUrl.kind || url}'`)
    }
}
