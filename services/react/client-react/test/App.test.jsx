/**
 * test/App.test.jsx
 *
 * Component tests for the React App.
 *
 * Strategy:
 *   - Mock axios to prevent real HTTP requests (CI has no backend)
 *   - Use React Testing Library to render the component tree
 *   - Test user-visible behaviour: loading states, success data display, errors
 *
 * Why React Testing Library (RTL)?
 *   - Tests what the user sees, not implementation details
 *   - Encourages accessible markup (queries via role, label, text)
 *   - Official recommendation from the React team
 *   - Zero cost, MIT license
 */

import { describe, it, expect, vi, beforeEach } from "vitest";
import { render, screen, waitFor } from "@testing-library/react";
import axios from "axios";
import { App } from "../src/App";

// Mock axios — prevents real network calls in CI
vi.mock("axios");

const mockApiResponse = {
  data: {
    api: "node",
    currentTime: "2024-06-15T10:00:00.000Z",
    requestCount: "42",
  },
};

describe("App", () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  it("renders the heading", () => {
    axios.get.mockResolvedValue(mockApiResponse);
    render(<App />);
    expect(screen.getByRole("heading", { level: 1 })).toBeInTheDocument();
  });

  it("shows a loading state initially", () => {
    // Never resolves during this test
    axios.get.mockImplementation(() => new Promise(() => {}));
    render(<App />);
    expect(screen.getByText(/loading/i)).toBeInTheDocument();
  });

  it("displays API data after successful fetch", async () => {
    axios.get.mockResolvedValue(mockApiResponse);
    render(<App />);

    await waitFor(() => {
      expect(screen.getByText(/node/i)).toBeInTheDocument();
    });

    expect(screen.getByText(/42/)).toBeInTheDocument();
  });

  it("displays an error message when the API call fails", async () => {
    axios.get.mockRejectedValue(new Error("Network Error"));
    render(<App />);

    await waitFor(() => {
      expect(screen.getByText(/error/i)).toBeInTheDocument();
    });
  });
});
