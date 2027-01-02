import {z} from "zod";

// create a key: https://platform.openai.com/api-keys
export const OpenAIKey = z.string()
export type OpenAIKey = z.infer<typeof OpenAIKey>

export const OpenAIModel = z.enum(['gpt-4o', 'gpt-4-turbo', 'gpt-3.5-turbo'])
export type OpenAIModel = z.infer<typeof OpenAIModel>

export class OpenAIConnector {
    constructor(private opts: { apiKey: OpenAIKey, model: OpenAIModel }) {
    }

    // one call only, so no need for the `openai` package (heavy and not supported by old browsers)
    // https://platform.openai.com/docs/api-reference/chat/create
    query = async (system: string, user: string): Promise<string> => {
        const res = await fetchWithRetry('https://api.openai.com/v1/chat/completions', {
            method: 'POST',
            headers: {'Content-Type': 'application/json', Authorization: `Bearer ${this.opts.apiKey}`},
            body: JSON.stringify({
                model: this.opts.model,
                messages: [
                    {role: 'system', content: system},
                    {role: 'user', content: user},
                ].filter(m => m.content),
            })
        })
        const body: any = await res.json().catch(() => undefined)
        if (!res.ok) throw new Error(`${res.status} ${body?.error?.message || res.statusText}`)
        return body?.choices?.[0]?.message?.content || 'Invalid LLM answer :/'
    }
}

// try again when the API is overloaded or can't be reached, but not for other errors (bad key, bad request...)
async function fetchWithRetry(url: string, init: RequestInit, retries: number = 2, delay: number = 500): Promise<Response> {
    const res = await fetch(url, init).catch(err => retries > 0 ? undefined : Promise.reject(err))
    if (res && (retries === 0 || !(res.status === 429 || res.status >= 500))) return res
    const asked = Number(res?.headers.get('retry-after') || 0) * 1000 // in seconds
    await new Promise(resolve => setTimeout(resolve, Math.min(Math.max(asked || 0, delay), 10_000)))
    return fetchWithRetry(url, init, retries - 1, delay * 2)
}
