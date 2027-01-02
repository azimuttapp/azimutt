import js from "@eslint/js";
import tseslint from "typescript-eslint";
import globals from "globals";

export default tseslint.config(
    {ignores: [".webpack", "out", "node_modules"]},
    js.configs.recommended,
    ...tseslint.configs.recommended,
    {languageOptions: {globals: {...globals.browser, ...globals.node}}}
);
