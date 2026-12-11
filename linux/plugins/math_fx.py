#!/usr/bin/env python3
"""Skill Plugin: Safe AST Math Evaluator & Live Currency Converter."""
from __future__ import annotations

import ast
import json
import math
import operator
import re
import time
import urllib.request

from jimmy_core.config import CACHE_DIR, FX_CACHE

SAFE_OPS = {
    ast.Add: operator.add,
    ast.Sub: operator.sub,
    ast.Mult: operator.mul,
    ast.Div: operator.truediv,
    ast.FloorDiv: operator.floordiv,
    ast.Mod: operator.mod,
    ast.Pow: operator.pow,
    ast.USub: operator.neg,
    ast.UAdd: operator.pos,
}
SAFE_FUNCS = {
    "sqrt": math.sqrt,
    "sin": math.sin,
    "cos": math.cos,
    "tan": math.tan,
    "abs": abs,
    "round": round,
    "log": math.log10,
    "ln": math.log,
}
SAFE_CONSTS = {"pi": math.pi, "e": math.e}


def _eval_node(node):
    if isinstance(node, ast.Expression):
        return _eval_node(node.body)
    if isinstance(node, ast.Constant) and isinstance(node.value, (int, float)):
        return float(node.value)
    if isinstance(node, ast.Name) and node.id.lower() in SAFE_CONSTS:
        return SAFE_CONSTS[node.id.lower()]
    if isinstance(node, ast.UnaryOp) and type(node.op) in SAFE_OPS:
        return SAFE_OPS[type(node.op)](_eval_node(node.operand))
    if isinstance(node, ast.BinOp) and type(node.op) in SAFE_OPS:
        left = _eval_node(node.left)
        right = _eval_node(node.right)
        if isinstance(node.op, ast.Pow) and abs(right) > 1000:
            raise ValueError("exponent too large")
        return SAFE_OPS[type(node.op)](left, right)
    if isinstance(node, ast.Call) and isinstance(node.func, ast.Name):
        fn = SAFE_FUNCS.get(node.func.id.lower())
        if fn and len(node.args) == 1 and not node.keywords:
            return float(fn(_eval_node(node.args[0])))
    raise ValueError("unsupported expression")


def get_fx_rates():
    CACHE_DIR.mkdir(parents=True, exist_ok=True)
    now = time.time()
    if FX_CACHE.exists():
        try:
            data = json.loads(FX_CACHE.read_text())
            if now - data.get("ts", 0) < 86400 and isinstance(data.get("rates"), dict):
                return data["rates"]
        except Exception:
            pass
    try:
        req = urllib.request.Request(
            "https://open.er-api.com/v6/latest/USD",
            headers={"User-Agent": "JimmyNotch/2.0"},
        )
        with urllib.request.urlopen(req, timeout=6) as resp:
            payload = json.loads(resp.read().decode("utf-8"))
        rates = payload.get("rates")
        if isinstance(rates, dict) and rates:
            FX_CACHE.write_text(json.dumps({"ts": now, "rates": rates}))
            return rates
    except Exception:
        if FX_CACHE.exists():
            try:
                return json.loads(FX_CACHE.read_text()).get("rates")
            except Exception:
                pass
    return None


def eval_math_or_fx(query: str) -> str | None:
    q = query.strip()
    if not q.endswith("="):
        return None
    expr = q[:-1].strip()
    if not expr:
        return None

    fx_match = re.match(
        r"^\s*([0-9]+(?:[.,][0-9]+)?)\s*([a-zA-Z]{3})\s+(?:to|in|->|=)\s+([a-zA-Z]{3})\s*$",
        expr,
        re.IGNORECASE,
    )
    if fx_match:
        amount = float(fx_match.group(1).replace(",", "."))
        src = fx_match.group(2).upper()
        dst = fx_match.group(3).upper()
        rates = get_fx_rates()
        if rates and src in rates and dst in rates:
            converted = amount * (rates[dst] / rates[src])
            return f"{amount:g} {src} = {converted:,.2f} {dst}"
        return f"Currency conversion unavailable for {src} -> {dst}"

    clean = expr.replace("×", "*").replace("÷", "/").replace("^", "**").replace(",", ".")
    try:
        tree = ast.parse(clean, mode="eval")
        val = _eval_node(tree)
        if math.isfinite(val):
            if abs(val - round(val)) < 1e-10:
                return f"{expr} = {int(round(val)):,}"
            return f"{expr} = {val:,.6g}"
    except Exception:
        return None
    return None


SKILL = {
    "name": "math_fx",
    "priority": 15,
    "level": "L0",
    "description": "Instant AST math calculator and live currency converter (expressions ending with '=')",
    "run": eval_math_or_fx,
}
