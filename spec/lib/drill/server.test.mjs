// The server runner's page/asset app (lib/opal/drill/runners/server.mjs,
// the port of the former Ruby simple_server.rb and the server runner's
// spec): what it serves, and how a builder (instance or factory) feeds it.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { join } from "node:path";
import { SimpleServer } from "../../../lib/opal/drill/runners/server.mjs";
import { Builder } from "../../../lib/opal/compiler/builder/builder.mjs";
import { OPAL_ROOT } from "../../../lib/opal/compiler/paths.mjs";
import { VERSION } from "../../../lib/opal/compiler/version.mjs";

const FIXTURES = join(OPAL_ROOT, "spec", "lib", "fixtures");
const VERSION_MAJOR_MINOR = VERSION.split(".").slice(0, 2).join(".");

describe("SimpleServer", () => {
  for (const [directory, esm] of [[false, false], [true, true]]) {
    describe(directory ? "in directory, ESM mode" : "in non-directory, non-ESM mode", () => {
      const ext = esm ? "mjs" : "js";
      const sub = (name) => (directory ? `/opal/${VERSION_MAJOR_MINOR}/${name}.mjs` : "");
      const builderFor = (setup) => () => {
        const builder = new Builder({ compilerOptions: { directory, esm } });
        setup(builder);
        return builder;
      };
      const server = (opts = {}) => new SimpleServer({ main: "console", builder: builderFor((b) => b.build("console")), ...opts });

      test("serves opal assets", () => {
        const [status, , body] = server().call(`/assets/console.${ext}${sub("console")}`);
        assert.equal(status, 200);
        assert.ok(body.includes('self["native"].trace()'));
      });

      test("serves the index for all non opal paths", () => {
        for (const path of ["/", "/foo", "/foo/bar/baz"]) {
          const [, headers, body] = server().call(path);
          assert.ok(body.includes("<html>"));
          assert.ok(body.includes(`src="/assets/console.${ext}${directory ? "/index.mjs" : ""}"`));
          assert.equal(body.includes('type="module"'), esm);
          assert.equal(headers["content-type"], "text/html");
        }
      });

      test("serves the source map", () => {
        const app = server();
        const [, , body] = app.call(`/assets/console.${ext}${sub("console")}`);
        if (directory) {
          assert.ok(body.includes("\n//# sourceMappingURL=./console.map"));
          const [, , map] = app.call(`/assets/console.mjs/opal/${VERSION_MAJOR_MINOR}/console.map`);
          assert.ok(map.includes("../../opal/src"));
          assert.ok(map.includes("console.rb"));
        } else {
          assert.ok(body.includes("\n//# sourceMappingURL=data:application/json;base64,"));
        }
      });

      test("takes a prefix option", () => {
        for (const prefix of ["foo", "/foo"]) {
          const [, , body] = server({ prefix }).call(`/foo/console.${ext}${sub("console")}`);
          assert.ok(body.includes('self["native"].trace()'));
        }
      });

      test("supports a custom builder (instance or function)", () => {
        const setup = (b) => { b.build("console"); b.buildStr("1312312313", "(test)"); };
        const instance = new Builder({ compilerOptions: { directory, esm } });
        setup(instance);
        for (const builder of [instance, builderFor(setup)]) {
          const app = new SimpleServer({ main: "console", builder });
          assert.ok(app.call(`/assets/console.${ext}${sub("console")}`)[2].includes('self["native"].trace()'));
          assert.ok(app.call(`/assets/console.${ext}${sub("(test)")}`)[2].includes("1312312313"));
        }
      });
    });
  }

  test("builds the requested path by default", () => {
    const app = new SimpleServer({ main: "opal_file" });
    app.appendPath(FIXTURES);
    assert.ok(app.call("/assets/opal_file.js")[2].includes('.$puts("hi from opal!")'));
  });
});
