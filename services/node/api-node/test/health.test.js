/**
 * test/health.test.js
 *
 * Unit tests for the /ping and /health endpoints.
 *
 * Strategy:
 *   - Use Supertest to make HTTP requests against the Express app directly
 *     (no real server port is opened — Supertest handles that internally)
 *   - Mock the `db` module with vi.mock() so tests never touch a real database
 *   - This makes tests fast (<100ms), deterministic, and CI-safe
 *
 * Coverage:
 *   - /ping  → always returns 200 (no DB)
 *   - /health → returns 200 when DB is up, 503 when DB is down
 */

import { describe, it, expect, vi, beforeEach } from "vitest";
import request from "supertest";

// vi.mock is hoisted by Vitest to the top of the file before imports.
// This ensures the mock is in place before `app` imports `db`.
vi.mock("../src/db.js", () => ({
  getDateTimeAndRequests: vi.fn(),
  insertRequest: vi.fn(),
}));

import app from "../src/app.js";
import { getDateTimeAndRequests } from "../src/db.js";

describe("GET /ping", () => {
  it("returns 200 with body 'pong'", async () => {
    const res = await request(app).get("/ping");
    expect(res.status).toBe(200);
    expect(res.text).toBe("pong");
  });

  it("does not touch the database", async () => {
    await request(app).get("/ping");
    expect(getDateTimeAndRequests).not.toHaveBeenCalled();
  });
});

describe("GET /health", () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  it("returns 200 with status ok when DB is reachable", async () => {
    getDateTimeAndRequests.mockResolvedValueOnce({
      currentTime: new Date("2024-01-01"),
      requestCount: "0",
    });

    const res = await request(app).get("/health");
    expect(res.status).toBe(200);
    expect(res.body).toMatchObject({ status: "ok", db: "connected" });
  });

  it("returns 503 when DB throws an error", async () => {
    getDateTimeAndRequests.mockRejectedValueOnce(
      new Error("Connection refused")
    );

    const res = await request(app).get("/health");
    expect(res.status).toBe(503);
    expect(res.body).toMatchObject({ status: "error", db: "disconnected" });
  });
});
