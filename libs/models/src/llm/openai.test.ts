import {afterEach, describe, expect, jest, test} from "@jest/globals";
import {OpenAIConnector} from "./openai";

describe('openai', () => {
    const llm = new OpenAIConnector({apiKey: 'sk-test', model: 'gpt-4o'})
    const answer = (status: number, body: object) => jest.spyOn(globalThis, 'fetch').mockResolvedValue(new Response(JSON.stringify(body), {status}))
    afterEach(() => { jest.restoreAllMocks() })

    test('query', async () => {
        const fetch = answer(200, {choices: [{message: {role: 'assistant', content: 'SELECT 1'}}]})
        expect(await llm.query('', 'one')).toEqual('SELECT 1')
        const [url, opts] = fetch.mock.calls[0]
        expect(url).toEqual('https://api.openai.com/v1/chat/completions')
        expect(JSON.parse(opts?.body as string)).toEqual({model: 'gpt-4o', messages: [{role: 'user', content: 'one'}]})
        expect(opts?.headers).toMatchObject({Authorization: 'Bearer sk-test'})
    })
    test('retry when the API is overloaded', async () => {
        const fetch = answer(200, {choices: [{message: {content: 'SELECT 1'}}]}).mockResolvedValueOnce(new Response('{}', {status: 429}))
        expect(await llm.query('a', 'b')).toEqual('SELECT 1')
        expect(fetch).toHaveBeenCalledTimes(2)
    })
    test('error', async () => {
        const fetch = answer(401, {error: {message: 'Incorrect API key provided'}})
        await expect(llm.query('a', 'b')).rejects.toThrow('401 Incorrect API key provided')
        expect(fetch).toHaveBeenCalledTimes(1)
    })
})
