/**
 * index.js — Application entry point.
 *
 * Imports the Express app from app.js and starts the HTTP server.
 * Handles graceful shutdown on SIGTERM (required for container runtimes
 * and CodeDeploy in-flight request draining).
 */

"use strict";

const app = require("./app");

const port = process.env.PORT || 3000;

const server = app.listen(port, () => {
  console.log(`API server listening on port ${port}`);
});

// Graceful shutdown: stop accepting new connections and wait for in-flight
// requests to complete before the process exits. Required for zero-downtime
// rolling and Blue/Green deployments.
process.on("SIGTERM", () => {
  console.debug("SIGTERM signal received: closing HTTP server");
  server.close(() => {
    console.debug("HTTP server closed");
    process.exit(0);
  });

  // Force exit after 30 s if connections don't drain
  setTimeout(() => {
    console.error("Graceful shutdown timed out — forcing exit");
    process.exit(1);
  }, 30_000);
});
