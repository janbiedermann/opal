// Classes, modules and singleton classes. Port of the former Ruby
// lib/opal/nodes/module.rb, class.rb and singleton_class.rb.
import { ScopeNode } from "./scope.mjs";
import { MODULE, JS_FUNCTION } from "../closure.mjs";
import { bodyOf } from "../transforms/walk.mjs";

export class ModuleNode extends ScopeNode {
  static {
    this.handle("ModuleNode");
  }

  get scopeType() {
    return "module";
  }

  get body() {
    return bodyOf(this.node.body);
  }

  // The file-name temp and line for the runtime's constant-location
  // registry (CRuby's "previous definition of X was here" TypeError line)
  locArg() {
    return `, ${this.fileLocVar()}, ${this.compiler.lineOf(this.node)}`;
  }

  compile() {
    if (this.compiler.isRuntimeMode) {
      // Skip class/module generation
      this.line(this.stmt(this.body));
      return;
    }

    const [name, base, qualified] = this.nameAndBase();
    this.helper("module_def");
    const qualArg = qualified ? ", true" : "";

    if (!this.body) {
      // Empty body: runtime $module_def without a callback returns nil
      // (body/parent_nesting slots passed so loc keeps its position)
      this.unshift("$module_def(", base, `, '${name}', null, null${this.locArg()}${qualArg})`);
    } else {
      this.inScope(() => {
        this.name = name;
        this.inClosure(MODULE | JS_FUNCTION, () => this.compileBody());
      });

      const [awaitBegin, awaitEnd, async] = this.awaitParts();

      // Emit a direct runtime call with an inline body function. The
      // nesting slot is always passed (null when the body never reads
      // $nesting) so the loc argument keeps its position.
      this.unshift(`${awaitBegin}$module_def(`, base, `, '${name}', ${async}function(self${this.defineNesting ? ", $nesting" : ""}) {`);
      this.line(`}${this.defineNesting ? `, ${this.scope.getNesting()}` : ", null"}${this.locArg()}${qualArg})${awaitEnd}`);
    }

    if (this.compiler.isDce) this.markDce(name);
  }

  awaitParts() {
    if (!this.awaitEncountered) return ["", "", ""];
    this.parent.awaitEncountered = true;
    return ["(await ", ")", "async "];
  }

  // The constant is a ConstantReadNode (no base), or a ConstantPathNode
  // with a parent or without one (::Name). The third value tells whether
  // the name came through a qualified path - the runtime gates a
  // private_constant final segment only on that shape (a bare class name
  // never runs the privacy check, as CRuby's probe shows).
  nameAndBase() {
    const cpath = this.node.constant_path;
    const name = cpath.name;
    let base;
    if (cpath.type === "ConstantReadNode") {
      base = this.scope instanceof ModuleNode ? this.scope.getSelf() : `${this.scope.getNesting()}[0]`;
    } else if (!cpath.parent) {
      base = this.cbaseFragment(cpath);
    } else {
      base = this.expr(cpath.parent);
    }
    return [name, base, cpath.type !== "ConstantReadNode"];
  }

  compileBody() {
    const bodyCode = this.stmt(this.compiler.returns(this.body));
    this.emptyLine();

    // $nesting is now provided as a parameter to the body callback by
    // $klass_def/$module_def. Just setup relative access when needed.
    if (this.defineRelativeAccess) this.addTemp("$$ = Opal.$r($nesting)");

    this.line(this.toVars());
    this.line(bodyCode);
  }

  markDce(name) {
    this.unshift(this.dceDefBegin(name, { type: "const" }));
    this.push(this.dceDefEnd(name, { type: "const" }));
  }
}

export class ClassNode extends ModuleNode {
  static {
    this.handle("ClassNode");
  }

  get scopeType() {
    return "class";
  }

  compile() {
    const [name, base, qualified] = this.nameAndBase();
    this.helper("klass_def");
    const qualArg = qualified ? ", true" : "";

    if (!this.body) {
      // Empty body: rely on runtime $klass_def (no callback) to return nil
      this.unshift("$klass_def(", base, ", ", this.superCode(), `, '${name}', null, null${this.locArg()}${qualArg})`);
    } else {
      this.inScope(() => {
        this.name = name;
        this.inClosure(MODULE | JS_FUNCTION, () => this.compileBody());
      });

      const [awaitBegin, awaitEnd, async] = this.awaitParts();

      // Emit a direct runtime call with an inline body function; the
      // body/parent_nesting slots are always passed so loc keeps its
      // position (see the ModuleNode compile comment).
      this.unshift(`${awaitBegin}$klass_def(`, base, ", ", this.superCode(), `, '${name}', ${async}function(self${this.defineNesting ? ", $nesting" : ""}) {`);
      this.line(`}${this.defineNesting ? `, ${this.scope.getNesting()}` : ", null"}${this.locArg()}${qualArg})${awaitEnd}`);
    }

    // a bridged class can't be removed
    const sup = this.node.superclass;
    if (this.compiler.isDce) {
      if (sup && (sup.type === "XStringNode" || sup.type === "InterpolatedXStringNode")) {
        this.push(this.dceUse(name, { type: "*", force: true }));
      }
      this.markDce(name);
    }
  }

  superCode() {
    return this.node.superclass ? this.expr(this.node.superclass) : "null";
  }
}

// class << object
export class SingletonClassNode extends ScopeNode {
  static {
    this.handle("SingletonClassNode");
  }

  get scopeType() {
    return "sclass";
  }

  compile() {
    // CRuby opens the singleton body in a fresh public visibility scope and
    // restores the earlier toggles when the body ends: without the wrap, a
    // `private` seen inside `class << self` leaks into the defs that follow
    // it in the enclosing body (a later `def self.x` goes through the same
    // singleton table and would read the stale toggle).
    this.push(
      "(function ($k) { var vis_p = $k.$$private_toggle, vis_r = $k.$$protected_toggle, " +
        "vis_m = $k.$$module_function; $k.$$private_toggle = false; $k.$$protected_toggle = false; " +
        "$k.$$module_function = false; try { return "
    );
    this.push("(function(self, $parent_nesting) {");

    this.inScope(() => {
      const bodyStmt = this.stmt(this.compiler.returns(bodyOf(this.node.body)));

      if (this.defineNesting) this.addTemp("$nesting = [self].concat($parent_nesting)");
      if (this.defineRelativeAccess) this.addTemp("$$ = Opal.$r($nesting)");

      this.line(this.toVars());
      this.line(bodyStmt);
    });

    this.helper("get_singleton_class");
    this.line(
      "})($k, " +
        this.scope.getNesting() +
        "); } finally { $k.$$private_toggle = vis_p; $k.$$protected_toggle = vis_r; " +
        "$k.$$module_function = vis_m; } })($get_singleton_class(",
      this.recv(this.node.expression),
      "))"
    );
  }
}
