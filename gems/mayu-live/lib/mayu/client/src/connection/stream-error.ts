// A failure of either stream. `code` is the server's machine-readable error
// code, when the server answered with one. `location` is the page the server
// sends the browser to instead, when it rejected the session.
export class StreamError extends Error {
  code: string | null;
  location: string | null;

  constructor(
    message: string,
    code: string | null = null,
    location: string | null = null,
  ) {
    super(message);
    this.name = "StreamError";
    this.code = code;
    this.location = location;
  }
}

function parseErrorResponse(payload: unknown): {
  message: string | null;
  code: string | null;
  location: string | null;
} {
  if (payload && typeof payload === "object") {
    const code =
      "code" in payload && typeof payload.code === "string"
        ? payload.code
        : null;
    const location =
      "location" in payload && typeof payload.location === "string"
        ? payload.location
        : null;

    if ("message" in payload && typeof payload.message === "string") {
      return { message: payload.message, code, location };
    }

    if (code) return { message: code, code, location };
  }

  if (typeof payload === "string") {
    return { message: payload, code: null, location: null };
  }

  return { message: null, code: null, location: null };
}

// The server answers a failed request with JSON: `{ code, message }`, and
// `location` when it rejected the session and names a page to go to.
export async function streamErrorFromResponse(
  res: Response,
  fallback: string,
): Promise<StreamError> {
  let payload: unknown = null;
  try {
    payload = await res.json();
  } catch (_error) {}
  const { message, code, location } = parseErrorResponse(payload);
  return new StreamError(message ?? fallback, code, location);
}

export function isAbortError(error: unknown): boolean {
  return error instanceof Error && error.name === "AbortError";
}
