(function(Opal) {
  "use strict";
  // Platform support
  // ----------------

  // Sets the Opal.platform object with the following keys:
  //   is_browser: set to true if the platform is a browser
  //   name:       string, name of the platform if detected or "unknown"
  //   tty:        set to true if platform supports tty, default false
  // Then additional keys for APIs are added to Opal.platform object in platform.js.
  var $platform = { is_browser: false, name: "unknown" };
  Opal.platform = $platform;

  // These are always the same across all platforms
  $platform.clock_realtime = function() { return Date.now(); };
  $platform.clock_monotonic = (typeof(Opal.global.performance) === "object") ? ()=>performance.now() : null;

  //
  // Identify platform
  //

  // All browsers and browser based app platforms
  if (typeof(document) === "object" && typeof navigator === "object" && typeof navigator.userAgent === "string") {
    var nav_ua = navigator.userAgent;
    if (nav_ua.indexOf("Firefox") >= 0) { $platform.name = "firefox"; }
    else if (nav_ua.indexOf("Chrome") >= 0) { $platform.name = "chrome" }
    else if (nav_ua.indexOf("Safari") >= 0) { $platform.name = "safari" }
    Opal.platform.is_browser = true;
  }

  // node and graalnodejs
  else if (typeof(process) === "object" && process.versions?.node) { $platform.name = "node" }

  // Bun passes for node above (process.versions.node) and drives it; tag
  // the engine so code and specs can branch on its quirks (the global
  // self alias, the install-cache npm resolution). The version string,
  // so it is falsy everywhere else.
  if (typeof(Opal.global.Bun) === "object" && Opal.global.Bun.version) { $platform.bun = Opal.global.Bun.version; }

  //
  // Handle unsupported features
  //
  $platform.not_implemented = (msg)=>Opal.Kernel.$raise(Opal.NotImplementedError, msg || Opal.nil);

  //
  // TextDecoder
  //

  // Shim if TextDecoder is missing; QuickJS, mini_racer, etc.
  const text_decoder_labels_ascii = ["ansi_x3.4-1968", "ascii", "cp1252", "cp819", "csisolatin1", "ibm819",
                                     "iso-8859-1", "iso-ir-100", "iso8859-1", "iso88591", "iso_8859-1",
                                     "iso_8859-1:1987", "l1", "latin1", "us-ascii", "windows-1252", "x-cp1252"];
  const text_decoder_labels_utf8 = ["unicode-1-1-utf-8", "utf-8", "utf8"];
  Opal.generic_text_decoder = class {
    constructor(label, options) {
      if (text_decoder_labels_utf8.includes(label)) this.utf8 = true;
      else if (text_decoder_labels_ascii.includes(label)) this.ascii = true;
      if (options) this.fatal = options.fatal;
    }
    decode(buffer) {
      let result = '';
      if (buffer instanceof ArrayBuffer) {
        if (this.ascii || this.utf8) buffer = new Uint8Array(buffer);
        else buffer = new Uint16Array(buffer);
      } else if (buffer instanceof DataView) {
        if (this.ascii || this.utf8) buffer = new Uint8Array(buffer.buffer, buffer.byteOffset, buffer.byteLength);
        else buffer = new Uint16Array(buffer.buffer, buffer.byteOffset, Math.floor(buffer.byteLength/2));
      }
      if (this.utf8) {
        let bytes_needed = 0, code_point = 0;
        buffer.forEach((v)=>{
          if (bytes_needed > 0) {
            if (0x80 <= v && v <= 0xBF) {
              code_point = (code_point << 6) | (v & 0x3F);
              bytes_needed--;
            } else {
              if (this.fatal) throw new TypeError('invalid encoding');
              bytes_needed = 0;
              result += '�';
            }
          } else {
            if (v <= 0x7F) {
              bytes_needed = 0;
              code_point = v & 0xFF;
            } else if (v <= 0xDF) {
              bytes_needed = 1;
              code_point = v & 0x1F;
            } else if (v <= 0xEF) {
              bytes_needed = 2;
              code_point = v & 0x0F;
            } else if (v <= 0xF4) {
              bytes_needed = 3;
              code_point = v & 0x07;
            } else {
              if (this.fatal) throw new TypeError('invalid encoding');
              code_point = 0xFFFD;
            }
          }
          if (bytes_needed > 0) return;
          result += String.fromCodePoint(code_point);
        });
      } else {
        buffer.forEach((v)=>{
          if (this.ascii && v > 0xFF) {
            if (this.fatal) throw new TypeError('invalid encoding');
            result += '?';
          } else if (v > 0xFFFF) {
            if (this.fatal) throw new TypeError('invalid encoding');
            result += '�';
          } else result += String.fromCodePoint(v);
        });
      }
      return result;
    }
  }
  if (Opal.global.TextDecoder === undefined) Opal.global.TextDecoder = Opal.generic_text_decoder;

  //
  // Sleep
  //
  // For modern platforms:
  $platform.sleep_atomics = (seconds)=>{
    // fractional ms are fine (V8 resolves to microseconds), so no rounding:
    // a 0.0001 s sleep must actually sleep, not round down to 0
    return Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, seconds * 1000);
  }
  // For older platforms, or when SharedArrayBuffer has been disabled:
  $platform.sleep_while = (seconds)=>{
    let get_time = Opal.global.performance ? ()=>performance.now() : ()=>new Date(),
        t = get_time();
    while (get_time() - t <= seconds * 1000);
  }

  //
  // HTTP client
  //
  // One seam for the HTTP client (stdlib/net/http.rb), provided wherever
  // fetch and AbortController exist - Node.js (undici) and every browser -
  // rather than written per driver. Like crypto_get_random_values it is not
  // defaulted in unknown.js: a platform without it has no seam, and the
  // Ruby side asks function presence (Net::HTTP::Client.available?).
  //
  // request: {url, method, headers: {}, body: string|ArrayBufferView|undefined,
  //           timeout: ms, redirect: "manual"|"follow"}
  // resolves {status, statusText, headers: [[name, value], ...], body: ArrayBuffer}
  // rejects  the fetch error (undici keeps the real failure in .cause), or,
  //          for a timed-out fetch, an error marked httpTimedOut. The body
  //          stays an ArrayBuffer: the Ruby side labels the bytes BINARY
  //          through IO::Buffer, one character per byte.

  if (typeof(Opal.global.fetch) === "function" && typeof(Opal.global.AbortController) === "function") {
    $platform.http_request = async (request) => {
      const {url, method = "GET", headers, body, redirect = "manual"} = request;
      const timeout = typeof(request.timeout) === "number" ? request.timeout : 30_000;
      const controller = new AbortController();
      let timedOut = false;
      const timer = setTimeout(()=>{
        timedOut = true;
        controller.abort(new Error("timed out"));
      }, timeout);
      // node: the timer must not hold the event loop open past the fetch
      if (typeof(timer.unref) === "function") timer.unref();
      try {
        const response = await fetch(String(url), {method, headers, body, redirect, signal: controller.signal});
        return {
          status: response.status,
          statusText: response.statusText,
          headers: [...response.headers.entries()],
          body: await response.arrayBuffer(),
        };
      } catch (error) {
        // engines that reject with their own AbortError instead of the
        // reason handed to abort() still get the timeout marked
        if (timedOut && error) error.httpTimedOut = true;
        throw error;
      } finally {
        clearTimeout(timer);
      }
    }
  }

  //
  // Console
  //

  // Some platforms are missing console.warn, console.info or console.error; QuickJS, etc.
  if (console.error === undefined) console.error = console.log;
  if (console.info === undefined) console.info = console.log;
  if (console.warn === undefined) console.warn = console.log;

  //
  // OPAL_PLATFORM
  //

  Opal.const_set(Opal.Object, "OPAL_PLATFORM", $platform.name);

  return Opal;
})(Opal);
