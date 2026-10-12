// Statement sequences. Port of BeginNode from lib/opal/nodes/definitions.rb.
//
// The parser gem used a bare node for single-statement bodies and
// s(:begin, ...) for multiple statements, parentheses and `#{...}`; in
// Prism these are StatementsNode, ParenthesesNode, EmbeddedStatementsNode
// and BeginNode (begin/end without rescue or ensure).
import { Base, statementsOf } from "./base.mjs";

// IfNode joins While/Until/OpalJsReturn: a bare or modifier `if` compiles to
// a JavaScript if statement, no comma operand; it reaches a value begin
// through `ensure` bodies, and under the `coverage` option when a hit turns
// a single-statement body into a list.
const COMPLEX_CHILDREN = new Set(["WhileNode", "UntilNode", "IfNode", "OpalJsReturn"]);

// A backtick JS block splices verbatim, so it has no expression form a
// begin's value paths could inline: several lines are several statements
// (this reads the source span, not xstringIsSingleLine - that answers true
// for a multiline block that contains a `return`, yet corelib/comparable's
// normalize splice still splices all of its statement lines), and one line
// can open a JavaScript *statement* (corelib/array's inspect guard:
// `if (pushed) inspect_stack.pop()`). Such a child takes the IIFE path that
// closes itself, and as the last child it also skips the `returns` wrap
// (returnedChildren). A single-line expression body (the common `foo.bar()`)
// stays a simple comma operand.
// (Backticks that mean a Ruby send - Kernel#` - stay expression children;
// see isSimpleChildren's javascript flag.)
const isSplicedJavascriptBlock = (node, compiler) => {
  if (node.type !== "XStringNode" && node.type !== "InterpolatedXStringNode") return false;
  if (compiler.lineAt(node.location.start) !== compiler.lineAt(node.location.end)) return true;
  const part = node.type === "XStringNode" ? node : node.parts[0];
  return part?.type === "XStringNode" && JS_STATEMENT_START.test(part.content ?? part.unescaped ?? "");
};

// JavaScript keywords that open a statement: spliced into an expression
// position (a comma chain, a `return` prefix) they are syntax errors. An
// expression body (even `x = 1`, or a leading `return` that
// compileSingleLine keeps/parenthesizes) is fine.
const JS_STATEMENT_START = /^\s*(?:(?:if|for|while|do|try|switch|const|let|class|function)\b|var(?!\s*[\w$]+\s*[=,;]))/;

export class BeginNode extends Base {
  static {
    this.handle("OpalBegin");
  }

  get children() {
    return this.node.body;
  }

  compile() {
    const children = this.children;
    if (children.length === 0) return this.push("nil");

    if (this.isStmt()) {
      this.compileChildren(children, this.level);
    } else if (this.isSimpleChildren()) {
      this.compileInlineChildren(children, this.level);
      if (children.length > 1) this.wrap("(", ")");
    } else if (children.length === 1) {
      this.compileInlineChildren(this.returnedChildren(), this.level);
    } else {
      this.inClosure(undefined, () => {
        this.compileChildren(this.returnedChildren(), this.level);
      });

      if (this.scope.parent && this.scope.parent.awaitEncountered) {
        this.wrap("(await (async function() {", "})())");
      } else {
        this.wrap("(function() {", "})()");
      }
    }
  }

  returnedChildren() {
    if (!this.returnedChildrenValue) {
      const children = this.children;
      if (children.length === 0) {
        this.returnedChildrenValue = [this.s("NilNode")];
      } else {
        // A spliced x-string tail gets no `returns` wrap: its JavaScript has
        // no expression form - a multiline one ignores `returning` and
        // splices as its statement lines, and compileSingleLine would
        // prepend `return` to a single-line statement body; both are
        // syntax errors as an operand. Such a begin closes itself through
        // the IIFE path (isSimpleChildren), and the block's own trailing
        // `return`, when it has one, still reaches the caller through it.
        const last = children[children.length - 1];
        const splicedTail = this.compiler.isBacktickJavascript !== false && isSplicedJavascriptBlock(last, this.compiler);
        if (splicedTail) {
          this.returnedChildrenValue = children;
        } else {
          let tail = this.compiler.returns(last);
          // A while/until tail of a multi-child value begin (the IIFE path)
          // closes over its own break values: compiled as an expression it
          // is `(function () { while ... }; return nil; })()`, and
          // returns() leaves it unchanged, so the begin must return it or
          // the break value dies with that closure. As the single child the
          // begin *is* the operand and the closure carries the value.
          if (children.length > 1 && (tail.type === "WhileNode" || tail.type === "UntilNode")) {
            tail = this.s("OpalJsReturn", { value: tail });
          }
          this.returnedChildrenValue = [...children.slice(0, -1), tail];
        }
      }
    }
    return this.returnedChildrenValue;
  }

  compileChildren(children, level) {
    for (const child of children) {
      this.line(this.process(child, level), this.fragment(";", { loc: false }));
    }
  }

  isSimpleChildren() {
    // A multi-line x-string is only a statement sequence when the backticks
    // mean JavaScript; as a Ruby send (`Kernel#`) it stays an expression.
    const javascript = this.compiler.isBacktickJavascript !== false;
    return !this.children.some((child) => COMPLEX_CHILDREN.has(child.type) ||
      (javascript && isSplicedJavascriptBlock(child, this.compiler)));
  }

  compileInlineChildren(children, level) {
    const processed = children.map((child) => this.process(child, level)).filter((f) => !isEmpty(f));
    processed.forEach((child, idx) => {
      if (idx !== 0) this.push(this.fragment(", ", { loc: false }));
      this.push(child);
    });
  }
}

// A StatementsNode with a single statement is that statement; with more it
// is a begin.
export class StatementsNode extends BeginNode {
  static {
    this.handle("StatementsNode");
  }

  compileToFragments() {
    if (this.node.body.length === 1) return this.process(this.node.body[0], this.level);
    return super.compileToFragments();
  }
}

// (a; b) and begin; a; b; end
export class ParenthesesNode extends BeginNode {
  static {
    this.handle("ParenthesesNode", "EmbeddedStatementsNode");
  }

  get children() {
    if (this.type === "EmbeddedStatementsNode") return statementsOf(this.node.statements);
    return statementsOf(this.node.body);
  }
}

// An empty array of fragments (e.g. a declaration that generates no code).
function isEmpty(fragments) {
  return Array.isArray(fragments) && fragments.length === 0;
}
