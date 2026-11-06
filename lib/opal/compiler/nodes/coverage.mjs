// Emits the per-line counter hits injected by transforms/coverage.mjs (the
// `coverage` compiler option). $cov$ is the file's hit-count array, a scope
// temp of the file function (nodes/top.mjs), and the registry is
// opal/runtime/coverage.js.
import { Base } from "./base.mjs";

export class CoverageHitNode extends Base {
  static {
    this.handle("OpalCoverageHit");
  }

  compile() {
    this.push(this.fragment(`$cov$[${this.node.line}]++`));
  }
}
