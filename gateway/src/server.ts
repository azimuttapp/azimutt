import {IncomingHttpHeaders} from "node:http"
import fastify, {FastifyInstance} from "fastify"
import cors from "@fastify/cors"
import routes from "./routes/index"
import {Config} from "./plugins/config";
import {blockPrivateNetworks} from "./services/network";
import {isOriginAllowed, parseList, refuseRequest} from "./services/origins";

export async function startServer(config: Config): Promise<FastifyInstance> {
    if (config.BLOCK_PRIVATE_NETWORKS === 'true') blockPrivateNetworks()
    const server = fastify({
        ajv: {
            customOptions: {
                removeAdditional: 'all',
                coerceTypes: true,
                useDefaults: true,
                keywords: ['kind', 'modifier']
            }
        },
        logger: {
            level: process.env.LOG_LEVEL,
            // no query params in logs, they can have database urls with credentials
            serializers: {req: req => ({method: req.method, url: req.url?.split('?')[0], host: req.headers?.host, remoteAddress: req.socket?.remoteAddress})},
        },
    })
    process.on('unhandledRejection', exitOnError(process))
    process.on('SIGINT', closeAndExit(process, server, 'SIGINT'))
    process.on('SIGTERM', closeAndExit(process, server, 'SIGINT'))

    const allowedOrigins = parseList(config.CORS_ALLOW_ORIGIN)
    const allowedHosts = parseList(config.ALLOWED_HOSTS)
    const statusPaths = ['/', '/ping', '/health', '/status'] // can be opened from links
    const alreadyLogged = new Set<string>()
    server.addHook('onRequest', async (request, reply) => {
        const reason = refuseRequest(request.headers, allowedOrigins, allowedHosts, statusPaths.includes(request.url))
        if (reason) {
            if (!alreadyLogged.has(reason) && alreadyLogged.size < 100) {
                alreadyLogged.add(reason)
                console.warn(`Request refused: ${reason}.${refusalHelp(reason, request.headers)}`)
            }
            return reply.status(403).send({statusCode: 403, error: 'Forbidden', message: reason})
        }
    })

    if (allowedOrigins.length > 0) {
        await server.register(cors, {
            origin: allowedOrigins.includes('*') ? '*' : (origin, callback) => callback(null, !!origin && isOriginAllowed(allowedOrigins, origin)),
            credentials: true
        })

        // Chrome's Private Network Access (PNA) policy blocks public origins from fetching loopback/private addresses unless the server explicitly opts in.
        // The browser sends a preflight with `Access-Control-Request-Private-Network: true` and requires `Access-Control-Allow-Private-Network: true` in the response, independently of standard CORS.
        server.addHook('onSend', async (request, reply) => {
          if (request.headers['access-control-request-private-network'] === 'true') {
            reply.header('Access-Control-Allow-Private-Network', 'true')
          }
        })
    }
    await server.register(routes(config))
    await server.ready()

    const host = config.API_HOST
    const port = parseInt(config.API_PORT)
    await server.listen({host, port})
    return server
}

function refusalHelp(reason: string, headers: IncomingHttpHeaders): string {
    if (reason.startsWith('Host ')) return ` If you trust it, restart the gateway with the AZIMUTT_ALLOWED_HOSTS=${headers.host?.replace(/:\d+$/, '')} environment variable (ALLOWED_HOSTS for the server).`
    if (headers.origin && headers.origin !== 'null') return ` If you trust it, restart the gateway with: npx azimutt@latest gateway --instance ${headers.origin} (or CORS_ALLOW_ORIGIN for the server)`
    return ''
}

const exitOnError = (process: NodeJS.Process) => (err: string): void => {
    console.error(err)
    process.exit(1)
}

const closeAndExit = (process: NodeJS.Process, server: FastifyInstance, signal: string) => (): void => {
    server.close().then(err => {
        console.log(`close application on ${signal}`)
        process.exit(err ? 1 : 0)
    })
}
