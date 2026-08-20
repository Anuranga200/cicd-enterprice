// vitest.config.mjs — Vitest configuration for the React frontend.
//
// Why Vitest instead of Jest?
//   - Vite project: Vitest uses the same Vite plugin pipeline.
//     No Babel, no separate transform config.
//   - ESM-first: the frontend uses "type":"module". Jest requires
//     complex Babel/transform setup for ESM. Vitest handles it natively.
//   - Co-located config with vite.config.js — one less file to maintain.
//   - Same API as Jest: no learning curve for the team.

import { defineConfig } from "vitest/config";
import react from "@vitejs/plugin-react-swc";

export default defineConfig({
  plugins: [react()],
  test: {
    // Use jsdom to simulate a browser DOM environment for React component tests
    environment: "jsdom",

    // Make jest-dom matchers (toBeInTheDocument, etc.) available globally
    setupFiles: ["./test/setup.js"],

    // Enable Jest-compatible globals
    globals: true,

    // Test file patterns
    include: ["test/**/*.test.{js,jsx,mjs}"],

    // Coverage
    coverage: {
      provider: "v8",
      reporter: ["text", "lcov", "html"],
      include: ["src/**/*.{js,jsx}"],
      exclude: ["src/main.jsx"],
      thresholds: {
        lines: 60,
        functions: 60,
        branches: 50,
        statements: 60,
      },
    },

    reporters: process.env.CI ? ["verbose", "junit"] : ["verbose"],
    outputFile: process.env.CI ? "test-results/junit.xml" : undefined,
  },
});
