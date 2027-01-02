import type {FastifyInstance} from "fastify"
import type {Config} from "./plugins/config"

export {NodeEnv, buildConfig} from "./plugins/config"

// loaded only when needed, connectors can be used without the server
export const startServer = async (config: Config): Promise<FastifyInstance> => (await import("./server.js")).startServer(config)
export {getConnector, availableConnectors} from "./services/connector"
export {track} from "./services/tracking"
