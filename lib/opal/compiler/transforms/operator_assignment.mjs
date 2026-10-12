// Compound assignment: `lhs ||= rhs`, `lhs &&= rhs` and `lhs op= rhs` on
// every kind of target. Port of the former Ruby lib/opal/rewriters/
// logical_operator_assignment.rb and binary_operator_assignment.rb.
//
// Prism has a node type per target and operator (LocalVariableOrWriteNode,
// CallOperatorWriteNode, IndexAndWriteNode, ...); they are rewritten into
// plain reads, writes, calls and OrNode/AndNode (turned into conditionals
// by the returnable logic pass that runs afterwards).
import { mapChildren } from "./walk.mjs";

const s = (origin, type, props) => ({ type, location: origin.location, ...props });

// A separate copy of a subtree that appears twice in a rewrite (the Ruby
// rewriters process each occurrence, so each gets its own temps).
const copy = (node) => (node ? structuredClone(node) : node);

const call = (origin, receiver, name, args) => s(origin, "CallNode", {
  receiver,
  name,
  arguments: args.length > 0 ? s(origin, "ArgumentsNode", { arguments: args }) : null,
  block: null,
  flags: [],
});

// Target kinds: [kind, operator] for each Prism node type.
const KINDS = {};
for (const [prefix, kind] of [
  ["LocalVariable", "lvar"], ["InstanceVariable", "ivar"], ["GlobalVariable", "gvar"],
  ["ClassVariable", "cvar"], ["Constant", "const"], ["ConstantPath", "const_path"],
  ["Call", "send"], ["Index", "index"],
]) {
  KINDS[`${prefix}OrWriteNode`] = [kind, "or"];
  KINDS[`${prefix}AndWriteNode`] = [kind, "and"];
  KINDS[`${prefix}OperatorWriteNode`] = [kind, "op"];
}

// Two reads of these node types are indistinguishable (a variable or
// literal read), so they need no temp; calls, index reads and side-effect
// expressions must be cached and evaluated once.
const PURE_RECEIVER_TYPES = new Set([
  "LocalVariableReadNode", "InstanceVariableReadNode", "GlobalVariableReadNode",
  "ClassVariableReadNode", "ConstantReadNode", "NilNode", "TrueNode", "FalseNode",
  "SelfNode",
]);

// Read and write nodes for variables and constants. `newTemp`/`prelude`
// are used by the constant-path case: CRuby resolves the path's parent
// (`Mod` in Mod::C ||= v) once, so a non-trivial parent is cached.
function variableNodes(node, kind, newTemp, prelude) {
  switch (kind) {
    case "lvar":
      return [s(node, "LocalVariableReadNode", { name: node.name, depth: node.depth }), (value) => s(node, "LocalVariableWriteNode", { name: node.name, depth: node.depth, value })];
    case "ivar":
      return [s(node, "InstanceVariableReadNode", { name: node.name }), (value) => s(node, "InstanceVariableWriteNode", { name: node.name, value })];
    case "gvar":
      return [s(node, "GlobalVariableReadNode", { name: node.name }), (value) => s(node, "GlobalVariableWriteNode", { name: node.name, value })];
    case "cvar":
      return [s(node, "ClassVariableReadNode", { name: node.name }), (value) => s(node, "ClassVariableWriteNode", { name: node.name, value })];
    case "const":
      return [s(node, "ConstantReadNode", { name: node.name }), (value) => s(node, "ConstantWriteNode", { name: node.name, value })];
    case "const_path": {
      const target = node.target;
      if (target.type === "ConstantPathNode" && target.parent && !PURE_RECEIVER_TYPES.has(target.parent.type)) {
        const tmp = newTemp();
        prelude.push(s(node, "OpalLvasgn", { name: tmp, value: target.parent }));
        const mkPath = () => s(node, "ConstantPathNode", { parent: s(node, "OpalJsTmp", { value: tmp }), name: target.name });
        return [mkPath(), (value) => s(node, "ConstantPathWriteNode", { target: mkPath(), value })];
      }
      return [target, (value) => s(node, "ConstantPathWriteNode", { target: target, value })];
    }
  }
  return null;
}

const isSafeNavigation = (node) => !!(node.flags && node.flags.includes("safe_navigation"));

export function operatorAssignment(compiler, root) {
  let logicalCounter = 0;
  let binaryCounter = 0;

  // The reader/writer method names and arguments of a call/index target.
  function sendParts(node, kind) {
    if (kind === "index") {
      return { reader: "[]", writer: "[]=", args: node.arguments ? node.arguments.arguments : [] };
    }
    return { reader: node.read_name, writer: node.write_name, args: [] };
  }

  // Caches a complex receiver in a temp: MRI calls recvr in
  // `recvr.meth ||= rhs` only once.
  function cacheReceiver(node, recvr, newTemp) {
    if (recvr && !PURE_RECEIVER_TYPES.has(recvr.type)) {
      const tmp = newTemp();
      return [s(node, "OpalLvasgn", { name: tmp, value: recvr }), s(node, "OpalJsTmp", { value: tmp })];
    }
    return [null, recvr];
  }

  // The CRuby evaluation order for `recv.args op= rhs` is: receiver, then
  // the argument expressions, then the read, then rhs, then one write with
  // the SAME receiver and arguments. Variable reads and literals are pure
  // (two reads are indistinguishable), everything else - calls, index
  // reads, constant lookups - must be cached into a temp so it runs once;
  // a splatted argument is cached as an already-built array (its #to_a
  // runs once at build, the write re-splats the array itself).
  const PURE_ARG_TYPES = new Set([
    "LocalVariableReadNode", "InstanceVariableReadNode", "GlobalVariableReadNode",
    "ClassVariableReadNode", "NilNode", "TrueNode", "FalseNode", "StringNode",
    "IntegerNode", "FloatNode", "SymbolNode", "RegularExpressionsNode",
    "RegularExpressionNode", "SelfNode",
  ]);

  function cacheArgs(node, args, newTemp) {
    const prelude = [];
    const out = args.map((arg) => {
      // keyword-hash and forwarding arguments carry call-site flags the
      // temp would strip; leave them (their inner expressions re-evaluate,
      // as they did before this pass existed)
      if (arg.type === "KeywordHashNode" || arg.type === "ForwardingArgumentsNode") return arg;
      const splat = arg.type === "SplatNode";
      const inner = splat ? arg.expression : arg;
      // a splat ALWAYS caches: the to_a/to_ary conversion is part of the
      // single evaluation even when the expression itself is a pure read
      if (!splat && PURE_ARG_TYPES.has(inner.type)) return arg;
      const tmp = newTemp();
      // a splat's expansion belongs to the single evaluation: build the
      // Array once and re-splat the temp on both call sites
      prelude.push(s(node, "OpalLvasgn", { name: tmp, value: splat ? s(node, "ArrayNode", { elements: [copy(arg)], flags: [] }) : copy(inner) }));
      return splat ? s(node, "SplatNode", { expression: s(node, "OpalJsTmp", { value: tmp }) }) : s(node, "OpalJsTmp", { value: tmp });
    });
    return [prelude, out];
  }

  // lhs ||= rhs / lhs &&= rhs
  function logical(node, kind, op) {
    const rhs = node.value;
    const rootType = op === "or" ? "OrNode" : "AndNode";
    const newTemp = () => `$logical_op_recvr_tmp_${++logicalCounter}`;

    if (kind === "send" || kind === "index") {
      if (isSafeNavigation(node)) {
        // recvr&.meth ||= rhs -> $tmp = recvr; $tmp.nil? ? nil : ($tmp.meth ||= rhs)
        const tmp = newTemp();
        const cache = s(node, "OpalLvasgn", { name: tmp, value: node.receiver });
        const recvr = s(node, "OpalJsTmp", { value: tmp });
        const isNil = call(node, recvr, "nil?", []);
        const plain = logical({ ...node, receiver: recvr, flags: [] }, kind, op);
        return s(node, "OpalBegin", { body: [cache, s(node, "OpalIf", { test: isNil, trueBody: s(node, "NilNode", {}), falseBody: plain })] });
      }

      const { reader, writer, args } = sendParts(node, kind);
      const [cache, recvr] = cacheReceiver(node, node.receiver, newTemp);
      const [argPrelude, argNodes] = cacheArgs(node, args, newTemp);
      const callReader = call(node, recvr, reader, argNodes);
      const callWriter = call(node, copy(recvr), writer, [...argNodes.map(copy), rhs]);
      const getOrSet = s(node, rootType, { left: callReader, right: callWriter });
      const prelude = cache ? [cache, ...argPrelude] : argPrelude;
      return prelude.length ? s(node, "OpalBegin", { body: [...prelude, getOrSet] }) : getOrSet;
    }

    // MRI assigns only once the short circuit reaches the right-hand side, so
    // the write belongs inside the Or/And node, as it already is for the
    // call/index targets above: `LHS || (LHS = rhs)`. Wrapping the whole
    // short circuit in the write (`LHS = (LHS || rhs)`) would assign in both
    // branches and raise on a frozen object that already holds a value.
    const prelude = [];
    const [getNode, setNode] = variableNodes(node, kind, newTemp, prelude);
    let condition = s(node, rootType, { left: getNode, right: setNode(rhs) });

    if ((kind === "const" || kind === "const_path" || kind === "cvar") && op === "or") {
      // defined?(LHS) ? (LHS || (LHS = rhs)) : (LHS = rhs)
      const defined = s(node, "DefinedNode", { value: getNode });
      condition = s(node, "OpalIf", { test: defined, trueBody: s(node, "OpalBegin", { body: [condition] }), falseBody: setNode(copy(rhs)) });
    }
    return prelude.length ? s(node, "OpalBegin", { body: [...prelude, condition] }) : condition;
  }

  // lhs op= rhs
  function binary(node, kind) {
    const rhs = node.value;
    const operation = node.binary_operator;
    const newTemp = () => `$binary_op_recvr_tmp_${++binaryCounter}`;

    if (kind === "send" || kind === "index") {
      if (isSafeNavigation(node)) {
        const tmp = newTemp();
        const cache = s(node, "OpalLvasgn", { name: tmp, value: node.receiver });
        const recvr = s(node, "OpalJsTmp", { value: tmp });
        const isNil = call(node, recvr, "nil?", []);
        const plain = binary({ ...node, receiver: recvr, flags: [] }, kind);
        return s(node, "OpalBegin", { body: [cache, s(node, "OpalIf", { test: isNil, trueBody: s(node, "NilNode", {}), falseBody: plain })] });
      }

      const { reader, writer, args } = sendParts(node, kind);
      const [cache, recvr] = cacheReceiver(node, node.receiver, newTemp);
      const [argPrelude, argNodes] = cacheArgs(node, args, newTemp);
      const callReader = call(node, recvr, reader, argNodes);
      const callOp = call(node, callReader, operation, [rhs]);
      const callWriter = call(node, copy(recvr), writer, [...argNodes.map(copy), callOp]);
      const prelude = cache ? [cache, ...argPrelude] : argPrelude;
      return prelude.length ? s(node, "OpalBegin", { body: [...prelude, callWriter] }) : callWriter;
    }

    const prelude = [];
    const [getNode, setNode] = variableNodes(node, kind, newTemp, prelude);
    const opAssign = setNode(call(node, getNode, operation, [rhs]));
    return prelude.length ? s(node, "OpalBegin", { body: [...prelude, opAssign] }) : opAssign;
  }

  // The logical pass runs over the whole tree before the binary one, as the
  // two rewriters did.
  function makePass(handles, rewrite) {
    function process(node) {
      // defined?(a ||= 1) is a static "assignment"
      if (node.type === "DefinedNode" && KINDS[node.value?.type] && handles(KINDS[node.value.type][1])) {
        return s(node, "OpalStr", { value: "assignment" });
      }
      const kind = KINDS[node.type];
      if (kind && handles(kind[1])) return process(rewrite(node, kind[0], kind[1]));
      return mapChildren(node, process);
    }
    return process;
  }

  root = makePass((op) => op === "or" || op === "and", logical)(root);
  root = makePass((op) => op === "op", (node, kind) => binary(node, kind))(root);
  return root;
}
