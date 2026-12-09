"""Mutators that keep a program close to valid but break one rule of the language.

The generic mutators of `fuzz_valid.py` and `fuzz_syntax.py` mostly change literals or tokens. These target what the
checker has to know: modes, moves, mutability, `match` arms, functions of the built-in types and names reserved for them.
Each takes `(source, rng)` and returns the new source (the same one when nothing applies).
"""

import re

BUILTIN_TYPES = ["Int", "Float", "Bool", "Char", "String", "Text", "List<Int>", "List<String>", "Int8", "UInt8", "UInt64",
                 "Float32", "Map<Int, Int>", "Map<Float, Int>", "Option<Int>", "Box<Int>", "Slice<Int>", "Unit"]
FUNCTIONS = ["new", "from", "len", "push", "get", "from_int", "is_valid", "concat", "with_capacity", "max", "parse"]
METHODS = ["len", "size", "push", "pop", "at", "get", "clone", "to_string", "trim", "eq", "sort", "contains", "first"]
RESERVED = ["Int", "String", "List", "Text", "Char", "Bool", "Float", "UInt8", "Int16"]


def lines_of(source, pattern):
    return [i for i, line in enumerate(source.split("\n")) if re.match(pattern, line)]


def replace_line(source, index, text):
    lines = source.split("\n")
    lines[index] = text
    return "\n".join(lines)


def main_body(source):
    match = re.search(r"^fn main\(\)[^{\n]*\{\n", source, re.M)
    return match.end() if match else -1


def static_call(source, rng):
    at = main_body(source)
    if at < 0:
        return source
    call = f"  let zz = {rng.choice(BUILTIN_TYPES)}.{rng.choice(FUNCTIONS)}({rng.choice(['', '1', '\"a\"', '1.5'])})\n"
    return source[:at] + call + source[at:]


def print_value(source, rng):
    names = re.findall(r"^\s+(?:let|var) (\w+) =", source, re.M)
    at = main_body(source)
    if not names or at < 0:
        return source
    return source[:at] + f"  print({rng.choice(names)})\n" + source[at:]


def drop_arm(source, rng):
    arms = lines_of(source, r"^\s+[A-Z_]\w*(\(.*\))? => ")
    if not arms:
        return source
    lines = source.split("\n")
    del lines[rng.choice(arms)]
    return "\n".join(lines)


def dup_arm(source, rng):
    arms = lines_of(source, r"^\s+[A-Z_]\w*(\(.*\))? => .*[^{]$")
    if not arms:
        arms = lines_of(source, r"^\s+[A-Z]\w*(\(.*\))? => .*\}$")
    if not arms:
        return source
    lines = source.split("\n")
    i = rng.choice(arms)
    lines.insert(i, lines[i])
    return "\n".join(lines)


def add_move(source, rng):
    uses = list(re.finditer(r"(?<=[(,] )([a-z_]\w*)(?=[,)])|(?<=\()([a-z_]\w*)(?=[,)])", source))
    if not uses:
        return source
    use = rng.choice(uses)
    return source[:use.start()] + "move " + source[use.start():]


def drop_move(source, rng):
    uses = list(re.finditer(r"\bmove ", source))
    if not uses:
        return source
    use = rng.choice(uses)
    return source[:use.start()] + source[use.end():]


def var_to_let(source, rng):
    uses = list(re.finditer(r"\bvar ", source))
    if not uses:
        return source
    use = rng.choice(uses)
    return source[:use.start()] + "let " + source[use.end():]


def let_to_var(source, rng):
    uses = list(re.finditer(r"\blet ", source))
    if not uses:
        return source
    use = rng.choice(uses)
    return source[:use.start()] + "var " + source[use.end():]


def param_mode(source, rng):
    params = list(re.finditer(r"(\w+): (?!view |mut |move )([A-Z]\w*(?:<[^()]*?>)?)(?=[,)])", source))
    if not params:
        return source
    param = rng.choice(params)
    mode = rng.choice(["view ", "mut ", "move "])
    return source[:param.start(2)] + mode + source[param.start(2):]


def method_name(source, rng):
    calls = list(re.finditer(r"\.(\w+)\(", source))
    if not calls:
        return source
    call = rng.choice(calls)
    return source[:call.start(1)] + rng.choice(METHODS) + source[call.end(1):]


def reserved_name(source, rng):
    types = list(re.finditer(r"\b(struct|enum|trait) (\w+)", source))
    if not types:
        return source + f"\nstruct {rng.choice(RESERVED)} {{ a: Int }}\n"
    kind = rng.choice(types)
    return source[:kind.start(2)] + rng.choice(RESERVED) + source[kind.end(2):]


def drop_annotation(source, rng):
    notes = list(re.finditer(r"\b(let|var) (\w+): [^=\n]+ =", source))
    if not notes:
        return source
    note = rng.choice(notes)
    return source[:note.start()] + f"{note.group(1)} {note.group(2)} =" + source[note.end():]


def wrong_annotation(source, rng):
    lets = list(re.finditer(r"\b(let|var) (\w+) =", source))
    if not lets:
        return source
    let = rng.choice(lets)
    kind = rng.choice(["Int", "String", "Bool", "Float", "List<Int>", "Char", "UInt8", "Option<Int>", "(Int, Int)"])
    return source[:let.start()] + f"{let.group(1)} {let.group(2)}: {kind} =" + source[let.end():]


def swap_arguments(source, rng):
    calls = list(re.finditer(r"\b([a-z_]\w*)\(([^(),]+), ([^(),]+)\)", source))
    if not calls:
        return source
    call = rng.choice(calls)
    return source[:call.start(2)] + call.group(3) + ", " + call.group(2) + source[call.end(3):]


def return_type(source, rng):
    heads = list(re.finditer(r"\) -> [A-Za-z][^{\n]*\{", source))
    if not heads:
        return source
    head = rng.choice(heads)
    return source[:head.start()] + (") " if rng.random() < 0.5 else f") -> {rng.choice(['Int', 'String', 'Bool'])} ") + source[head.end() - 1:]


def use_after_move(source, rng):
    moves = lines_of(source, r"^\s+let \w+ = move \w+$")
    if not moves:
        return source
    lines = source.split("\n")
    i = rng.choice(moves)
    lines.insert(i + 1, lines[i])
    return "\n".join(lines)


def wrap_option(source, rng):
    lets = list(re.finditer(r"\blet (\w+) = ([^\n{]+)\n", source))
    if not lets:
        return source
    let = rng.choice(lets)
    wrapper = rng.choice(["Some({})", "Ok({})", "[{}, {}]", "({}, {})", "Box.new({})", "|| {{ return {} }}"])
    value = let.group(2).strip()
    return source[:let.start(2)] + wrapper.replace("{}", value) + "\n" + source[let.end():]


MUTATORS = [static_call, print_value, drop_arm, dup_arm, add_move, drop_move, var_to_let, let_to_var, param_mode,
            method_name, reserved_name, drop_annotation, wrong_annotation, swap_arguments, return_type,
            use_after_move, wrap_option]


def mutate(source, rng):
    return rng.choice(MUTATORS)(source, rng)
