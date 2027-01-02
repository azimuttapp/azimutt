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
        const res = await fetch('https://api.openai.com/v1/chat/completions', {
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
