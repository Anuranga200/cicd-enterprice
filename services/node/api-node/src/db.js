/**
 * db.js — MySQL connection pool using mysql2/promise.
 *
 * Reads the connection string from DATABASE_URL environment variable
 * or from the file path specified in DATABASE_URL_FILE (Docker secret).
 *
 * CHANGE FROM ORIGINAL: Replaced PostgreSQL `pg` driver with `mysql2/promise`.
 * SQL queries are updated to MySQL syntax (removed `public.` schema prefix,
 * which is PostgreSQL-specific).
 */

"use strict";

const fs = require("fs");
const mysql = require("mysql2/promise");

/**
 * Resolve the database connection string.
 * Supports runtime injection (DATABASE_URL) or Docker/file-based secrets
 * (DATABASE_URL_FILE) to avoid embedding credentials in environment.
 */
function getDatabaseUrl() {
  if (process.env.DATABASE_URL) {
    return process.env.DATABASE_URL;
  }
  if (process.env.DATABASE_URL_FILE) {
    return fs.readFileSync(process.env.DATABASE_URL_FILE, "utf8").trim();
  }
  throw new Error(
    "DATABASE_URL or DATABASE_URL_FILE environment variable is required"
  );
}

// Lazy-initialize the pool so it is only created when the module is first used.
// This prevents connection errors during unit tests that mock this module.
let pool = null;

function getPool() {
  if (!pool) {
    pool = mysql.createPool({
      uri: getDatabaseUrl(),
      waitForConnections: true,
      connectionLimit: 10,
      queueLimit: 0,
    });
  }
  return pool;
}

/**
 * Query the database for the current server time and request count for
 * the Node.js API. Used by the main route handler.
 *
 * @returns {{ currentTime: Date, requestCount: string }}
 */
const getDateTimeAndRequests = async () => {
  const connection = await getPool().getConnection();
  try {
    const [rows] = await connection.execute(`
      SELECT
        NOW()      AS current_time,
        COUNT(*)   AS request_count
      FROM request
      WHERE api_name = 'node'
    `);
    return {
      currentTime: rows[0].current_time,
      requestCount: rows[0].request_count,
    };
  } catch (err) {
    console.error("Database query error:", err.stack);
    throw err;
  } finally {
    connection.release();
  }
};

/**
 * Record a new API hit in the request table.
 */
const insertRequest = async () => {
  const connection = await getPool().getConnection();
  try {
    await connection.execute(
      "INSERT INTO request (api_name) VALUES ('node')"
    );
  } catch (err) {
    console.error("Database insert error:", err.stack);
    throw err;
  } finally {
    connection.release();
  }
};

module.exports = { getDateTimeAndRequests, insertRequest };
