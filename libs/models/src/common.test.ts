import {describe, expect, test} from "@jest/globals";
import {JsValue, Uuid} from "./common";

describe('common', () => {
    test('JsValue accepts what databases return', () => {
        class Interval {
            days = 1
            toPostgres = () => '1 day'
        }
        class ObjectId {
            toJSON = () => '65a000000000000000000001'
        }
        expect(JsValue.parse({a: [1, 'b', null, true, {c: 1.5}]})).toEqual({a: [1, 'b', null, true, {c: 1.5}]})
        expect(JsValue.parse(new Date(0))).toEqual(new Date(0))
        expect(JsValue.parse(Infinity)).toEqual(Infinity)
        expect(JsValue.parse([{span: new Interval()}])).toEqual([{span: {days: 1}}])
        class Collection { // ex: Oracle VARRAY
            toJSON = () => [1, {a: 2}]
        }
        expect(JsValue.parse([{list: new Collection()}])).toEqual([{list: [1, {a: 2}]}])
        expect(JsValue.parse([{_id: new ObjectId()}])).toEqual([{_id: '65a000000000000000000001'}])
        expect(JsValue.safeParse(undefined).success).toEqual(false)
        expect(JsValue.safeParse(new Map()).success).toEqual(false)
    })
    test('Uuid accepts any version and variant', () => {
        expect(Uuid.safeParse('00000000-0000-0000-0000-000000000001').success).toEqual(true)
        expect(Uuid.safeParse('bad').success).toEqual(false)
    })
})
