"""Finding things by a few of their letters, and sums typed into the same field."""

import ast
import math
import operator
import re


def score(query, name):
    """How well `query` fits `name`: higher is better, None when it doesn't.

    The start of the name beats the start of a word in it, which beats the middle of one;
    after those come its letters in order, so "vsc" finds Visual Studio Code.
    """
    query, name = query.casefold().strip(), name.casefold()
    if not query:
        return 0
    at = name.find(query)
    if at == 0:
        return 1000 - len(name)
    if at > 0:
        starts_word = any(name[i - 1] in " -_." for i in _places(name, query))
        return (800 if starts_word else 600) - len(name)
    initials = "".join(word[0] for word in name.replace("-", " ").split())
    if initials.startswith(query):
        return 700 - len(name)
    place, gaps = -1, 0
    for letter in query:
        found = name.find(letter, place + 1)
        if found < 0:
            return None
        gaps += found - place - 1
        place = found
    return 300 - gaps - len(name)


def _places(name, query):
    at = name.find(query)
    while at > 0:
        yield at
        at = name.find(query, at + 1)


def best(query, items, name, used=None):
    """`items` that fit, the best first. The more often one's been opened, the further up."""
    used = used or {}
    found = []
    for item in items:
        points = score(query, name(item))
        if points is not None:
            found.append((-(points + min(used.get(name(item), 0), 20) * 5), name(item).casefold(), item))
    return [item for _, _, item in sorted(found, key=lambda one: one[:2])]


# MARK: Sums

_DO = {
    ast.Add: operator.add, ast.Sub: operator.sub, ast.Mult: operator.mul,
    ast.Div: operator.truediv, ast.FloorDiv: operator.floordiv, ast.Mod: operator.mod,
    ast.USub: operator.neg, ast.UAdd: operator.pos,
}
_CALL = {"sqrt": math.sqrt, "abs": abs, "sin": math.sin, "cos": math.cos, "tan": math.tan,
         "ln": math.log, "log": math.log10, "round": round, "floor": math.floor, "ceil": math.ceil}
_NAMED = {"pi": math.pi, "e": math.e}


def page(text):
    """The web address it looks like, or None: "example.com/a", but not "12.5*3"."""
    link = text if "://" in text else "https://" + text
    found = re.fullmatch(r"https?://(?:[A-Za-z0-9-]+\.)+[A-Za-z]{2,}(?::\d+)?(?:[/?#]\S*)?|https?://[A-Za-z0-9][A-Za-z0-9.-]*(?::\d+)?(?:[/?#]\S*)?", link)
    return link if found and ("://" in text or re.match(r"(?:[A-Za-z0-9-]+\.)+[A-Za-z]{2,}(?:[:/?#]|$)", text)) else None


def answer(text):
    """The answer to "12*1.08" or "sqrt(2)" as text; None for what isn't a sum."""
    sum_ = text.strip().replace("×", "*").replace("÷", "/").replace("−", "-").replace("^", "**")
    if not sum_ or len(sum_) > 200 or not any(c.isdigit() for c in sum_) and sum_ != "pi":
        return None
    try:
        tree = ast.parse(sum_, mode="eval").body
        # A number by itself is already its own answer.
        if isinstance(tree, ast.Constant) or isinstance(tree, ast.UnaryOp) and isinstance(tree.operand, ast.Constant):
            return None
        value = _work_out(tree)
        if isinstance(value, complex) or not math.isfinite(value):
            return None
        return f"{value:.10g}" if abs(value) >= 1e15 or value != int(value) else str(int(value))
    except (SyntaxError, ValueError, TypeError, ArithmeticError, RecursionError, MemoryError):
        return None


def _work_out(node):
    # Only numbers and the few things above: never names, attributes or anything that runs.
    if isinstance(node, ast.Constant) and type(node.value) in (int, float):
        return node.value
    if isinstance(node, ast.Name) and node.id in _NAMED:
        return _NAMED[node.id]
    if isinstance(node, ast.UnaryOp) and type(node.op) in _DO:
        return _DO[type(node.op)](_work_out(node.operand))
    if isinstance(node, ast.BinOp):
        left, right = _work_out(node.left), _work_out(node.right)
        if isinstance(node.op, ast.Pow):
            # As floats, so 9^9^9 is too big straight away instead of taking all day.
            return float(left) ** float(right)
        if type(node.op) in _DO:
            return _DO[type(node.op)](left, right)
    if isinstance(node, ast.Call) and isinstance(node.func, ast.Name) and node.func.id in _CALL and len(node.args) == 1 and not node.keywords:
        return _CALL[node.func.id](_work_out(node.args[0]))
    raise ValueError("not a sum")
