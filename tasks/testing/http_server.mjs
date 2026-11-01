// The HTTP server the open-uri tests and the net/http client tests talk to
// (port 4567). It is plain node:http tooling that feeds test processes on
// other machines (the browser runners), so it stays outside the Ruby
// Net::HTTP::Server; CORS makes it reachable from the browser runners too.
import { createServer } from "node:http";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { ROOT } from "./common.mjs";

// Expose-Headers: browsers hide every non-safelisted response header from
// fetch unless it is exposed; node's fetch does not care.
const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Expose-Headers": "*",
};

function routes() {
  const cat = readFileSync(join(ROOT, "test", "opal", "cat.png"));
  return {
    "/": [200, { "Content-Type": "text/html;charset=utf-8" }, "Ready!"],
    "/plain_text": [200, { "Content-Type": "text/plain" }, "plain text"],
    "/no_header": [200, { "Content-Type": "" }, "no header"],
    "/html": [200, { "Content-Type": "text/html; charset=utf-8" }, "<body>"],
    "/png": [200, { "Content-Type": "image/png" }, cat],
    "/404": [404, {}, ""],
    "/500": [500, {}, ""],
    "/last_modified": [200, { "Content-Type": "text/plain", "Last-Modified": "Wed, 21 Oct 2015 07:28:00 GMT" }, "Look Ma, I have a Last-Modified header"],
    "/204": [204, {}, null],
    // every byte value, starting with a NUL: a body decoded with a leading
    // NUL stripper, or through TextDecoder("latin1") (windows-1252), trips
    // on this
    "/bytes": [200, { "Content-Type": "application/octet-stream" },
      Buffer.from([...Array(256).keys()])],
    // 302 for the redirect cases: Ruby follows it for redirects: "manual",
    // the fetch redirect option follows it for :follow
    "/redirect": [302, { "Location": "/plain_text" }, "moved"],
  };
}

// Starts the server; resolves to it once it listens.
export function startHttpServer(port = 4567) {
  const table = routes();
  const server = createServer((req, res) => {
    const path = new URL(req.url, "http://localhost").pathname;
    if (req.method === "OPTIONS") {
      // the CORS preflight a browser sends before the POST and the
      // custom-header requests
      res.writeHead(204, {
        ...CORS,
        "Access-Control-Allow-Methods": "GET, HEAD, POST, OPTIONS",
        "Access-Control-Allow-Headers": req.headers["access-control-request-headers"] || "*",
        "Access-Control-Max-Age": "600",
      });
      res.end();
      return;
    }
    if (path === "/slow") {
      setTimeout(() => {
        res.writeHead(200, { "Content-Type": "text/plain", ...CORS });
        res.end("slow");
      }, 500);
      return;
    }
    if (path === "/multi") {
      res.setHeader("x-multi", ["first", "second"]);
      res.writeHead(200, { "Content-Type": "text/plain", ...CORS });
      res.end("multi");
      return;
    }
    if (path === "/echo_raw") {
      const chunks = [];
      req.on("data", (chunk) => chunks.push(chunk));
      req.on("end", () => {
        res.writeHead(200, { "Content-Type": "application/octet-stream", ...CORS });
        res.end(Buffer.concat(chunks));
      });
      return;
    }
    if (path === "/echo_headers") {
      res.writeHead(200, { "Content-Type": "application/json", ...CORS });
      res.end(JSON.stringify(req.headers));
      return;
    }
    const [status, headers, body] = (req.method === "GET" || req.method === "HEAD") && table[path] ? table[path] : [404, {}, ""];
    const all = { ...headers, ...CORS };
    if (all["Content-Type"] === "") delete all["Content-Type"];
    res.writeHead(status, all);
    res.end(body);
  });
  return new Promise((resolve, reject) => {
    server.on("error", reject);
    server.listen(port, "localhost", () => resolve(server));
  });
}

// Runs fn while the server runs.
export async function withHttpServer(fn) {
  const server = await startHttpServer();
  try {
    return await fn();
  } finally {
    await new Promise((r) => server.close(r));
  }
}
