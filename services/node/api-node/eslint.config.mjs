// eslint.config.mjs — ESLint flat config for Node.js 24
import js from "@eslint/js";
import globals from "globals";

export default [
  js.configs.recommended,
  {
    languageOptions: {
      ecmaVersion: 2024,
      sourceType: "commonjs",
      globals: {
        ...globals.node,
      },
    },
    rules: {
      // Best practices
      "no-console": "off",        // Console usage is intentional in a server app
      "no-unused-vars": ["error", { argsIgnorePattern: "^_" }],
      "no-var": "error",
      "prefer-const": "error",
      "eqeqeq": ["error", "always"],
      "no-throw-literal": "error",

      // Async safety
      "no-return-await": "error",
      "require-await": "error",

      // Style (complementary to Prettier)
      "no-multiple-empty-lines": ["error", { max: 1 }],
      "no-trailing-spaces": "error",
    },
  },
  {
    // Relax rules in test files
    files: ["test/**/*.js", "test/**/*.mjs"],
    languageOptions: {
      globals: {
        ...globals.node,
      },
    },
    rules: {
      "no-unused-vars": "off",
      "require-await": "off",
    },
  },
];
