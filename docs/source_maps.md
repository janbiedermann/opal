# Source maps

Source maps are available on most environments we support.

## The `opal` CLI

`opal` appends the source map to the compiled code as a data URI by
default:

```
$ opal app.rb > app.js                    # with an embedded source map
$ opal --no-source-map app.rb             # without
$ opal -P app.js.map app.rb               # also writes the map to a file
```

When running code (`drill app.rb`, the default nodejs runner, or `-R chrome`
etc.), the source maps are used for the backtraces.

`echo 'puts 123' | opal --debug-source-map` prints a link to a source map
visualization of the compiled code.

## The builder

The builder (`lib/opal/compiler/builder/builder.mjs`) gives the code with
the embedded source map, or the map as an object:

```js
const builder = new Builder();
builder.build("application");
builder.compiledSource();                        // code + embedded source map
builder.compiledSource({ withSourceMap: false }); // just the code
builder.sourceMap.map();                         // the (index) source map
```

In [directory mode](directory_mode.md) each file gets its own `.map` file.

## The server runner

`opal -R server app.rb` (with `exe/drill`, the running CLI) serves the program
with its source map embedded.

## The compiler

`new Compiler(source, { file }).sourceMap` is the source map of a single
compiled file (`map()` gives the JSON object, `toDataUriComment()` the
comment to append).

## X-string mirror sources

By default the JavaScript inside an x-string (`` `...` `` or `%x{...}`)
maps back to the Ruby line it was written on, so the debugger's Ruby
view is faithful but the body has no coordinates of its own. The
compiler option `xstring_source_maps` (CLI `--xstring-source-maps`, on
both `opal` and `drill`) adds a **mirror source** per x-string: a map
source named `<file>.rb.x<N>.js` holding the body verbatim inside a
two-line `function opal_xstr_N() { … }` shell. Body fragments then map
to the mirror — line = 2 + body-line index, column = body-relative
column — while `#{}` interpolations keep mapping to the `.rb`. The
generated JavaScript is unchanged; mirrors are map sources only, and
in [directory mode](directory_mode.md) they are written beside the
copied Ruby sources (`opal/src/<file>.rb.x<N>.js`) so an editor can
open and debug them as real files. This is what makes x-string bodies
debuggable as JavaScript under js-debug — see `VSDEBUG.md` §5a(ii).

The option is off by default: mapped x-string frames would change Ruby
backtraces, and the runtime suite pins those.
