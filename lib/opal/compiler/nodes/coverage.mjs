// Emits the per-line counter hits injected by transforms/coverage.mjs (the
// `coverage` compiler option). $cov$ is the file's hit-count array, a scope
// temp of the file function (nodes/top.mjs), and the registry is
// opal/runtime/coverage.js.
//
// CRuby reports one line event per move to a new line - `x = 1; y = 2` is a
// single count, `while i < 2; i += 1; end` another - but the tracking is per
// frame: a method body, a block call and a class body count their first
// line again. $pl$ (nodes/scope.mjs) is this frame's last counted line, so
// the counter only moves when the line does.
import { Base } from "./base.mjs";

export class CoverageHitNode extends Base {
  static {
    this.handle("OpalCoverageHit");
  }

  compile() {
    const line = this.node.line;
    this.push(this.fragment(`$pl$ !== ${line} ? ($cov$[${line}]++, $pl$ = ${line}) : 0`));
  }
}
