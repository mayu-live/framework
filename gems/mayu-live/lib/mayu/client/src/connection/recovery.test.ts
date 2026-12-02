import { afterEach, describe, expect, it, vi } from "vitest";

import { mayuRoot } from "../ui/custom-elements/registry";
import {
  getErrorCode,
  getErrorMessage,
  resetSessionEntirely,
  shouldResetSession,
} from "./recovery";

describe("session-recovery", () => {
  afterEach(() => {
    vi.restoreAllMocks();
  });

  it("extracts error messages from string and Error values", () => {
    expect(getErrorMessage("boom")).toBe("boom");
    expect(getErrorMessage(new Error("oops"))).toBe("oops");
    expect(getErrorMessage({})).toBeNull();
  });

  it("extracts error codes from error-like values", () => {
    const codedError = Object.assign(new Error("oops"), {
      code: "SESSION_EXPIRED",
    });

    expect(getErrorCode(codedError)).toBe("SESSION_EXPIRED");
    expect(getErrorCode(new Error("oops"))).toBeNull();
    expect(getErrorCode({ code: 12 })).toBeNull();
  });

  it("matches reset-worthy stream errors", () => {
    for (const code of [
      "TRANSFER_FAILED",
      "SESSION_EXPIRED",
      "SESSION_CIPHER_ERROR",
      "SESSION_RESTORE_FAILED",
      "SESSION_NOT_FOUND",
      "TOKEN_COOKIE_NOT_SET",
    ]) {
      expect(shouldResetSession({ code })).toBe(true);
    }
    expect(
      shouldResetSession(
        Object.assign(new Error("expired"), { code: "SESSION_EXPIRED" }),
      ),
    ).toBe(true);
    expect(
      shouldResetSession(
        Object.assign(new Error("whatever"), {
          code: "TOKEN_COOKIE_NOT_SET",
        }),
      ),
    ).toBe(true);
  });

  it("does not match unrelated errors", () => {
    expect(shouldResetSession(new Error("random network error"))).toBe(false);
    expect(shouldResetSession("Unknown error")).toBe(false);
    expect(shouldResetSession({ code: "SERVER_STOPPING" })).toBe(false);
  });

  it("matches on the code, not on the message", () => {
    expect(shouldResetSession(new Error("SESSION_NOT_FOUND"))).toBe(false);
    expect(shouldResetSession(new Error("Session not found"))).toBe(false);
  });

  it("replaces the page, and the old session's error with it", async () => {
    document.body.innerHTML = "<p>old</p><mayu-ui></mayu-ui>";
    mayuRoot()!.innerHTML = "<mayu-exception></mayu-exception>";
    vi.spyOn(globalThis, "fetch").mockResolvedValue(
      new Response(
        "<!DOCTYPE html>\n<html><head></head><body><p>new</p><mayu-ui></mayu-ui></body></html>",
        { status: 200, headers: { "x-mayu-session-id": "next" } },
      ),
    );

    await expect(resetSessionEntirely()).resolves.toBe("/.mayu/session/next");

    expect(document.body.innerHTML).toBe("<p>new</p><mayu-ui></mayu-ui>");
    expect(mayuRoot()!.querySelector("mayu-exception")).toBeNull();
  });

  it.each([500, 404])(
    "replaces the page with a %i page that has a session",
    async (status) => {
      document.body.innerHTML = "<p>old</p>";
      vi.spyOn(globalThis, "fetch").mockResolvedValue(
        new Response(
          "<!DOCTYPE html>\n<html><head></head><body><p>Something went wrong</p></body></html>",
          { status, headers: { "x-mayu-session-id": "next" } },
        ),
      );

      await expect(resetSessionEntirely()).resolves.toBe("/.mayu/session/next");

      expect(document.body.innerHTML).toBe("<p>Something went wrong</p>");
    },
  );

  it("raises when reset response is missing x-mayu-session-id", async () => {
    vi.spyOn(globalThis, "fetch").mockResolvedValue(
      new Response("<!DOCTYPE html>\n<html></html>", {
        status: 200,
        headers: {
          "content-type": "text/html",
        },
      }),
    );

    await expect(resetSessionEntirely()).rejects.toThrow(
      "Missing x-mayu-session-id header during session reset",
    );
  });

  it.each([null, "/login?expired=1"])(
    "preserves authorization rejection with destination %s without changing the page",
    async (location) => {
      const html = document.documentElement.outerHTML;
      const fetch = vi.spyOn(globalThis, "fetch").mockResolvedValue(
        new Response(
          JSON.stringify({ code: "APPLICATION_SESSION_REJECTED", location }),
          {
            status: 403,
            headers: { "content-type": "application/json" },
          },
        ),
      );
      await expect(resetSessionEntirely()).rejects.toEqual(
        expect.objectContaining({
          name: "StreamError",
          code: "APPLICATION_SESSION_REJECTED",
          location,
        }),
      );
      const options = fetch.mock.calls[0][1]!;
      const headers = new Headers(options.headers);
      expect(headers.get("accept")).toBe("text/html");
      expect(headers.get("x-mayu-session-recovery")).toBe("1");
      expect(document.documentElement.outerHTML).toBe(html);
    },
  );

  it("keeps ordinary HTTP failures distinct from authorization rejection", async () => {
    vi.spyOn(globalThis, "fetch").mockResolvedValue(
      new Response("Unavailable", { status: 503 }),
    );
    await expect(resetSessionEntirely()).rejects.toEqual(
      expect.objectContaining({
        name: "StreamError",
        message: "Session reset failed",
        code: null,
        location: null,
      }),
    );
  });
});
