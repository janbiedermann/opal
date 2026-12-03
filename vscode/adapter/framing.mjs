// DAP message framing over a byte stream (VSDEBUG.md §11 M-B.0): the
// Content-Length protocol, exactly like the LSP transport. Kept separate
// (and sink-injected) so the pinned unit tests never touch real stdio.
export function encodeMessage(msg, sink) {
  const body = JSON.stringify(msg);
  sink(`Content-Length: ${Buffer.byteLength(body)}\r\n\r\n${body}`);
}

// Returns a feed(chunk) function: buffered input, JSON messages out.
export function makeReader(onMessage) {
  let buf = Buffer.alloc(0);
  return (chunk) => {
    buf = Buffer.concat([buf, typeof chunk === "string" ? Buffer.from(chunk) : chunk]);
    for (;;) {
      const sep = buf.indexOf("\r\n\r\n");
      if (sep < 0) return;
      const match = /Content-Length: (\d+)/.exec(buf.subarray(0, sep).toString());
      if (!match) throw new Error("DAP frame without Content-Length");
      const len = Number(match[1]);
      if (buf.length < sep + 4 + len) return;
      onMessage(JSON.parse(buf.subarray(sep + 4, sep + 4 + len).toString()));
      buf = buf.subarray(sep + 4 + len);
    }
  };
}
