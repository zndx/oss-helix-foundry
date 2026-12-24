#!/usr/bin/env python3
"""Project a realized ontology through Kvasir, then write Apache Ossie.

Kvasir elects the tables, columns, foreign keys, and junctions and refuses
an inconsistent ontology. This script does not walk the RDF graph itself.
Ossie and Foundry's ontology.toml are two writings of that plan: a table
is a type, a property column is a prop, and a foreign key or junction is
a link.
"""

from __future__ import annotations

import argparse
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path


def kvasir_bin() -> str:
    named = os.environ.get("KVASIR", "").strip()
    if named and Path(named).is_file():
        return named
    repo = Path(__file__).resolve().parents[1]
    built = repo / "components" / "kvasir" / "target" / "release" / "kvasir"
    if built.is_file():
        return str(built)
    found = shutil.which("kvasir")
    if found:
        return found
    print(
        "import-owl: kvasir is not built. In components/kvasir run "
        "`cargo build --release -p kvasir-cli`.",
        file=sys.stderr,
    )
    raise SystemExit(1)


def foundry_type(sql_type: str) -> str:
    head = sql_type.split("(", 1)[0].upper()
    return {
        "INTEGER": "integer",
        "BIGINT": "integer",
        "DECIMAL": "number",
        "DOUBLE": "number",
        "BOOLEAN": "boolean",
        "DATE": "date",
        "TIMESTAMP": "datetime",
    }.get(head, "string")


def yaml_quote(value: str) -> str:
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"') + '"'


def toml_quote(value: str) -> str:
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"') + '"'


def _columns(table: dict) -> list[dict]:
    return list(table.get("columns") or [])


def _props(table: dict) -> list[tuple[str, str, bool]]:
    """Property columns: name, Foundry type, whether it is the key.

    A foreign-key column is a link, not a second prop.
    """
    foreign = {fk.get("column") for fk in table.get("fks") or []}
    out = []
    for column in _columns(table):
        if column.get("name") in foreign:
            continue
        if column.get("prop") or column.get("pk"):
            out.append((column["name"], foundry_type(column.get("sql_type") or ""), bool(column.get("pk"))))
    return out


def _nullable(table: dict, column: str) -> bool:
    for item in _columns(table):
        if item.get("name") == column:
            return bool(item.get("nullable"))
    return True


def ossie_yaml(plan: dict) -> str:
    tables = list(plan.get("tables") or [])
    lines = [
        'name: "Imported"',
        "description: "
        + yaml_quote(
            "Written from a Kvasir DDL plan. A table is an entity type, a property "
            "column is a relationship to a built-in value, and a foreign key or "
            "junction is a relationship between entity types."
        ),
        "concepts:",
    ]
    by_table = {table["name"]: table for table in tables}
    for table in tables:
        lines.append(f"  - name: {table['name']}")
        lines.append("    type: EntityType")
        if table.get("class"):
            lines.append(f"    iri: {yaml_quote(table['class'])}")
        description = table.get("comment") or table.get("label") or ""
        if description:
            lines.append(f"    description: {yaml_quote(description)}")
        keys = [name for name, _kind, pk in _props(table) if pk]
        if keys:
            lines.append("    identify_by: [" + ", ".join(keys) + "]")
        lines.append("    relationships:")
        for name, kind, pk in _props(table):
            value = {
                "string": "String",
                "integer": "Integer",
                "number": "Decimal",
                "boolean": "Boolean",
                "date": "Date",
                "datetime": "DateTime",
            }.get(kind, "String")
            lines.append(f"      - name: {name}")
            lines.append("        roles:")
            lines.append(f"          - concept: {value}")
            lines.append("        multiplicity: " + ("OneToOne" if pk else "ManyToOne"))
            lines.append(
                "        verbalizes: ["
                + yaml_quote("{" + table["name"] + "} has " + name + " {" + value + "}")
                + "]"
            )
        for fk in table.get("fks") or []:
            lines.append(f"      - name: {fk['column']}")
            lines.append("        roles:")
            lines.append(f"          - concept: {fk['target_table']}")
            one = not _nullable(table, fk["column"])
            lines.append("        multiplicity: " + ("OneToOne" if one else "ManyToOne"))
            lines.append(
                "        verbalizes: ["
                + yaml_quote("{" + table["name"] + "} " + fk["column"] + " {" + fk["target_table"] + "}")
                + "]"
            )
    for junction in plan.get("junctions") or []:
        if junction["name"] in by_table:
            continue
        lines.append(f"  - name: {junction['name']}")
        lines.append("    type: EntityType")
        if junction.get("prop"):
            lines.append(f"    iri: {yaml_quote(junction['prop'])}")
        lines.append("    relationships:")
        lines.append(f"      - name: {junction['subject_col']}")
        lines.append("        roles:")
        lines.append(f"          - concept: {junction['subject_table']}")
        lines.append("        multiplicity: ManyToOne")
        lines.append(
            "        verbalizes: ["
            + yaml_quote("{" + junction["name"] + "} " + junction["subject_col"] + " {" + junction["subject_table"] + "}")
            + "]"
        )
        lines.append(f"      - name: {junction['target_col']}")
        lines.append("        roles:")
        lines.append(f"          - concept: {junction['target_table']}")
        lines.append("        multiplicity: ManyToOne")
        lines.append(
            "        verbalizes: ["
            + yaml_quote("{" + junction["name"] + "} " + junction["target_col"] + " {" + junction["target_table"] + "}")
            + "]"
        )
    lines.append("")
    return "\n".join(lines)


def foundry_toml(plan: dict) -> str:
    lines = [
        "# Written from a Kvasir DDL plan, then as Apache Ossie.",
        "# A table is a type, a property column a prop, a foreign key or junction a link.",
        "# Kvasir refused this file if the ontology was inconsistent.",
        'version = "imported"',
        "",
    ]
    underspecified = list(plan.get("underspecified") or [])
    if underspecified:
        lines.append(f"# {len(underspecified)} declared classes were not elected as tables.")
        lines.append("")
    tables = list(plan.get("tables") or [])
    known = {table["name"] for table in tables}
    for table in tables:
        lines.append(f"[types.{table['name']}]")
        description = table.get("comment") or table.get("label") or table.get("class") or ""
        lines.append(f"description = {toml_quote(description)}")
        props = _props(table)
        if props:
            body = ", ".join(f"{name} = {toml_quote(kind)}" for name, kind, _pk in props)
            lines.append(f"props = {{ {body} }}")
            keys = [name for name, _kind, pk in props if pk]
            if keys:
                lines.append("key = [" + ", ".join(toml_quote(key) for key in keys) + "]")
                idents = ", ".join(f"{key} = {toml_quote('code')}" for key in keys)
                lines.append(f"identifiers = {{ {idents} }}")
        lines.append("")
        for fk in table.get("fks") or []:
            lines.append(f"[links.{table['name']}__{fk['column']}]")
            lines.append(f"description = {toml_quote(fk.get('target_class') or '')}")
            lines.append(f"from = {toml_quote(table['name'])}")
            lines.append(f"to = {toml_quote(fk['target_table'])}")
            lines.append('cardinality = "one"')
            if not _nullable(table, fk["column"]):
                lines.append("required = true")
            lines.append("")
    for junction in plan.get("junctions") or []:
        if junction["subject_table"] not in known or junction["target_table"] not in known:
            continue
        lines.append(f"[links.{junction['name']}]")
        lines.append(f"description = {toml_quote(junction.get('prop') or '')}")
        lines.append(f"from = {toml_quote(junction['subject_table'])}")
        lines.append(f"to = {toml_quote(junction['target_table'])}")
        lines.append('cardinality = "many"')
        lines.append("")
    return "\n".join(lines)


def write_outputs(plan: dict, out: Path) -> None:
    out.mkdir(parents=True, exist_ok=True)
    (out / "kvasir-plan.json").write_text(json.dumps(plan, indent=2) + "\n", encoding="utf-8")
    (out / "ontology.ossie.yaml").write_text(ossie_yaml(plan), encoding="utf-8")
    (out / "ontology.toml").write_text(foundry_toml(plan), encoding="utf-8")


def run_kvasir(source: Path, shapes: Path | None, plan_path: Path) -> dict:
    command = [kvasir_bin(), "ddl", str(source), "--plan", str(plan_path)]
    if shapes is not None:
        command.extend(["--shapes", str(shapes)])
    proc = subprocess.run(command, capture_output=True, text=True)
    if proc.stderr:
        sys.stderr.write(proc.stderr)
    if proc.returncode != 0:
        raise SystemExit(proc.returncode or 1)
    if not plan_path.is_file():
        print("import-owl: kvasir wrote no plan", file=sys.stderr)
        raise SystemExit(1)
    return json.loads(plan_path.read_text(encoding="utf-8"))


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Kvasir DDL plan, then Apache Ossie and Foundry ontology.toml.")
    parser.add_argument("source", type=Path, help="Manchester .omn, .owl lowered as Manchester, .kfs, or shapes .ttl.")
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--shapes", type=Path, help="SHACL file Kvasir reads beside the ontology.")
    parser.add_argument("--plan", type=Path, help="Use this Kvasir plan JSON and do not run kvasir.")
    args = parser.parse_args(argv)
    if args.plan:
        plan = json.loads(args.plan.read_text(encoding="utf-8"))
    else:
        if not args.source.is_file():
            print(f"import-owl: not a file: {args.source}", file=sys.stderr)
            return 1
        args.out.mkdir(parents=True, exist_ok=True)
        plan = run_kvasir(args.source, args.shapes, args.out / "kvasir-plan.json")
    write_outputs(plan, args.out)
    tables = len(plan.get("tables") or [])
    links = sum(len(table.get("fks") or []) for table in plan.get("tables") or [])
    links += len(plan.get("junctions") or [])
    print(f"import-owl: {tables} types, {links} links -> {args.out}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
