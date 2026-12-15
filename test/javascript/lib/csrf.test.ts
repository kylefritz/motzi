import { afterEach, expect, test } from "bun:test";
import type {
  AxiosHeaders as AxiosHeadersType,
  InternalAxiosRequestConfig,
} from "axios";

import { csrfToken, installCsrfHeader } from "../../../app/javascript/lib/csrf";

// axios 1.x hands request interceptors an AxiosHeaders instance. Other test
// files mock the "axios" module process-wide, so load the real class from its
// own file (a variable path keeps TypeScript from looking for types there).
const headersPath = "axios/unsafe/core/AxiosHeaders.js";
const { default: AxiosHeaders } = (await import(headersPath)) as {
  default: typeof AxiosHeadersType;
};

type Interceptor = (
  config: InternalAxiosRequestConfig
) => InternalAxiosRequestConfig;

// A stand-in for axios that keeps the installed request interceptor, so the
// test doesn't depend on the process-wide axios mocks in other test files.
function installOnFakeClient(): Interceptor {
  let interceptor: Interceptor | undefined;
  const client = {
    interceptors: {
      request: {
        use: (fn: Interceptor) => {
          interceptor = fn;
          return 0;
        },
      },
    },
  };
  installCsrfHeader(
    client as unknown as Parameters<typeof installCsrfHeader>[0]
  );
  if (!interceptor) throw new Error("installCsrfHeader added no interceptor");
  return interceptor;
}

function request(
  url: string,
  headers: Record<string, string> = {}
): InternalAxiosRequestConfig {
  return { method: "post", url, headers: new AxiosHeaders(headers) };
}

function setToken(token: string) {
  const meta = document.createElement("meta");
  meta.setAttribute("name", "csrf-token");
  meta.setAttribute("content", token);
  document.head.appendChild(meta);
}

afterEach(() => {
  document
    .querySelectorAll('meta[name="csrf-token"]')
    .forEach((el) => el.remove());
});

test("csrfToken reads the Rails meta tag", () => {
  expect(csrfToken()).toBeNull();
  setToken("token-123");
  expect(csrfToken()).toBe("token-123");
});

test("adds X-CSRF-Token to same-origin requests and keeps other headers", () => {
  const intercept = installOnFakeClient();
  setToken("token-123");

  const config = intercept(
    request("/admin/pickup_days.json", { Accept: "application/json" })
  );

  expect(config.headers.toJSON()).toEqual({
    Accept: "application/json",
    "X-CSRF-Token": "token-123",
  });
});

test("reads the token on each request, not at install", () => {
  const intercept = installOnFakeClient();
  setToken("first");
  expect(intercept(request("/admin/a.json")).headers.get("X-CSRF-Token")).toBe(
    "first"
  );

  document.querySelector('meta[name="csrf-token"]')?.remove();
  setToken("second");
  expect(intercept(request("/admin/a.json")).headers.get("X-CSRF-Token")).toBe(
    "second"
  );
});

test("sends no header without a meta tag", () => {
  const intercept = installOnFakeClient();
  expect(intercept(request("/admin/a.json")).headers.toJSON()).toEqual({});
});

test("never sends the token to another origin", () => {
  const intercept = installOnFakeClient();
  setToken("token-123");

  expect(
    intercept(request("https://example.com/x")).headers.has("X-CSRF-Token")
  ).toBe(false);
  expect(
    intercept(request("//example.com/x")).headers.has("X-CSRF-Token")
  ).toBe(false);
});
