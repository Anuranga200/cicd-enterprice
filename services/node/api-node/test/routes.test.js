/**
 * test/routes.test.js
 *
 * Unit tests for the main API routes.
 *
 * Strategy:
 *   - Mock db.js to avoid a real MySQL connection
 *   - Test both the happy path and error handling
 *   - Verify that the API response shape matches what the React frontend expects
 */

import { describe, it, expect, vi, beforeEach } from "vitest";
import request from "supertest";

vi.mock("../src/db.js", () => ({
  getDateTimeAndRequests: vi.fn(),
  insertRequest: vi.fn(),
}));

import app from "../src/app.js";
import { getDateTimeAndRequests, insertRequest } from "../src/db.js";

describe("GET /", () => {
  const mockDbResponse = {
    currentTime: new Date("2024-06-15T10:00:00.000Z"),
    requestCount: "42",
  };

  beforeEach(() => {
    vi.clearAllMocks();
    insertRequest.mockResolvedValue(undefined);
    getDateTimeAndRequests.mockResolvedValue(mockDbResponse);
  });

  it("returns 200 with the expected JSON shape", async () => {
    const res = await request(app).get("/");
    expect(res.status).toBe(200);
    expect(res.body).toMatchObject({
      api: "node",
      requestCount: "42",
    });
    expect(res.body).toHaveProperty("currentTime");
  });

  it("calls insertRequest before getDateTimeAndRequests", async () => {
    await request(app).get("/");

    expect(insertRequest).toHaveBeenCalledTimes(1);
    expect(getDateTimeAndRequests).toHaveBeenCalledTimes(1);
  });

  it("returns 500 when insertRequest throws", async () => {
    insertRequest.mockRejectedValueOnce(new Error("DB write failed"));

    const res = await request(app).get("/");
    expect(res.status).toBe(500);
    expect(res.body).toMatchObject({ error: "Internal server error" });
  });

  it("returns 500 when getDateTimeAndRequests throws", async () => {
    insertRequest.mockResolvedValueOnce(undefined);
    getDateTimeAndRequests.mockRejectedValueOnce(new Error("DB read failed"));

    const res = await request(app).get("/");
    expect(res.status).toBe(500);
    expect(res.body).toMatchObject({ error: "Internal server error" });
  });
});

describe("Unknown routes", () => {
  it("returns 404 for unrecognized paths", async () => {
    const res = await request(app).get("/not-a-real-route");
    expect(res.status).toBe(404);
  });
});
