/**
 * app.js — Express application setup.
 *
 * Separated from index.js so the app can be imported by tests (Supertest)
 * without starting the HTTP server. This is a standard Node.js testing pattern.
 */

"use strict";

const { getDateTimeAndRequests, insertRequest } = require("./db");

const express = require("express");
const morgan = require("morgan");

const app = express();

// HTTP request logging (tiny format: method, URL, status, response-time)
app.use(morgan("tiny"));

// Parse JSON request bodies
app.use(express.json());

/**
 * GET /
 * Records this request and returns the current DB server time plus the
 * cumulative request count from the `request` table.
 */
app.get("/", async (req, res) => {
  try {
    await insertRequest();
    const response = await getDateTimeAndRequests();
    console.log(response); // Fixed: was `console.log = response` (assignment bug)
    response.api = "node";
    res.json(response);
  } catch (err) {
    console.error("Route / error:", err);
    res.status(500).json({ error: "Internal server error" });
  }
});

/**
 * GET /ping
 * Lightweight health-check endpoint. Used by:
 *   - Docker HEALTHCHECK instruction
 *   - ALB health checks
 *   - CodeDeploy ValidateService hook
 *   - CloudWatch synthetics
 *
 * Returns 200 "pong" without touching the database so it stays fast.
 */
app.get("/ping", (_req, res) => {
  res.send("pong");
});

/**
 * GET /health
 * Deeper health check — verifies the database connection is alive.
 * Used for readiness probes and CloudWatch alarms.
 */
app.get("/health", async (_req, res) => {
  try {
    await getDateTimeAndRequests();
    res.json({ status: "ok", db: "connected" });
  } catch (err) {
    console.error("Health check DB error:", err);
    res.status(503).json({ status: "error", db: "disconnected" });
  }
});

module.exports = app;
