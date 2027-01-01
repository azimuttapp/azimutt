import {Logger} from "@azimutt/utils";
import {buildConfig, NodeEnv, startServer, track} from "@azimutt/gateway";
import {version} from "./version.js";

const localHosts = ['localhost', '127.0.0.1', '[::1]']
// websites allowed to use the local gateway, others could read your databases while it's running
const defaultOrigins = ['https://azimutt.app', 'localhost', '127.0.0.1']

export function allowedOrigins(instance?: string): string {
    return [...defaultOrigins, instance, process.env.AZIMUTT_ALLOWED_ORIGINS].filter(o => !!o).join(',')
}

// names used to reach the gateway, needed when it's behind a tunnel or a proxy
export function allowedHosts(): string {
    return [...localHosts, process.env.AZIMUTT_ALLOWED_HOSTS].filter(h => !!h).join(',')
}

export async function launchGateway(dataSourceUrls: string, logger: Logger, instance?: string): Promise<void> {
    logger.log('Starting Azimutt Gateway...')
    logger.log(`Websites allowed to use it: ${allowedOrigins(instance).split(',').join(', ')}. Use the --instance option to add yours.`)
    track('cli__gateway__start', {version}, 'cli').then(() => {})
    await startServer(buildConfig({
        NODE_ENV: NodeEnv.production,
        LOG_LEVEL: 'info',
        API_HOST: 'localhost',
        API_PORT: '4177',
        CORS_ALLOW_ORIGIN: allowedOrigins(instance),
        ALLOWED_HOSTS: allowedHosts(),
        DATASOURCE_URLS: dataSourceUrls,
    }))
}
