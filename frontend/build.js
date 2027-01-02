// usage: node build.js <outfile> [--watch]
const esbuild = require("esbuild")

const [outfile, mode] = process.argv.slice(2)
const watch = mode === "--watch"

// zod includes its error messages in 50 languages, and they are not used
const noZodLocales = {
    name: "no-zod-locales",
    setup(build) {
        build.onResolve({filter: /locales\/index\.c?js$/}, args => /[\\/]zod[\\/]/.test(args.importer) ? {path: args.path, namespace: "empty"} : undefined)
        build.onLoad({filter: /.*/, namespace: "empty"}, () => ({contents: "module.exports = {}"}))
    }
}

const options = {
    entryPoints: ["ts-src/index.ts"],
    outfile,
    bundle: true,
    sourcemap: true,
    minify: !watch,
    target: ["chrome100", "firefox100", "safari15"], // like the browserslist of the root package.json
    logOverride: {"unsupported-regexp": "error"}, // a regular expression not supported breaks the whole script
    logLevel: "info",
    plugins: [noZodLocales]
}

if (watch) esbuild.context(options).then(ctx => ctx.watch())
else esbuild.build(options).catch(() => process.exit(1))
