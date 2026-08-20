// vitest.config.mjs — Vitest configuration for the Node.js backend.
//
// Why Vitest instead of Jest?
//   - Faster: native ESM support, no Babel transforms required
//   - Same API as Jest (describe/it/expect/vi.mock) — zero learning curve
//   - First-class vi.mock() hoisting (critical for mocking db.js)
//   - Active development with Node 24 support
//
// The backend source files are CommonJS (no "type":"module" in package.json).
// Vitest handles CJS→ESM interop automatically. Test files can use ESM import
// syntax; Vitest transforms them at test time.

import { defineConfig } from "vitest/config";

export default defineConfig({
  test: {
    // Run in Node.js environment (not browser/jsdom)
    environment: "node",

    // Enable Jest-compatible globals (describe, it, expect, vi, etc.)
    // so test files don't need explicit imports for every utility
    globals: true,

    // Test file patterns
    include: ["test/**/*.test.{js,mjs}"],

    // Coverage provider — V8 is built-in (no Babel required)
    coverage: {
      provider: "v8",
      reporter: ["text", "lcov", "html"],
      include: ["src/**/*.js"],
      exclude: ["src/index.js"], // Entry point not worth testing directly
      thresholds: {
        lines: 60,
        functions: 60,
        branches: 50,
        statements: 60,
      },
    },

    // Reduce noise in CI output
    reporters: process.env.CI ? ["verbose", "junit"] : ["verbose"],
    outputFile: process.env.CI ? "test-results/junit.xml" : undefined,
  },
});
