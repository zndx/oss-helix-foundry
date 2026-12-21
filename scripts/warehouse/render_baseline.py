#!/usr/bin/env python3
"""Squash Foundry's goose Up sections into one Postgres baseline.

The goose files stay the upstream MySQL history. A fresh lab has no rows to
backfill and no old checks to drop by querying information_schema, so those
statements are left out. The result is dbmate's first migration.
"""

from __future__ import annotations

import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "db" / "migrations" / "20261221000001_foundry_baseline.sql"

SOURCES = [
    ROOT / "backend" / "local" / "directory" / "migrations",
    ROOT / "backend" / "store" / "migrations",
]


def strip_comments(text: str) -> str:
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    return re.sub(r"--[^\n]*", "", text)


def split_sql(text: str) -> list[str]:
    out: list[str] = []
    buf: list[str] = []
    depth = 0
    quote: str | None = None
    i = 0
    while i < len(text):
        c = text[i]
        if quote:
            buf.append(c)
            if c == quote and (i == 0 or text[i - 1] != "\\"):
                quote = None
            i += 1
            continue
        if c in ("'", '"'):
            quote = c
            buf.append(c)
        elif c == "(":
            depth += 1
            buf.append(c)
        elif c == ")":
            depth = max(0, depth - 1)
            buf.append(c)
        elif c == ";" and depth == 0:
            stmt = "".join(buf).strip()
            if stmt:
                out.append(stmt)
            buf = []
        else:
            buf.append(c)
        i += 1
    tail = "".join(buf).strip()
    if tail:
        out.append(tail)
    return out


def split_commas(body: str) -> list[str]:
    parts: list[str] = []
    buf: list[str] = []
    depth = 0
    quote: str | None = None
    for c in body:
        if quote:
            buf.append(c)
            if c == quote:
                quote = None
            continue
        if c in ("'", '"'):
            quote = c
            buf.append(c)
        elif c == "(":
            depth += 1
            buf.append(c)
        elif c == ")":
            depth -= 1
            buf.append(c)
        elif c == "," and depth == 0:
            parts.append("".join(buf).strip())
            buf = []
        else:
            buf.append(c)
    tail = "".join(buf).strip()
    if tail:
        parts.append(tail)
    return parts


def rewrite_call(expr: str, name: str, joiner: str) -> str:
    while True:
        match = re.search(rf"\b{name}\s*\(", expr, flags=re.I)
        if not match:
            return expr
        start = match.end()
        depth = 1
        i = start
        quote: str | None = None
        while i < len(expr) and depth:
            c = expr[i]
            if quote:
                if c == quote:
                    quote = None
            elif c in ("'", '"'):
                quote = c
            elif c == "(":
                depth += 1
            elif c == ")":
                depth -= 1
            i += 1
        args = split_commas(expr[start : i - 1])
        repl = "(" + joiner.join(args) + ")"
        expr = expr[: match.start()] + repl + expr[i:]


def rewrite_if(expr: str) -> str:
    while True:
        match = re.search(r"\bIF\s*\(", expr, flags=re.I)
        if not match:
            return expr
        start = match.end()
        depth = 1
        i = start
        quote: str | None = None
        while i < len(expr) and depth:
            c = expr[i]
            if quote:
                if c == quote:
                    quote = None
            elif c in ("'", '"'):
                quote = c
            elif c == "(":
                depth += 1
            elif c == ")":
                depth -= 1
            i += 1
        inner = expr[start : i - 1]
        args = split_commas(inner)
        if len(args) != 3:
            return expr
        repl = f"(CASE WHEN {args[0]} THEN {args[1]} ELSE {args[2]} END)"
        expr = expr[: match.start()] + repl + expr[i:]


def rewrite_hash(expr: str) -> str:
    """MySQL UNHEX(SHA2(JSON_ARRAY(...))) is not an immutable Postgres expression.

    A fresh database hashes the same fields with a unit separator. The query
    port has to use this expression; it is not the MySQL JSON text.
    """

    def one(match: re.Match[str]) -> str:
        parts = " || E'\\x1f' || ".join(
            f"coalesce(({arg})::text, '')" for arg in split_commas(match.group(1))
        )
        # convert_to/sha256 is not immutable. md5(text) and decode are.
        return f"decode(md5({parts}), 'hex')"

    return re.sub(
        r"UNHEX\s*\(\s*SHA2\s*\(\s*CAST\s*\(\s*JSON_ARRAY\s*\((.*?)\)\s*AS\s+CHAR\s*\)\s*,\s*256\s*\)\s*\)",
        one,
        expr,
        flags=re.I | re.S,
    )


def types(sql: str) -> str:
    sql = sql.replace("`", "")
    sql = re.sub(r"\b(?:MEDIUM|LONG|TINY)?TEXT\b", "text", sql, flags=re.I)
    sql = re.sub(r"\b(?:MEDIUM|LONG)?BLOB\b", "bytea", sql, flags=re.I)
    sql = re.sub(r"\bDOUBLE\b(?!\s+precision)", "double precision", sql, flags=re.I)
    sql = re.sub(r"\bDATETIME\(\d+\)", "timestamptz", sql, flags=re.I)
    sql = re.sub(r"\bCURRENT_TIMESTAMP\(\d+\)", "CURRENT_TIMESTAMP", sql, flags=re.I)
    sql = re.sub(r"\s+ON UPDATE CURRENT_TIMESTAMP\b", "", sql, flags=re.I)
    sql = re.sub(r"\bVARBINARY\(\d+\)", "bytea", sql, flags=re.I)
    sql = re.sub(r"\bBINARY\(\d+\)", "bytea", sql, flags=re.I)
    sql = re.sub(r"\bJSON\b", "jsonb", sql)
    sql = re.sub(r"\bTINYINT(?:\(\d+\))?(?:\s+UNSIGNED)?", "smallint", sql, flags=re.I)
    sql = re.sub(r"\bBIGINT(?:\(\d+\))?\s+UNSIGNED", "bigint", sql, flags=re.I)
    sql = re.sub(r"\bINT(?:EGER)?(?:\(\d+\))?\s+UNSIGNED", "integer", sql, flags=re.I)
    sql = re.sub(r"\s+UNSIGNED\b", "", sql, flags=re.I)
    sql = re.sub(r"\bSET\s*\([^)]*\)", "text", sql, flags=re.I)
    sql = re.sub(r"\s+CHARACTER SET \w+", "", sql, flags=re.I)
    sql = re.sub(r"\s+COLLATE \w+", "", sql, flags=re.I)
    sql = re.sub(r"\s+AFTER \w+", "", sql, flags=re.I)
    sql = re.sub(r"\bBOOL\b", "boolean", sql, flags=re.I)
    sql = re.sub(r"\bBOOLEAN\b", "boolean", sql, flags=re.I)
    sql = re.sub(
        r"(boolean(?:\s+NOT NULL)?\s+DEFAULT\s+)0\b",
        r"\1false",
        sql,
        flags=re.I,
    )
    sql = re.sub(
        r"(boolean(?:\s+NOT NULL)?\s+DEFAULT\s+)1\b",
        r"\1true",
        sql,
        flags=re.I,
    )
    sql = re.sub(r"\bVIRTUAL\b", "STORED", sql, flags=re.I)
    sql = re.sub(r"\bDAY\s*\(([^)]+)\)", r"EXTRACT(DAY FROM \1)", sql, flags=re.I)
    sql = re.sub(r"\bIFNULL\s*\(", "COALESCE(", sql, flags=re.I)
    sql = rewrite_call(sql, "CONCAT", " || ")
    sql = rewrite_hash(sql)
    sql = rewrite_if(sql)
    return re.sub(r"[ \t]+", " ", sql).strip()


def like_patterns(stmt: str) -> list[str]:
    return re.findall(r"constraint_name LIKE '([^']+)'", stmt, flags=re.I)


def table_of_drop(stmt: str) -> str | None:
    match = re.search(r"table_name = '([^']+)'", stmt, flags=re.I)
    return match.group(1) if match else None


def matches(name: str, pattern: str) -> bool:
    if pattern.endswith("%"):
        return name.startswith(pattern[:-1])
    return name == pattern


class Schema:
    def __init__(self) -> None:
        self.checks: dict[str, set[str]] = {}
        self.tables: list[str] = []
        self.pending_drop: tuple[str, list[str]] | None = None

    def add_check(self, table: str, name: str) -> None:
        self.checks.setdefault(table, set()).add(name)

    def drop_matching(self, table: str, patterns: list[str]) -> list[str]:
        have = self.checks.get(table, set())
        gone = {name for name in have if any(matches(name, p) for p in patterns)}
        have -= gone
        return [f"ALTER TABLE {table} DROP CONSTRAINT IF EXISTS {name}" for name in sorted(gone)]


def generated(item: str) -> str:
    """MySQL allows `col type AS (expr) STORED` without GENERATED ALWAYS."""
    if re.search(r"\bGENERATED\b", item, flags=re.I):
        return item
    return re.sub(
        r"^((?:ADD\s+COLUMN\s+)?\w+\s+(?:\w+\s+)*\w+(?:\([^)]*\))?)\s+AS\s+",
        r"\1 GENERATED ALWAYS AS ",
        item,
        count=1,
        flags=re.I,
    )


def index_stmt(table: str, action: str) -> str:
    match = re.match(
        r"ADD\s+(?:UNIQUE\s+)?(?:KEY|INDEX)\s+(\w+)\s*(\(.*\))\s*$",
        action,
        flags=re.I | re.S,
    )
    if not match:
        raise SystemExit(f"index: {action}")
    unique = "UNIQUE " if re.match(r"ADD\s+UNIQUE", action, flags=re.I) else ""
    return f"CREATE {unique}INDEX {match.group(1)} ON {table} {match.group(2)}"


def modify_stmts(table: str, action: str) -> list[str]:
    match = re.match(
        r"MODIFY\s+(?:COLUMN\s+)?(\w+)\s+(.+)$",
        action,
        flags=re.I | re.S,
    )
    if not match:
        raise SystemExit(f"modify: {action}")
    column, rest = match.group(1), match.group(2).strip()
    type_match = re.match(
        r"((?:double precision|bytea|jsonb|timestamptz|boolean|smallint|integer|bigint|real|text|varchar|char)(?:\s*\([^)]*\))?)\s*(.*)$",
        rest,
        flags=re.I | re.S,
    )
    if not type_match:
        raise SystemExit(f"modify type: {action}")
    coltype, tail = type_match.group(1), type_match.group(2).strip()
    out = [f"ALTER TABLE {table} ALTER COLUMN {column} TYPE {coltype}"]
    if re.search(r"\bNOT NULL\b", tail, flags=re.I):
        out.append(f"ALTER TABLE {table} ALTER COLUMN {column} SET NOT NULL")
    elif re.search(r"\bNULL\b", tail, flags=re.I):
        out.append(f"ALTER TABLE {table} ALTER COLUMN {column} DROP NOT NULL")
    default = re.search(r"\bDEFAULT\s+(.+)$", tail, flags=re.I | re.S)
    if default:
        out.append(
            f"ALTER TABLE {table} ALTER COLUMN {column} SET DEFAULT {default.group(1).strip()}"
        )
    return out


def convert_create(stmt: str, schema: Schema) -> list[str]:
    match = re.match(
        r"CREATE TABLE\s+(\w+)\s*\((.*)\)\s*$",
        stmt,
        flags=re.I | re.S,
    )
    if not match:
        raise SystemExit(f"create: {stmt[:200]}")
    table, body = match.group(1), match.group(2)
    schema.tables.append(table)
    cols: list[str] = []
    extra: list[str] = []
    for item in split_commas(body):
        item = generated(types(item))
        key = re.match(
            r"(UNIQUE\s+)?(?:KEY|INDEX)\s+(\w+)\s*(\(.*\))\s*$",
            item,
            flags=re.I | re.S,
        )
        if key:
            unique = "UNIQUE " if key.group(1) else ""
            extra.append(
                f"CREATE {unique}INDEX {key.group(2)} ON {table} {key.group(3)}"
            )
            continue
        check = re.match(r"CONSTRAINT\s+(\w+)\s+CHECK\b", item, flags=re.I)
        if check:
            schema.add_check(table, check.group(1))
        cols.append(item)
    create = "CREATE TABLE " + table + " (\n  " + ",\n  ".join(cols) + "\n)"
    return [create, *extra]


def convert_alter(stmt: str, schema: Schema) -> list[str]:
    match = re.match(r"ALTER TABLE\s+(\w+)\s+(.*)$", stmt, flags=re.I | re.S)
    if not match:
        raise SystemExit(f"alter: {stmt[:200]}")
    table, rest = match.group(1), match.group(2)
    bits: list[str] = []
    extra: list[str] = []
    for action in split_commas(rest):
        action = generated(types(action))
        if re.match(r"ADD\s+(?:UNIQUE\s+)?(?:KEY|INDEX)\b", action, flags=re.I):
            extra.append(index_stmt(table, action))
        elif re.match(r"DROP\s+INDEX\b", action, flags=re.I):
            name = action.split()[-1]
            extra.append(f"DROP INDEX IF EXISTS {name}")
        elif re.match(r"MODIFY\b", action, flags=re.I):
            extra.extend(modify_stmts(table, action))
        else:
            check = re.match(r"ADD\s+CONSTRAINT\s+(\w+)\s+CHECK\b", action, flags=re.I)
            if check:
                schema.add_check(table, check.group(1))
            bits.append(action)
    out: list[str] = []
    if bits:
        out.append("ALTER TABLE " + table + "\n  " + ",\n  ".join(bits))
    out.extend(extra)
    return out


def statements() -> list[str]:
    schema = Schema()
    rendered: list[str] = []
    files: list[Path] = []
    for source in SOURCES:
        files.extend(sorted(source.glob("*.sql")))
    for path in files:
        text = path.read_text()
        up = re.split(r"-- \+goose Down\b", text, flags=re.I)[0]
        for stmt in split_sql(strip_comments(up)):
            head = stmt.lstrip().split(None, 1)[0].upper()
            if head in {"PREPARE", "DEALLOCATE"}:
                continue
            if head == "SET" and "information_schema" in stmt:
                table = table_of_drop(stmt)
                patterns = like_patterns(stmt)
                if table and patterns:
                    schema.pending_drop = (table, patterns)
                continue
            if head == "EXECUTE" and schema.pending_drop:
                table, patterns = schema.pending_drop
                rendered.extend(schema.drop_matching(table, patterns))
                schema.pending_drop = None
                continue
            if head in {"UPDATE", "DELETE", "INSERT"}:
                continue
            stmt = types(stmt)
            if head == "CREATE" and re.match(r"CREATE TABLE\b", stmt, flags=re.I):
                rendered.extend(convert_create(stmt, schema))
            elif head == "ALTER":
                rendered.extend(convert_alter(stmt, schema))
            elif head == "DROP" and re.match(r"DROP TABLE\b", stmt, flags=re.I):
                name = stmt.split()[-1]
                rendered.append(f"DROP TABLE IF EXISTS {name} CASCADE")
                schema.tables = [t for t in schema.tables if t != name]
                schema.checks.pop(name, None)
            elif head == "CREATE" and re.match(r"CREATE (UNIQUE )?INDEX\b", stmt, flags=re.I):
                rendered.append(stmt)
            else:
                raise SystemExit(f"{path.name}: unhandled {stmt[:180]}")
    down = ["DROP TABLE IF EXISTS " + name + " CASCADE" for name in reversed(schema.tables)]
    return rendered, down, schema.tables


def main() -> None:
    up, down, tables = statements()
    body = (
        "-- migrate:up\n"
        "-- Fresh lab schema. Squashed from the goose Up sections in\n"
        "-- backend/local/directory/migrations and backend/store/migrations.\n"
        "-- Data backfills and information_schema check-drops are omitted:\n"
        "-- this database starts empty. A generated identity hash is md5 of\n"
        "-- the fields joined by a unit separator, not MySQL's JSON_ARRAY text.\n"
        "-- Goose files are not edited.\n\n"
        + ";\n\n".join(up)
        + ";\n\n-- migrate:down\n"
        + ";\n".join(down)
        + ";\n"
    )
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(body)
    print(f"wrote {OUT} ({len(tables)} tables, {len(up)} statements)")


if __name__ == "__main__":
    main()
