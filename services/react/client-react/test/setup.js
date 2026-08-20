// test/setup.js — Global test setup for React Testing Library
//
// This file runs before every test file (configured via vitest.config.mjs
// `setupFiles`). It imports @testing-library/jest-dom which extends Vitest's
// expect() with DOM-specific matchers like:
//   .toBeInTheDocument()
//   .toHaveTextContent()
//   .toBeVisible()
//   .toHaveAttribute()

import "@testing-library/jest-dom";
