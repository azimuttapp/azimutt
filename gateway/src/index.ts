import type {FastifyInstance} from "fastify"
import type {Config} from "./plugins/config"

export {NodeEnv, buildConfig} from "./plugins/config"

// loaded only when needed: fastify needs Node.js 18.19, but connectors can be used without it
export const startServer = async (config: Config): Promise<FastifyInstance> => (await import("./server")).startServer(config)
export {getConnector, availableConnectors} from "./services/connector"
export {track} from "./services/tracking"
