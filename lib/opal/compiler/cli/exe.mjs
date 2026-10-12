// The entry of the packaged compile CLI: the same opalMain() the `exe/opal`
// launcher calls, as the entry of the one-file bundle tasks/opal_bundle.mjs
// links (exe/opal-bundle). A bundle has no tree beside it, so Opal's load
// paths come from the sources the bundle embeds (lib/opal/compiler/paths.mjs
// unpacks them) and its file cache is keyed by the OPAL_COMPILER_KEY stamp -
// both stamped by the task, not by this module.
import { opalMain } from "./cli.mjs";

Promise.resolve(opalMain(process.argv.slice(2))).then((status) => { process.exitCode = status; });
