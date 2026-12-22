/**
 * A mirror under the control of a test, served by the test process and reached
 * from containers through `host.docker.internal`.
 */
import { createServer } from "node:http";
import type { IncomingMessage, ServerResponse } from "node:http";

/** A running fake mirror. */
export interface FakeMirror {
  /** Base URL as the containers see it. */
  readonly url: string;
  /** Paths requested so far. */
  readonly requests: readonly string[];
}

/** Answers one request of a fake mirror. */
export type Handler = (
  request: IncomingMessage,
  response: ServerResponse,
) => void;

/** Answers every request with "404 Not Found". */
export const notFound: Handler = (_request, response) => {
  response.writeHead(404).end();
};

/**
 * Turns clients that call themselves wget away with "403 Forbidden", as some
 * public mirrors do, and passes every other request on.
 */
export function refusingWget(handler: Handler): Handler {
  return (request, response) => {
    if (request.headers["user-agent"]?.startsWith("Wget") === true) {
      response.writeHead(403).end();

      return;
    }

    handler(request, response);
  };
}

/**
 * Answers like a repository that has every file asked for. The release files
 * carry only the date that `released` gives for their path and, with `expires`,
 * a `Valid-Until` field. A trace file of a Debian mirror holds that date alone.
 */
export function repository(
  released: (path: string) => Date,
  expires?: Date,
): Handler {
  return (request, response) => {
    const url = request.url ?? "";
    const date = released(url).toUTCString();
    const until =
      expires === undefined ? "" : `Valid-Until: ${expires.toUTCString()}\n`;
    const body = url.endsWith("/project/trace/master")
      ? `${date}\n`
      : `Date: ${date}\n${until}`;

    response.writeHead(200).end(request.method === "HEAD" ? "" : body);
  };
}

/** Time that the fake mirror takes to answer a latency check that is not quick. */
const SLOW_MILLISECONDS = 700;

/**
 * Passes the latency checks of the chosen hosts to the handler at once, and
 * those of all others later. Every other request is passed on at once. This
 * decides which mirrors are measured when there are more than mirrorctl takes.
 */
export function quickFor(hosts: RegExp, handler: Handler): Handler {
  return (request, response) => {
    // BusyBox wget cannot send HEAD, so it asks for the first byte.
    const check =
      request.method === "HEAD" || request.headers.range === "bytes=0-0";

    if (!check || hosts.test(request.url ?? "")) {
      handler(request, response);

      return;
    }

    setTimeout(() => {
      handler(request, response);
    }, SLOW_MILLISECONDS);
  };
}

/** Serves a handler while the body runs. */
export async function withFakeMirror(
  handler: Handler,
  body: (mirror: FakeMirror) => Promise<void>,
): Promise<void> {
  const requests: string[] = [];
  const server = createServer((request, response) => {
    requests.push(request.url ?? "");
    handler(request, response);
  });

  // Containers on Linux reach the host through its gateway address, so the
  // server cannot listen on the loopback interface only.
  await new Promise<void>((resolve) => server.listen(0, "0.0.0.0", resolve));
  const address = server.address();

  if (address === null || typeof address === "string") {
    throw new Error("The fake mirror has no port");
  }

  try {
    await body({
      url: `http://host.docker.internal:${String(address.port)}`,
      requests,
    });
  } finally {
    server.closeAllConnections();
    server.close();
  }
}
