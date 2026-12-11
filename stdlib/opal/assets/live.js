// The browser client of the Opal::Assets dev live channel: it opens a
// WebSocket to the middleware's /__opal_live__ path and reloads the
// page when the server says a compiled source changed. The middleware
// serves this file at /__opal_live__/client.js in development mode;
// include it in the page next to the app bundle. It is plain (ES5)
// JavaScript on purpose: it runs before any application code.
(function () {
  "use strict";

  var url = (location.protocol === "https:" ? "wss://" : "ws://") + location.host + "/__opal_live__";

  function connect() {
    var ws = new WebSocket(url);
    ws.onmessage = function (event) {
      // the server broadcasts {"type":"reload"} when a stamped source moved
      if (String(event.data).indexOf("reload") >= 0) { location.reload(); }
    };
    ws.onclose = function () { setTimeout(connect, 2000); };
    ws.onerror = function () {};
  }

  connect();
})();
