// Multiple assignment: a, (b, *c), d.e = value. Port of
// lib/opal/nodes/masgn.rb on Prism's MultiWriteNode (lefts, rest, rights).
import { Base } from "./base.mjs";

const s = (origin, type, props) => ({ type, location: origin.location, ...props });

// The targets of a MultiWriteNode/MultiTargetNode in order; `a, = x`
// (ImplicitRestNode) adds no target.
export function masgnTargets(node) {
  const out = [...node.lefts];
  if (node.rest && node.rest.type === "SplatNode") out.push(node.rest);
  out.push(...node.rights);
  return out;
}

// The assignment of `value` to a multiple assignment target, or null for
// targets handled elsewhere (splats, nested targets).
export function assignmentTo(target, value) {
  switch (target.type) {
    case "LocalVariableTargetNode":
      return { ...target, type: target.internal ? "OpalLvasgn" : "LocalVariableWriteNode", value };
    case "InstanceVariableTargetNode":
      return { ...target, type: "InstanceVariableWriteNode", value };
    case "GlobalVariableTargetNode":
      return { ...target, type: "GlobalVariableWriteNode", value };
    case "ClassVariableTargetNode":
      return { ...target, type: "ClassVariableWriteNode", value };
    case "ConstantTargetNode":
      return { ...target, type: "ConstantWriteNode", value };
    case "ConstantPathTargetNode":
      return s(target, "ConstantPathWriteNode", { target: { ...target, type: "ConstantPathNode" }, value });
    case "CallTargetNode":
      return s(target, "CallNode", {
        receiver: target.receiver,
        name: target.name,
        arguments: s(target, "ArgumentsNode", { arguments: [value] }),
        block: null,
        flags: target.flags,
      });
    case "IndexTargetNode": {
      const args = target.arguments ? target.arguments.arguments : [];
      return s(target, "CallNode", {
        receiver: target.receiver,
        name: "[]=",
        arguments: s(target, "ArgumentsNode", { arguments: [...args, value] }),
        block: target.block,
        flags: target.flags,
      });
    }
    default:
      return null;
  }
}

// The CRuby evaluation order for a multiple assignment runs every target's
// receiver, index arguments and constant-path parent (left to right) before
// the right-hand side is evaluated. Cache each non-trivial one into a temp:
// hoistMasgnTargets rewrites the targets in place and fills `prelude` with
// {name, value} entries the caller must emit before the RHS.
const PURE_TARGET_EXPRS = new Set([
  "LocalVariableReadNode", "InstanceVariableReadNode", "GlobalVariableReadNode",
  "ClassVariableReadNode", "ConstantReadNode", "ConstantPathNode", "NilNode",
  "TrueNode", "FalseNode", "SelfNode",
]);

function hoistTargetExpr(expr, newTemp, prelude) {
  if (!expr || PURE_TARGET_EXPRS.has(expr.type)) return expr;
  const tmp = newTemp();
  prelude.push({ name: tmp, value: expr });
  return s(expr, "OpalJsTmp", { value: tmp });
}

export function hoistMasgnTargets(targets, newTemp, prelude) {
  for (const target of targets) {
    if (target.type === "MultiTargetNode") {
      hoistMasgnTargets(masgnTargets(target), newTemp, prelude);
    } else if (target.type === "CallTargetNode") {
      target.receiver = hoistTargetExpr(target.receiver, newTemp, prelude);
    } else if (target.type === "IndexTargetNode") {
      target.receiver = hoistTargetExpr(target.receiver, newTemp, prelude);
      if (target.arguments) {
        const args = target.arguments.arguments;
        for (let i = 0; i < args.length; i++) {
          const arg = args[i];
          // a splat caches its expression; the expansion stays at the
          // single write site (each target is written exactly once)
          if (arg.type === "SplatNode") arg.expression = hoistTargetExpr(arg.expression, newTemp, prelude);
          else args[i] = hoistTargetExpr(arg, newTemp, prelude);
        }
      }
    } else if (target.type === "ConstantPathTargetNode") {
      target.parent = hoistTargetExpr(target.parent, newTemp, prelude);
    }
  }
}

export class MassAssignNode extends Base {
  static {
    this.handle("MultiWriteNode");
  }

  compile() {
    const rhs = this.node.value;
    const targets = masgnTargets(this.node);

    // CRuby 4.0: `*a = *nil` converts nil to an empty array with no method
    // call at all (a nil RHS *without* the splat still goes to_ary)
    const splatNil = (node) => node.type === "SplatNode" && node.expression?.type === "NilNode";
    const nilSplatRhs = (rhs.type === "ArrayNode" && rhs.elements.length === 1 && splatNil(rhs.elements[0])) || splatNil(rhs);

    const prelude = [];
    hoistMasgnTargets(targets, () => this.scope.newTemp(), prelude);
    for (const { name, value } of prelude) this.push(`${name} = `, this.expr(value), ", ");

    this.withTemp((array) => {
      if (nilSplatRhs) {
        this.push(`${array} = []`);
        this.compileMasgn(targets, array, 0);
        this.push(`, ${array}`);
      } else if (rhs.type === "ArrayNode") {
        this.push(`${array} = `, this.expr(rhs));
        const rhsLen = rhs.elements.some((c) => c.type === "SplatNode") ? null : rhs.elements.length;
        this.compileMasgn(targets, array, rhsLen);
        this.push(`, ${array}`); // a mass assignment evaluates to the RHS
      } else {
        this.helper("to_ary");
        this.withTemp((retval) => {
          this.push(`${retval} = `, this.expr(rhs));
          this.push(`, ${array} = $to_ary(${retval})`);
          this.compileMasgn(targets, array);
          this.push(`, ${retval}`);
        });
      }
    });
  }

  // 'len' is how many rhs items are we sure we have
  compileMasgn(lhsItems, array, len = null) {
    const splatIndex = lhsItems.findIndex((child) => child.type === "SplatNode");
    const preSplat = splatIndex === -1 ? lhsItems : lhsItems.slice(0, splatIndex);
    const postSplat = splatIndex === -1 ? [] : lhsItems.slice(splatIndex);

    preSplat.forEach((child, idx) => this.compileAssignment(child, array, idx, len));

    if (postSplat.length > 0) {
      const splat = postSplat.shift();
      const part = splat.expression;

      if (postSplat.length === 0) {
        // trailing splat
        if (part) {
          this.helper("slice");
          this.push(", ");
          this.push(this.expr(assignmentTo(part, this.s("OpalJsTmp", { value: `$slice(${array}, ${preSplat.length})` }))));
        }
      } else {
        const tmp = this.scope.newTemp(); // end index for items consumed by splat
        this.push(`, ${tmp} = ${array}.length - ${postSplat.length}`);
        this.push(`, ${tmp} = (${tmp} < ${preSplat.length}) ? ${preSplat.length} : ${tmp}`);

        if (part) {
          this.helper("slice");
          this.push(", ");
          this.push(this.expr(assignmentTo(part, this.s("OpalJsTmp", { value: `$slice(${array}, ${preSplat.length}, ${tmp})` }))));
        }

        postSplat.forEach((child, idx) => {
          this.compileAssignment(child, array, idx === 0 ? tmp : `${tmp} + ${idx}`);
        });

        this.scope.queueTemp(tmp);
      }
    }
  }

  compileAssignment(child, array, idx, len = null) {
    const assign = len == null || idx >= len
      ? this.s("OpalJsTmp", { value: `(${array}[${idx}] == null ? nil : ${array}[${idx}])` })
      : this.s("OpalJsTmp", { value: `${array}[${idx}]` });

    if (child.type === "MultiTargetNode") {
      this.helper("to_ary");
      // nested destructuring
      const tmp = this.scope.newTemp();
      this.push(`, (${tmp} = $to_ary(${assign.value})`);
      this.compileMasgn(masgnTargets(child), tmp);
      this.push(")");
      this.scope.queueTemp(tmp);
      return;
    }

    const part = assignmentTo(child, assign);
    if (!part) throw new Error(`Bad child node in masgn LHS: ${child.type}`);

    this.push(", ");
    this.push(this.expr(part));
  }
}
