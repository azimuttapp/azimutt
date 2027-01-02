import {z} from "zod";

export type Uuid = string
export const Uuid = z.guid() // not z.uuid(), it rejects some ids (version or variant bits)

export const zero: Uuid = "00000000-0000-0000-0000-000000000000"
