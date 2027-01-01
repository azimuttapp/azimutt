#!/usr/bin/env node

import { copy } from 'esbuild-plugin-copy';
import * as esbuild from "esbuild";

esbuild.context({
    entryPoints: ['src/background.ts', 'src/appendButton.ts'],
    bundle: true,
    outdir: 'dist',
    plugins: [
        copy({
            assets: {
                from: ["./public/**/*"],
                to: ["./"],
            }
        })
    ]
}).then(context => context.watch()).catch(() => process.exit(1));
