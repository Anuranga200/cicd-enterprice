/**
 * knexfile.js — Knex configuration for database migrations.
 *
 * Why Knex?
 *   - Node 24 compatible with zero issues
 *   - Supports MySQL/mysql2 natively
 *   - Pure migration runner: no ORM opinion forced on the codebase
 *   - The app can keep using raw mysql2/promise for queries
 *   - CI/CD-friendly: `knex migrate:latest` is idempotent and safe
 *   - Free and open-source (MIT)
 *   - Well-maintained (the most downloaded migration tool in the Node.js ecosystem)
 *
 * DATABASE_URL format: mysql://user:password@host:3306/database
 *
 * Migration strategy per environment:
 *   dev  → automatic on every deploy (low risk, disposable data)
 *   qa   → automatic on every deploy (regression testing environment)
 *   prod → runs in the CodeDeploy AfterInstall hook with S3-based distributed lock
 *          to ensure exactly one instance executes it per deployment
 */

"use strict";

const getDatabaseUrl = () => {
  if (process.env.DATABASE_URL) {
    return process.env.DATABASE_URL;
  }
  if (process.env.DATABASE_URL_FILE) {
    const fs = require("fs");
    return fs.readFileSync(process.env.DATABASE_URL_FILE, "utf8").trim();
  }
  throw new Error("DATABASE_URL or DATABASE_URL_FILE is required");
};

/** @type {import('knex').Knex.Config} */
module.exports = {
  client: "mysql2",

  connection: getDatabaseUrl,

  // Migration table name (stores which migrations have run)
  migrations: {
    tableName: "knex_migrations",
    directory: "./migrations",
    // Use timestamps for deterministic ordering across parallel branches
    timestampFilenamePrefix: true,
  },

  pool: {
    min: 1,
    max: 5,
    // Destroy idle connections after 30 s to free RDS connections
    idleTimeoutMillis: 30_000,
    acquireTimeoutMillis: 10_000,
  },

  // Exit cleanly after `knex migrate:latest` — important for CI/CD scripts
  asyncStackTraces: process.env.NODE_ENV !== "production",
};
