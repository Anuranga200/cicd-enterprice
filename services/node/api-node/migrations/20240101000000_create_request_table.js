/**
 * Migration: 001 — Create request table
 *
 * This is the initial schema migration.
 *
 * IMPORTANT — Rollback safety note:
 * Dropping the `request` table in the `down()` function will DESTROY ALL DATA.
 * In production, never run `knex migrate:rollback` against this migration
 * unless you have a verified RDS snapshot and a deliberate recovery plan.
 *
 * Safe rollback strategy:
 *   1. Restore from the RDS automated snapshot taken before deployment.
 *   2. Only call `knex migrate:rollback` in dev/qa where data loss is acceptable.
 *   3. In production: roll forward with a new migration that undoes the schema change
 *      without destroying data (rename table, add nullable column, etc.).
 *
 * See docs/rollback.md for the full database rollback decision tree.
 */

"use strict";

/**
 * @param {import('knex').Knex} knex
 */
exports.up = async function (knex) {
  await knex.schema.createTableIfNotExists("request", (table) => {
    table.bigIncrements("id").primary();
    table.string("api_name", 50).notNullable().index();
    table.timestamp("created_at").defaultTo(knex.fn.now()).notNullable();
  });
};

/**
 * @param {import('knex').Knex} knex
 *
 * WARNING: This destroys all request log data.
 * Only safe to use in dev and QA environments.
 */
exports.down = async function (knex) {
  await knex.schema.dropTableIfExists("request");
};
