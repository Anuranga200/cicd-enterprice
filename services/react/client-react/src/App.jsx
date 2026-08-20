/**
 * App.jsx — Main React application component.
 *
 * CHANGES FROM ORIGINAL:
 *   - Removed /api/golang/ calls. The Go API is out of scope for this
 *     deployment. Only the Node.js backend at /api/node/ is deployed.
 *   - API base URL is read from import.meta.env.VITE_API_BASE_URL so that
 *     the same build artifact can be configured per-environment without
 *     secrets being embedded in the JavaScript bundle.
 *   - ReactQueryDevtools only rendered in development mode (never ships
 *     to production in the static S3 build).
 *
 * Environment variables (non-secret, set at build time via GitHub Actions):
 *   VITE_API_BASE_URL — base URL for backend API requests
 *                       e.g., https://alb.us-east-1.elb.amazonaws.com
 *                       Omit trailing slash.
 */

import {
  QueryClient,
  QueryClientProvider,
  useQuery,
} from "@tanstack/react-query";
import axios from "axios";
import "./App.css";

// Only include devtools in the bundle during local development.
// Vite tree-shakes this import out of production builds.
const isDev = import.meta.env.DEV;
const ReactQueryDevtools = isDev
  ? (await import("@tanstack/react-query-devtools")).ReactQueryDevtools
  : null;

const queryClient = new QueryClient({
  defaultOptions: {
    queries: {
      // Refresh data every 30 s (matches the original polling behaviour)
      refetchInterval: 30_000,
      // Do not retry on 4xx/5xx — show error immediately
      retry: false,
    },
  },
});

/**
 * Constructs the full API URL from the environment variable.
 * Falls back to an empty string (relative URL) for local Vite dev server
 * where the proxy handles /api/node/* routing.
 */
const API_BASE = (import.meta.env.VITE_API_BASE_URL ?? "").replace(/\/$/, "");

function CurrentTime() {
  const apiUrl = `${API_BASE}/api/node/`;

  const { isLoading, error, data, isFetching } = useQuery({
    queryKey: ["node-api"],
    queryFn: () => axios.get(apiUrl).then((res) => res.data),
    refetchInterval: 30_000,
  });

  if (isLoading) return <p>Loading from Node.js API...</p>;

  if (error)
    return (
      <p className="error">
        Error reaching Node.js API: {error.message}
      </p>
    );

  return (
    <div className="api-card">
      <p>
        <strong>API:</strong> {data.api}
      </p>
      <p>
        <strong>DB Time:</strong> {String(data.currentTime)}
      </p>
      <p>
        <strong>Request Count:</strong> {String(data.requestCount)}
      </p>
      {isFetching && <span className="updating">Updating…</span>}
    </div>
  );
}

export function App() {
  return (
    <QueryClientProvider client={queryClient}>
      <h1>anu-app 👋</h1>
      <CurrentTime />
      {isDev && ReactQueryDevtools && (
        <ReactQueryDevtools initialIsOpen={false} />
      )}
    </QueryClientProvider>
  );
}

export default App;
