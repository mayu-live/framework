import { beforeEach, afterEach, describe, expect, it, vi } from "vitest";

const {
  initInputStreamMock,
  initCallbackStreamMock,
  getErrorMessageMock,
  shouldResetSessionMock,
  resetSessionEntirelyMock,
  updateConnectionStatusMock,
  updateReconnectStatusMock,
} = vi.hoisted(() => {
  return {
    initInputStreamMock: vi.fn(),
    initCallbackStreamMock: vi.fn(),
    getErrorMessageMock: vi.fn((error: unknown) =>
      error instanceof Error ? error.message : String(error),
    ),
    shouldResetSessionMock: vi.fn(),
    resetSessionEntirelyMock: vi.fn(),
    updateConnectionStatusMock: vi.fn(),
    updateReconnectStatusMock: vi.fn(),
  };
});

vi.mock("./command-stream", () => ({
  openCommandStream: initInputStreamMock,
}));

vi.mock("./event-stream", () => ({
  openEventStream: initCallbackStreamMock,
}));

vi.mock("../protocol/event-codec", () => ({
  ClientEventEncoderStream: class ClientEventEncoderStream extends TransformStream {},
}));

vi.mock("./recovery", () => ({
  getErrorMessage: getErrorMessageMock,
  shouldResetSession: shouldResetSessionMock,
  resetSessionEntirely: resetSessionEntirelyMock,
}));

vi.mock("../ui/status", () => ({
  updateConnectionStatus: updateConnectionStatusMock,
  updateReconnectStatus: updateReconnectStatusMock,
}));

import { encode as pack } from "../protocol/msgpack";
import SessionConnection from "./session-connection";
import { StreamError } from "./stream-error";

// One batch as a frame of the command stream.
function encode(batch: unknown[], seq = 1) {
  const payload = pack([seq, batch]);
  const frame = new Uint8Array(4 + payload.length);
  new DataView(frame.buffer).setUint32(0, payload.length);
  frame.set(payload, 4);
  return frame;
}

type Collaborators = {
  runtime: { applyBatch: (batch: any) => unknown };
  mayu: {
    setWriter: (writer: any) => void;
    clearWriter: () => void;
    dispose?: () => void;
  };
  endpoint: string;
  sleep?: (milliseconds: number) => Promise<void>;
  reload?: () => void;
  early?: any;
};

// The transfer state the next connection starts out holding.
let initialTransferState: Blob | null = null;
let lastConnection: SessionConnection | null = null;
const acknowledgeMock = vi.fn();

function setTransferState(state: Blob | null) {
  initialTransferState = state;
}

function getTransferState() {
  return lastConnection!.transferState;
}

function createConnection({
  runtime,
  mayu,
  endpoint,
  sleep,
  reload,
  early,
}: Collaborators) {
  lastConnection = new SessionConnection({
    endpoint,
    sleep,
    reload,
    early,
    transferState: initialTransferState,
    onRejected: mayu.dispose,
    applyBatch: async (batch) => {
      await runtime.applyBatch(batch);
    },
    outbox: {
      attach: mayu.setWriter,
      detach: mayu.clearWriter,
      acknowledge: acknowledgeMock,
    },
  });
  return lastConnection;
}

describe("session-connection", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    setTransferState(null);
    vi.spyOn(console, "error").mockImplementation(() => undefined);
    vi.spyOn(console, "warn").mockImplementation(() => undefined);
    vi.spyOn(console, "info").mockImplementation(() => undefined);
  });

  afterEach(() => {
    vi.restoreAllMocks();
    vi.unstubAllGlobals();
  });

  it.each([
    ["APPLICATION_SESSION_REJECTED", "session has expired"],
    ["REQUEST_ORIGIN_REJECTED", "server rejected this connection"],
  ])("stops retries and clears transfer state on %s", async (code, notice) => {
    setTransferState(new Blob(["old"]));
    initInputStreamMock.mockRejectedValue(new StreamError("Rejected", code));
    const mayu = { dispose: vi.fn(), clearWriter: vi.fn() };
    const sleep = vi.fn();
    await createConnection({
      runtime: {} as any,
      mayu: mayu as any,
      endpoint: "/session",
      sleep,
    }).run();
    expect(mayu.dispose).toHaveBeenCalledTimes(1);
    expect(initInputStreamMock).toHaveBeenCalledTimes(1);
    expect(sleep).not.toHaveBeenCalled();
    expect(resetSessionEntirelyMock).not.toHaveBeenCalled();
    expect(getTransferState()).toBeNull();
    expect(document.querySelector('[role="alert"]')?.textContent).toContain(
      notice,
    );
    document.querySelector('[role="alert"]')?.remove();
  });

  it("stops an established stream on SessionInvalidated", async () => {
    initInputStreamMock.mockResolvedValue(
      new ReadableStream({
        start(controller) {
          controller.enqueue(encode([["SessionInvalidated", null]]));
          controller.close();
        },
      }),
    );
    initCallbackStreamMock.mockReturnValue({
      writable: new WritableStream(),
      failure: null,
    });
    const mayu = { dispose: vi.fn(), clearWriter: vi.fn(), setWriter: vi.fn() };
    const sleep = vi.fn();
    await createConnection({
      runtime: { applyBatch: vi.fn() } as any,
      mayu: mayu as any,
      endpoint: "/session",
      sleep,
    }).run();
    expect(mayu.dispose).toHaveBeenCalledTimes(1);
    expect(sleep).not.toHaveBeenCalled();
    expect(initInputStreamMock).toHaveBeenCalledTimes(1);
    document.querySelector('[role="alert"]')?.remove();
  });

  it.each(["streaming", "fallback"])(
    "stops retries on an origin rejection from the %s callback transport",
    async (mode) => {
      initInputStreamMock.mockResolvedValue(new ReadableStream());
      const error = new StreamError("Rejected", "REQUEST_ORIGIN_REJECTED");
      initCallbackStreamMock.mockReturnValue({
        writable: new WritableStream({
          start(controller) {
            if (mode === "fallback") controller.error(error);
          },
        }),
        failure: mode === "streaming" ? Promise.reject(error) : null,
      });
      const mayu = {
        dispose: vi.fn(),
        clearWriter: vi.fn(),
        setWriter: vi.fn(),
      };
      const sleep = vi.fn();
      await createConnection({
        runtime: {} as any,
        mayu: mayu as any,
        endpoint: "/session",
        sleep,
      }).run();
      expect(mayu.dispose).toHaveBeenCalledTimes(1);
      expect(initInputStreamMock).toHaveBeenCalledTimes(1);
      expect(sleep).not.toHaveBeenCalled();
      expect(resetSessionEntirelyMock).not.toHaveBeenCalled();
      expect(document.querySelector('[role="alert"]')?.textContent).toContain(
        "server rejected this connection",
      );
      document.querySelector('[role="alert"]')?.remove();
    },
  );

  it("falls back to retry sleep when session reset fails", async () => {
    const inputError = new Error("stream down");
    const resetError = new Error("reset failed");
    const stopError = new Error("stop test loop");

    initInputStreamMock.mockRejectedValue(inputError);
    shouldResetSessionMock.mockReturnValue(true);
    resetSessionEntirelyMock.mockRejectedValue(resetError);

    const sleepMock = vi.fn(async () => {
      throw stopError;
    });

    const runtime = { applyBatch: vi.fn() };
    const mayu = {
      setWriter: vi.fn(),
      clearWriter: vi.fn(),
    };

    const connection = createConnection({
      runtime: runtime as any,
      mayu: mayu as any,
      endpoint: "/.mayu/session/test",
      sleep: sleepMock,
    });

    await expect(connection.run()).rejects.toBe(stopError);

    expect(shouldResetSessionMock).toHaveBeenCalledWith(inputError);
    expect(resetSessionEntirelyMock).toHaveBeenCalledTimes(1);
    expect(sleepMock).toHaveBeenCalledWith(1000);
    expect(mayu.clearWriter).toHaveBeenCalled();
  });

  it.each([
    ["APPLICATION_SESSION_REJECTED", "session has expired"],
    ["REQUEST_ORIGIN_REJECTED", "server rejected this connection"],
  ])(
    "stops retries when replacement-session recovery returns %s",
    async (code, notice) => {
      setTransferState(new Blob(["old transfer"]));
      initInputStreamMock.mockRejectedValue(
        new StreamError("Session not found", "SESSION_NOT_FOUND"),
      );
      shouldResetSessionMock.mockReturnValue(true);
      resetSessionEntirelyMock.mockRejectedValue(
        new StreamError("Rejected", code),
      );
      const mayu = { dispose: vi.fn(), clearWriter: vi.fn() };
      const sleep = vi.fn(async () => {
        throw new Error("Recovery rejection must not retry");
      });
      await createConnection({
        runtime: {} as any,
        mayu: mayu as any,
        endpoint: "/session",
        sleep,
      }).run();
      expect(initInputStreamMock).toHaveBeenCalledTimes(1);
      expect(resetSessionEntirelyMock).toHaveBeenCalledTimes(1);
      expect(sleep).not.toHaveBeenCalled();
      expect(mayu.dispose).toHaveBeenCalledOnce();
      expect(mayu.clearWriter).toHaveBeenCalledOnce();
      expect(getTransferState()).toBeNull();
      expect(updateConnectionStatusMock).toHaveBeenLastCalledWith("expired");
      expect(updateReconnectStatusMock).toHaveBeenLastCalledWith(null);
      expect(document.querySelector('[role="alert"]')?.textContent).toContain(
        notice,
      );
      document.querySelector('[role="alert"]')?.remove();
    },
  );

  it("performs the requested document redirect when recovery rejects authorization", async () => {
    const replace = vi.fn();
    vi.stubGlobal("window", { location: { replace } });
    initInputStreamMock.mockRejectedValue(
      new StreamError("Session not found", "SESSION_NOT_FOUND"),
    );
    shouldResetSessionMock.mockReturnValue(true);
    resetSessionEntirelyMock.mockRejectedValue(
      new StreamError(
        "Rejected",
        "APPLICATION_SESSION_REJECTED",
        "/login?expired=1",
      ),
    );
    const mayu = { dispose: vi.fn(), clearWriter: vi.fn() };
    const sleep = vi.fn(async () => {
      throw new Error("Recovery rejection must not retry");
    });
    await createConnection({
      runtime: {} as any,
      mayu: mayu as any,
      endpoint: "/session",
      sleep,
    }).run();
    expect(mayu.dispose).toHaveBeenCalledOnce();
    expect(replace).toHaveBeenCalledWith("/login?expired=1");
    expect(initInputStreamMock).toHaveBeenCalledTimes(1);
    expect(resetSessionEntirelyMock).toHaveBeenCalledTimes(1);
    expect(sleep).not.toHaveBeenCalled();
    expect(document.querySelector('[role="alert"]')).toBeNull();
  });

  it("routes TransferFailed into session recovery", async () => {
    initInputStreamMock.mockResolvedValueOnce(
      new ReadableStream({
        start(controller) {
          controller.enqueue(encode([["TransferFailed"]]));
          controller.close();
        },
      }),
    );
    initCallbackStreamMock.mockReturnValue({
      writable: new WritableStream(),
      failure: null,
    });
    shouldResetSessionMock.mockReturnValue(true);
    resetSessionEntirelyMock.mockRejectedValue(
      new Error("server still draining"),
    );
    const stop = new Error("stop test loop");
    const runtime = { applyBatch: vi.fn() };
    const connection = createConnection({
      runtime: runtime as any,
      mayu: { setWriter: vi.fn(), clearWriter: vi.fn() } as any,
      endpoint: "/.mayu/session/test",
      sleep: async () => {
        throw stop;
      },
    });
    await expect(connection.run()).rejects.toBe(stop);
    expect(runtime.applyBatch).not.toHaveBeenCalled();
    expect(shouldResetSessionMock).toHaveBeenCalledWith(
      expect.objectContaining({ code: "TRANSFER_FAILED" }),
    );
    expect(resetSessionEntirelyMock).toHaveBeenCalledTimes(1);
  });

  it("marks the connection disconnected after the command stream closes", async () => {
    const stop = new Error("stop test loop");
    initInputStreamMock.mockResolvedValueOnce(
      new ReadableStream({
        start(controller) {
          controller.close();
        },
      }),
    );
    initInputStreamMock.mockRejectedValueOnce(new Error("reconnect failed"));
    initCallbackStreamMock.mockReturnValue({
      writable: new WritableStream(),
      failure: null,
    });
    shouldResetSessionMock.mockReturnValue(false);

    const connection = createConnection({
      runtime: { applyBatch: vi.fn() } as any,
      mayu: { setWriter: vi.fn(), clearWriter: vi.fn() } as any,
      endpoint: "/.mayu/session/test",
      sleep: async () => {
        throw stop;
      },
    });

    await expect(connection.run()).rejects.toBe(stop);

    expect(
      updateConnectionStatusMock.mock.calls.map(([status]) => status),
    ).toEqual(["disconnected", "disconnected"]);
  });

  it("reports reconnect attempts and when the next one starts", async () => {
    const stop = new Error("stop test loop");
    vi.spyOn(Date, "now").mockReturnValue(10_000);
    initInputStreamMock.mockRejectedValue(new Error("stream down"));
    shouldResetSessionMock.mockReturnValue(false);
    const sleepMock = vi
      .fn()
      .mockResolvedValueOnce(undefined)
      .mockRejectedValueOnce(stop);

    const connection = createConnection({
      runtime: { applyBatch: vi.fn() } as any,
      mayu: { setWriter: vi.fn(), clearWriter: vi.fn() } as any,
      endpoint: "/.mayu/session/test",
      sleep: sleepMock,
    });

    await expect(connection.run()).rejects.toBe(stop);

    expect(
      updateReconnectStatusMock.mock.calls.map(([status]) => status),
    ).toEqual([
      { attempt: 1, retryAt: null },
      { attempt: 1, retryAt: 11_000 },
      { attempt: 2, retryAt: null },
      { attempt: 2, retryAt: 12_000 },
    ]);
  });

  it("keeps the transfer dialog open until the resumed stream sends a batch", async () => {
    const state = new Blob(["encrypted state"]);
    const stop = new Error("stop test loop");
    let resolveInput!: (stream: ReadableStream<Uint8Array>) => void;
    setTransferState(state);
    initInputStreamMock.mockReturnValueOnce(
      new Promise<ReadableStream<Uint8Array>>((resolve) => {
        resolveInput = resolve;
      }),
    );
    initCallbackStreamMock.mockReturnValue({
      writable: new WritableStream(),
      failure: null,
    });
    shouldResetSessionMock.mockReturnValue(false);

    const connection = createConnection({
      runtime: {
        applyBatch: async () => {
          throw stop;
        },
      } as any,
      mayu: { setWriter: vi.fn(), clearWriter: vi.fn() } as any,
      endpoint: "/.mayu/session/test",
      sleep: async () => {
        throw stop;
      },
    });

    const running = connection.run();
    await Promise.resolve();

    expect(updateConnectionStatusMock).toHaveBeenCalledWith("transferring");
    expect(updateConnectionStatusMock).not.toHaveBeenCalledWith("connected");

    resolveInput(
      new ReadableStream({
        start(controller) {
          controller.enqueue(encode([[]]));
          controller.close();
        },
      }),
    );

    await expect(running).rejects.toBe(stop);

    expect(
      updateConnectionStatusMock.mock.calls.map(([status]) => status),
    ).toEqual(["transferring", "connected", "disconnected"]);
  });

  it("does not report a disconnect while establishing the first stream", async () => {
    let resolveInput!: (stream: ReadableStream<Uint8Array>) => void;
    const input = new Promise<ReadableStream<Uint8Array>>((resolve) => {
      resolveInput = resolve;
    });
    const stop = new Error("stop test loop");

    initInputStreamMock.mockReturnValueOnce(input);
    initCallbackStreamMock.mockReturnValue({
      writable: new WritableStream(),
      failure: null,
    });

    const connection = createConnection({
      runtime: { applyBatch: vi.fn() } as any,
      mayu: { setWriter: vi.fn(), clearWriter: vi.fn() } as any,
      endpoint: "/.mayu/session/test",
      sleep: async () => {
        throw stop;
      },
    });

    const running = connection.run();
    await Promise.resolve();

    expect(updateConnectionStatusMock).not.toHaveBeenCalled();

    resolveInput(
      new ReadableStream({
        start(controller) {
          controller.close();
        },
      }),
    );

    await expect(running).rejects.toBe(stop);
  });

  it("retains transferred state when a draining server rejects reconnection", async () => {
    const state = new Blob(["encrypted state"]);
    setTransferState(state);
    initInputStreamMock.mockRejectedValue(new Error("Server is stopping"));
    shouldResetSessionMock.mockReturnValue(false);
    const stop = new Error("stop test loop");
    const connection = createConnection({
      runtime: { applyBatch: vi.fn() } as any,
      mayu: { setWriter: vi.fn(), clearWriter: vi.fn() } as any,
      endpoint: "/.mayu/session/test",
      sleep: async () => {
        throw stop;
      },
    });
    await expect(connection.run()).rejects.toBe(stop);
    expect(getTransferState()).toBe(state);
    expect(resetSessionEntirelyMock).not.toHaveBeenCalled();
  });

  it.each(["streaming", "fallback"])(
    "waits for the transferred state when a stopping server ends the %s callback transport",
    async (mode) => {
      const stopping = new StreamError("Server is stopping", "SERVER_STOPPING");
      const state = new Blob(["state"]);
      initInputStreamMock
        .mockResolvedValueOnce(
          new ReadableStream({
            async start(controller) {
              controller.enqueue(encode([["Pong", 1]]));
              // The state arrives well after the other request has ended.
              await new Promise((resolve) => setTimeout(resolve, 20));
              controller.enqueue(encode([["Transfer", "state"]], 2));
              controller.close();
            },
          }),
        )
        .mockRejectedValueOnce(new StreamError("stop"));
      initCallbackStreamMock.mockReturnValue({
        writable: new WritableStream({
          start(controller) {
            controller.error(
              mode === "fallback" ? stopping : new TypeError("upload ended"),
            );
          },
        }),
        failure: mode === "streaming" ? Promise.reject(stopping) : null,
      });
      const sleep = vi
        .fn()
        .mockResolvedValueOnce(undefined)
        .mockRejectedValue(new Error("stop loop"));
      const connection = createConnection({
        runtime: {
          applyBatch: (batch) => {
            if (batch[0][0] === "Transfer") connection.handlers.Transfer(state);
          },
        },
        mayu: { clearWriter: vi.fn(), setWriter: vi.fn() },
        endpoint: "/session",
        sleep,
      });

      await connection.run().catch(() => undefined);

      expect(initInputStreamMock.mock.calls[1][1]).toBe(state);
    },
  );

  it("starts counting failures again after a stream connects", async () => {
    const stop = new Error("stop test loop");
    const callbackError = new Error("callback stream failed");
    initInputStreamMock
      .mockRejectedValueOnce(new Error("stream down"))
      .mockRejectedValueOnce(new Error("stream down"))
      .mockResolvedValueOnce(
        new ReadableStream({
          start(controller) {
            controller.enqueue(encode([[]]));
          },
        }),
      );
    let failCallback!: (error: Error) => void;
    // Only the third, successful attempt gets as far as the callback stream.
    initCallbackStreamMock.mockReturnValueOnce({
      writable: new WritableStream(),
      failure: new Promise<never>((_resolve, reject) => {
        failCallback = reject;
      }),
    });
    shouldResetSessionMock.mockReturnValue(false);
    const runtime = {
      applyBatch: vi.fn(async () => failCallback(callbackError)),
    };
    const sleepMock = vi
      .fn()
      .mockResolvedValueOnce(undefined)
      .mockResolvedValueOnce(undefined)
      .mockRejectedValueOnce(stop);

    const connection = createConnection({
      runtime: runtime as any,
      mayu: { setWriter: vi.fn(), clearWriter: vi.fn() } as any,
      endpoint: "/.mayu/session/test",
      sleep: sleepMock,
    });

    await expect(connection.run()).rejects.toBe(stop);

    expect(runtime.applyBatch).toHaveBeenCalledOnce();
    expect(sleepMock.mock.calls.map(([delay]) => delay)).toEqual([
      1000, 2000, 1000,
    ]);
  });

  it("keeps counting attempts while the server keeps closing new streams", async () => {
    const stop = new Error("stop test loop");
    vi.spyOn(Date, "now").mockReturnValue(10_000);
    initInputStreamMock.mockImplementation(
      async () =>
        new ReadableStream({
          start(controller) {
            controller.enqueue(encode([[]]));
            controller.close();
          },
        }),
    );
    // A fresh stream per attempt: an aborted one would fail the next pipeline
    // and turn the clean close into an error.
    initCallbackStreamMock.mockImplementation(() => ({
      writable: new WritableStream(),
      failure: null,
    }));
    const sleepMock = vi
      .fn()
      .mockResolvedValueOnce(undefined)
      .mockRejectedValueOnce(stop);

    const connection = createConnection({
      runtime: { applyBatch: vi.fn() } as any,
      mayu: { setWriter: vi.fn(), clearWriter: vi.fn() } as any,
      endpoint: "/.mayu/session/test",
      sleep: sleepMock,
    });

    await expect(connection.run()).rejects.toBe(stop);

    expect(
      updateReconnectStatusMock.mock.calls
        .map(([status]) => status)
        .filter((status) => status?.retryAt),
    ).toEqual([
      { attempt: 1, retryAt: 11_000 },
      { attempt: 2, retryAt: 12_000 },
    ]);
  });

  it("keeps reporting a transfer while reconnect attempts fail", async () => {
    setTransferState(new Blob(["encrypted state"]));
    initInputStreamMock.mockRejectedValue(new Error("Server is stopping"));
    shouldResetSessionMock.mockReturnValue(false);
    const stop = new Error("stop test loop");
    const sleepMock = vi
      .fn()
      .mockResolvedValueOnce(undefined)
      .mockRejectedValueOnce(stop);
    const connection = createConnection({
      runtime: { applyBatch: vi.fn() } as any,
      mayu: { setWriter: vi.fn(), clearWriter: vi.fn() } as any,
      endpoint: "/.mayu/session/test",
      sleep: sleepMock,
    });

    await expect(connection.run()).rejects.toBe(stop);

    expect(
      updateConnectionStatusMock.mock.calls.map(([status]) => status),
    ).toEqual(["transferring", "transferring", "transferring", "transferring"]);
  });

  it("reconnects when the callback transport fails", async () => {
    const callbackError = new Error("callback stream failed");
    const stop = new Error("stop test loop");
    initInputStreamMock.mockResolvedValue(new ReadableStream({ start() {} }));
    initCallbackStreamMock.mockReturnValue({
      writable: new WritableStream(),
      failure: Promise.reject(callbackError),
    });
    shouldResetSessionMock.mockReturnValue(false);
    const sleepMock = vi.fn(async () => {
      throw stop;
    });

    const connection = createConnection({
      runtime: { applyBatch: vi.fn() } as any,
      mayu: { setWriter: vi.fn(), clearWriter: vi.fn() } as any,
      endpoint: "/.mayu/session/test",
      sleep: sleepMock,
    });

    await expect(connection.run()).rejects.toBe(stop);
    expect(shouldResetSessionMock).toHaveBeenCalledWith(callbackError);
    expect(sleepMock).toHaveBeenCalledWith(1000);
  });

  it("backs off after repeated clean stream endings", async () => {
    const stop = new Error("stop test loop");
    initInputStreamMock.mockResolvedValue(
      new ReadableStream({
        start(controller) {
          controller.close();
        },
      }),
    );
    initCallbackStreamMock.mockReturnValue({
      writable: new WritableStream(),
      failure: null,
    });
    const sleepMock = vi.fn(async () => {
      throw stop;
    });

    const connection = createConnection({
      runtime: { applyBatch: vi.fn() } as any,
      mayu: { setWriter: vi.fn(), clearWriter: vi.fn() } as any,
      endpoint: "/.mayu/session/test",
      sleep: sleepMock,
    });

    await expect(connection.run()).rejects.toBe(stop);
    expect(sleepMock).toHaveBeenCalledWith(1000);
    expect(initInputStreamMock).toHaveBeenCalledTimes(2);
  });

  function streamOf(...chunks: Uint8Array[]) {
    return new ReadableStream<Uint8Array>({
      start(controller) {
        for (const chunk of chunks) controller.enqueue(chunk);
        controller.close();
      },
    });
  }

  function connectionThatStopsAfter(sleeps: number, overrides = {}) {
    const stop = new Error("stop test loop");
    const sleepMock = vi.fn();
    for (let i = 1; i < sleeps; i++) sleepMock.mockResolvedValueOnce(undefined);
    sleepMock.mockRejectedValueOnce(stop);
    const runtime = { applyBatch: vi.fn(async () => undefined) };
    const connection = createConnection({
      runtime,
      mayu: { setWriter: vi.fn(), clearWriter: vi.fn() },
      endpoint: "/.mayu/session/test",
      sleep: sleepMock,
      ...overrides,
    });
    return { connection, stop, runtime };
  }

  it("names the last batch it applied when it reconnects", async () => {
    initInputStreamMock
      .mockResolvedValueOnce(streamOf(encode([], 1), encode([], 2)))
      .mockRejectedValue(new Error("stream down"));
    initCallbackStreamMock.mockReturnValue({
      writable: new WritableStream(),
      failure: null,
    });
    shouldResetSessionMock.mockReturnValue(false);
    const { connection, stop } = connectionThatStopsAfter(1);

    await expect(connection.run()).rejects.toBe(stop);

    expect(initInputStreamMock.mock.calls.map((call) => call[3])).toEqual([
      null,
      2,
    ]);
    expect(acknowledgeMock.mock.calls).toEqual([[1], [2]]);
  });

  it("does not count a batch that was not applied", async () => {
    initInputStreamMock
      .mockResolvedValueOnce(streamOf(encode([], 1), encode([], 2)))
      .mockRejectedValue(new Error("stream down"));
    initCallbackStreamMock.mockReturnValue({
      writable: new WritableStream(),
      failure: null,
    });
    shouldResetSessionMock.mockReturnValue(false);
    const failure = new Error("could not apply");
    const { connection, stop, runtime } = connectionThatStopsAfter(2);
    runtime.applyBatch
      .mockResolvedValueOnce(undefined)
      .mockRejectedValueOnce(failure);

    await expect(connection.run()).rejects.toBe(stop);

    expect(initInputStreamMock.mock.calls.map((call) => call[3])).toEqual([
      null,
      1,
    ]);
  });

  it("asks for the whole page after a batch it could not read", async () => {
    // 0xc1 is the one byte MessagePack never uses.
    const unreadable = new Uint8Array([0, 0, 0, 1, 0xc1]);
    initInputStreamMock
      .mockResolvedValueOnce(streamOf(encode([], 1), unreadable))
      .mockRejectedValue(new Error("stream down"));
    initCallbackStreamMock.mockReturnValue({
      writable: new WritableStream(),
      failure: null,
    });
    shouldResetSessionMock.mockReturnValue(false);
    const { connection, stop } = connectionThatStopsAfter(2);

    await expect(connection.run()).rejects.toBe(stop);

    expect(initInputStreamMock.mock.calls.map((call) => call[3])).toEqual([
      null,
      -1,
    ]);
    expect(acknowledgeMock.mock.calls).toEqual([[1]]);
  });

  it("asks for the whole page when a command failed and the request for it was lost", async () => {
    initInputStreamMock
      .mockResolvedValueOnce(streamOf(encode([], 1)))
      .mockResolvedValueOnce(streamOf(encode([], 2)))
      .mockRejectedValue(new Error("stream down"));
    initCallbackStreamMock.mockReturnValue({
      writable: new WritableStream(),
      failure: null,
    });
    shouldResetSessionMock.mockReturnValue(false);
    const { connection, stop, runtime } = connectionThatStopsAfter(2);
    // The dispatcher reports the failure and carries on, so the batch
    // still counts as applied.
    runtime.applyBatch
      .mockImplementationOnce(async () => {
        connection.lostTrack();
      })
      .mockImplementationOnce(async () => {
        connection.resynced();
      });

    await expect(connection.run()).rejects.toBe(stop);

    expect(initInputStreamMock.mock.calls.map((call) => call[3])).toEqual([
      null,
      -1,
      2,
    ]);
  });

  it("uses the request that was sent ahead for its first attempt only", async () => {
    initInputStreamMock.mockRejectedValue(new Error("stream down"));
    shouldResetSessionMock.mockReturnValue(false);
    const early = {};
    const { connection, stop } = connectionThatStopsAfter(2, { early });

    await expect(connection.run()).rejects.toBe(stop);

    expect(initInputStreamMock.mock.calls.map((call) => call[4])).toEqual([
      early,
      null,
    ]);
  });

  it("reloads the page when the server speaks another version", async () => {
    initInputStreamMock.mockRejectedValue(
      new StreamError("Protocol mismatch", "PROTOCOL_MISMATCH"),
    );
    shouldResetSessionMock.mockReturnValue(false);
    const reload = vi.fn();
    const { connection } = connectionThatStopsAfter(1, { reload });

    await connection.run();

    expect(reload).toHaveBeenCalledTimes(1);
    expect(initInputStreamMock).toHaveBeenCalledTimes(1);
  });

  it("finishes the batch it is applying before it reconnects, and applies no more", async () => {
    let failEvents = (_error: Error) => {};
    let finishApplying = () => {};
    initInputStreamMock
      .mockResolvedValueOnce(streamOf(encode([], 1), encode([], 2)))
      .mockRejectedValue(new Error("stream down"));
    initCallbackStreamMock.mockReturnValue({
      writable: new WritableStream(),
      failure: new Promise<never>((_resolve, reject) => {
        failEvents = reject;
      }),
    });
    shouldResetSessionMock.mockReturnValue(false);
    const { connection, stop, runtime } = connectionThatStopsAfter(2);
    runtime.applyBatch.mockImplementationOnce(async () => {
      failEvents(new Error("event stream failed"));
      await new Promise<void>((resolve) => {
        finishApplying = resolve;
      });
    });

    const running = connection.run();
    await vi.waitFor(() => expect(runtime.applyBatch).toHaveBeenCalled());
    await new Promise((resolve) => setTimeout(resolve, 10));
    // Still applying, so it has not tried to connect again.
    expect(initInputStreamMock).toHaveBeenCalledTimes(1);
    finishApplying();

    await expect(running).rejects.toBe(stop);

    expect(runtime.applyBatch).toHaveBeenCalledTimes(1);
    expect(initInputStreamMock.mock.calls.map((call) => call[3])).toEqual([
      null,
      1,
    ]);
  });

  it("names no batch when it resumes a transferred session", async () => {
    const state = new Blob(["encrypted state"]);
    initInputStreamMock
      .mockResolvedValueOnce(streamOf(encode([], 8)))
      .mockResolvedValueOnce(streamOf(encode([], 1)))
      .mockRejectedValue(new Error("stream down"));
    initCallbackStreamMock.mockReturnValue({
      writable: new WritableStream(),
      failure: null,
    });
    shouldResetSessionMock.mockReturnValue(false);
    const { connection, stop, runtime } = connectionThatStopsAfter(2);
    // The first batch hands the session over.
    runtime.applyBatch.mockImplementationOnce(async () => {
      void connection.handlers.Transfer(state);
    });

    await expect(connection.run()).rejects.toBe(stop);

    expect(
      initInputStreamMock.mock.calls.map((call) => [call[1], call[3]]),
    ).toEqual([
      [null, null],
      [state, null],
      [null, 1],
    ]);
    expect(acknowledgeMock.mock.calls).toEqual([[8], [null], [1]]);
  });

  it("names no batch for the session that replaces a lost one", async () => {
    const lost = Object.assign(new Error("gone"), {
      code: "SESSION_NOT_FOUND",
    });
    initInputStreamMock
      .mockResolvedValueOnce(streamOf(encode([], 5)))
      .mockRejectedValueOnce(lost)
      .mockRejectedValue(new Error("stream down"));
    initCallbackStreamMock.mockReturnValue({
      writable: new WritableStream(),
      failure: null,
    });
    shouldResetSessionMock.mockImplementation((error) => error === lost);
    resetSessionEntirelyMock.mockResolvedValue("/.mayu/session/new");
    const { connection, stop } = connectionThatStopsAfter(1);

    await expect(connection.run()).rejects.toBe(stop);

    expect(
      initInputStreamMock.mock.calls.map((call) => [call[0], call[3]]),
    ).toEqual([
      ["/.mayu/session/test", null],
      ["/.mayu/session/test", 5],
      ["/.mayu/session/new", null],
    ]);
  });
});
