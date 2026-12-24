#!/usr/bin/env python3
# Apache Ossie is the interchange. Aegir's realized OWL is the input.
# A class becomes a Foundry type, a datatype property a prop, and an
# object property a link. SKOS text is the description. A SHACL
# minCount of at least 1 marks the link required. This reads the
# triples in the file. It does not run HermiT, and it does not claim
# to re-prove OWL entails SKOS entails SHACL.

"""Project OWL (and SKOS and SHACL in the same graph) into Ossie and Foundry."""

from __future__ import annotations

import argparse
import sys
from dataclasses import dataclass, field
from pathlib import Path

from rdflib import Graph, Namespace, URIRef
from rdflib.namespace import OWL, RDF, RDFS, SKOS, XSD

SH = Namespace("http://www.w3.org/ns/shacl#")

XSD_TYPES = {
    str(XSD.string): "string",
    str(XSD.normalizedString): "string",
    str(XSD.anyURI): "string",
    str(XSD.integer): "integer",
    str(XSD.int): "integer",
    str(XSD.long): "integer",
    str(XSD.nonNegativeInteger): "integer",
    str(XSD.decimal): "number",
    str(XSD.float): "number",
    str(XSD.double): "number",
    str(XSD.boolean): "boolean",
    str(XSD.date): "date",
    str(XSD.dateTime): "datetime",
}

OSSIE_VALUE = {
    "string": "String",
    "integer": "Integer",
    "number": "Decimal",
    "boolean": "Boolean",
    "date": "Date",
    "datetime": "DateTime",
}


@dataclass
class TypeDef:
    iri: str
    name: str
    description: str
    parents: list[str] = field(default_factory=list)
    props: dict[str, str] = field(default_factory=dict)
    key: list[str] = field(default_factory=list)


@dataclass
class LinkDef:
    iri: str
    name: str
    source: str
    target: str
    description: str
    cardinality: str
    required: bool
    inverse: str


@dataclass
class Projection:
    title: str
    types: list[TypeDef]
    links: list[LinkDef]
    prefixes: dict[str, str]


def local_name(iri: str) -> str:
    raw = iri.rstrip("/#")
    piece = raw.rsplit("#", 1)[-1].rsplit("/", 1)[-1]
    chars = []
    for ch in piece:
        chars.append(ch if ch.isalnum() or ch == "_" else "_")
    name = "".join(chars).strip("_")
    if not name or name[0].isdigit():
        name = "T_" + name
    return name


def unique(name: str, taken: set[str]) -> str:
    if name not in taken:
        taken.add(name)
        return name
    n = 2
    while f"{name}_{n}" in taken:
        n += 1
    chosen = f"{name}_{n}"
    taken.add(chosen)
    return chosen


def literal(graph: Graph, subject, *predicates) -> str:
    for pred in predicates:
        values = sorted(str(v) for v in graph.objects(subject, pred))
        if values:
            return " ".join(values[0].split())
    return ""


def named(node) -> str | None:
    return str(node) if isinstance(node, URIRef) else None


def load_graph(paths: list[Path]) -> Graph:
    graph = Graph()
    for path in paths:
        graph.parse(path)
    return graph


def project(graph: Graph) -> Projection:
    classes = {
        str(s)
        for s in graph.subjects(RDF.type, OWL.Class)
        if isinstance(s, URIRef) and str(s) not in {str(OWL.Thing), str(OWL.Nothing)}
    }
    # A SKOS concept whose defining class was not asserted still becomes a type.
    for concept in graph.subjects(RDF.type, SKOS.Concept):
        if isinstance(concept, URIRef):
            classes.add(str(concept))

    taken: set[str] = set()
    by_iri: dict[str, TypeDef] = {}
    for iri in sorted(classes):
        name = unique(local_name(iri), taken)
        description = literal(graph, URIRef(iri), SKOS.definition, RDFS.comment, SKOS.prefLabel, RDFS.label)
        parents = []
        for parent in graph.objects(URIRef(iri), RDFS.subClassOf):
            parent_iri = named(parent)
            if parent_iri and parent_iri in classes:
                parents.append(parent_iri)
        by_iri[iri] = TypeDef(iri, name, description, parents)

    def prop_name(iri: str) -> str:
        return local_name(iri)

    data_props = {str(s) for s in graph.subjects(RDF.type, OWL.DatatypeProperty) if isinstance(s, URIRef)}
    object_props = {str(s) for s in graph.subjects(RDF.type, OWL.ObjectProperty) if isinstance(s, URIRef)}
    functional = {str(s) for s in graph.subjects(RDF.type, OWL.FunctionalProperty) if isinstance(s, URIRef)}

    required_paths: set[tuple[str, str]] = set()
    max_one: set[tuple[str, str]] = set()
    for shape in graph.subjects(RDF.type, SH.NodeShape):
        targets = [named(t) for t in graph.objects(shape, SH.targetClass)]
        targets = [t for t in targets if t]
        for prop in graph.objects(shape, SH.property):
            path = named(next(graph.objects(prop, SH.path), None))
            if path is None:
                continue
            minimum = next(graph.objects(prop, SH.minCount), None)
            maximum = next(graph.objects(prop, SH.maxCount), None)
            for target in targets:
                if minimum is not None and int(minimum) >= 1:
                    required_paths.add((target, path))
                if maximum is not None and int(maximum) <= 1:
                    max_one.add((target, path))

    for iri in sorted(data_props):
        node = URIRef(iri)
        domains = [named(d) for d in graph.objects(node, RDFS.domain)]
        domains = [d for d in domains if d in by_iri]
        ranges = [named(r) for r in graph.objects(node, RDFS.range)]
        foundry_type = XSD_TYPES.get(ranges[0], "string") if ranges else "string"
        column = prop_name(iri)
        identifying = iri in functional and (
            column.lower() in {"id", "identifier", "code"} or column.lower().endswith("_id")
        )
        for domain in domains:
            owner = by_iri[domain]
            key = column
            n = 2
            while key in owner.props:
                key = f"{column}_{n}"
                n += 1
            owner.props[key] = foundry_type
            if identifying and key not in owner.key:
                owner.key.append(key)

    link_names: set[str] = set()
    links: list[LinkDef] = []
    inverses = {}
    for iri in object_props:
        other = named(next(graph.objects(URIRef(iri), OWL.inverseOf), None))
        if other:
            inverses[iri] = other
    for iri in sorted(object_props):
        node = URIRef(iri)
        domains = [d for d in (named(x) for x in graph.objects(node, RDFS.domain)) if d in by_iri]
        ranges = [r for r in (named(x) for x in graph.objects(node, RDFS.range)) if r in by_iri]
        description = literal(graph, node, SKOS.definition, RDFS.comment, RDFS.label)
        base = prop_name(iri)
        for domain in domains:
            for target in ranges:
                name = unique(base if len(domains) * len(ranges) == 1 else f"{base}_{by_iri[target].name}", link_names)
                one = iri in functional or (domain, iri) in max_one
                inverse = inverses.get(iri, "")
                inverse_name = local_name(inverse) if inverse in object_props else ""
                links.append(
                    LinkDef(
                        iri,
                        name,
                        by_iri[domain].name,
                        by_iri[target].name,
                        description,
                        "one" if one else "many",
                        (domain, iri) in required_paths,
                        inverse_name,
                    )
                )

    # Parent IRIs become the names assigned above.
    for item in by_iri.values():
        item.parents = [by_iri[parent].name for parent in item.parents if parent in by_iri]

    title = "Imported"
    for ont in graph.subjects(RDF.type, OWL.Ontology):
        label = literal(graph, ont, RDFS.label, SKOS.prefLabel)
        if label:
            title = label
            break
    prefixes = {"owl": str(OWL), "skos": str(SKOS), "sh": str(SH)}
    return Projection(title, list(by_iri.values()), links, prefixes)


def qname(iri: str, prefixes: dict[str, str]) -> str:
    for prefix, base in prefixes.items():
        if iri.startswith(base):
            return f"{prefix}:{iri[len(base):]}"
    return iri


def yaml_quote(value: str) -> str:
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"') + '"'


def ossie_yaml(projected: Projection) -> str:
    lines = [
        "name: " + yaml_quote(local_name(projected.title) if projected.title != "Imported" else "Imported"),
        "description: " + yaml_quote(
            "Projected from OWL through Apache Ossie. Classes are entity types. "
            "Datatype properties are relationships to a built-in value. "
            "Object properties are relationships between entity types."
        ),
        "prefixes:",
    ]
    for prefix, iri in sorted(projected.prefixes.items()):
        lines.append(f"  {prefix}: {yaml_quote(iri)}")
    lines.append("concepts:")
    for item in projected.types:
        lines.append(f"  - name: {item.name}")
        lines.append("    type: EntityType")
        lines.append(f"    iri: {yaml_quote(item.iri)}")
        if item.description:
            lines.append(f"    description: {yaml_quote(item.description)}")
        if item.parents:
            lines.append("    extends: [" + ", ".join(item.parents) + "]")
        if item.key:
            lines.append("    identify_by: [" + ", ".join(item.key) + "]")
        relations = [link for link in projected.links if link.source == item.name]
        data_rels = list(item.props.items())
        if relations or data_rels:
            lines.append("    relationships:")
            for prop, kind in data_rels:
                value = OSSIE_VALUE.get(kind, "String")
                lines.append(f"      - name: {prop}")
                lines.append("        roles:")
                lines.append(f"          - concept: {value}")
                lines.append("        multiplicity: " + ("OneToOne" if prop in item.key else "ManyToOne"))
                lines.append(f"        verbalizes: [{yaml_quote('{' + item.name + '} has ' + prop + ' {' + value + '}')}]")
            for link in relations:
                lines.append(f"      - name: {link.name}")
                lines.append(f"        iri: {yaml_quote(link.iri)}")
                if link.description:
                    lines.append(f"        description: {yaml_quote(link.description)}")
                lines.append("        roles:")
                lines.append(f"          - concept: {link.target}")
                lines.append("        multiplicity: " + ("OneToOne" if link.cardinality == "one" else "ManyToOne"))
                lines.append(
                    "        verbalizes: ["
                    + yaml_quote("{" + link.source + "} " + link.name + " {" + link.target + "}")
                    + "]"
                )
    lines.append("")
    return "\n".join(lines)


def toml_quote(value: str) -> str:
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"') + '"'


def foundry_toml(projected: Projection) -> str:
    lines = [
        "# Projected from OWL through Apache Ossie.",
        "# A class is a type, a datatype property a prop, an object property a link.",
        "# SKOS text is the description. SHACL minCount >= 1 sets required.",
        "# The triples are what the file asserts. Entailment is not re-run.",
        'version = "imported"',
        "",
    ]
    for item in projected.types:
        lines.append(f"[types.{item.name}]")
        description = item.description
        if item.parents:
            parent = "Subtype of " + ", ".join(item.parents) + "."
            description = (description + " " + parent).strip()
        lines.append(f"description = {toml_quote(description)}")
        if item.props:
            body = ", ".join(f"{name} = {toml_quote(kind)}" for name, kind in item.props.items())
            lines.append(f"props = {{ {body} }}")
        if item.key:
            keys = ", ".join(toml_quote(key) for key in item.key)
            lines.append(f"key = [{keys}]")
            idents = ", ".join(f"{key} = {toml_quote('code')}" for key in item.key)
            lines.append(f"identifiers = {{ {idents} }}")
        lines.append("")
    for link in projected.links:
        lines.append(f"[links.{link.name}]")
        lines.append(f"description = {toml_quote(link.description)}")
        lines.append(f"from = {toml_quote(link.source)}")
        lines.append(f"to = {toml_quote(link.target)}")
        lines.append(f"cardinality = {toml_quote(link.cardinality)}")
        if link.required:
            lines.append("required = true")
        if link.inverse:
            lines.append(f"inverse_of = {toml_quote(link.inverse)}")
        lines.append("")
    return "\n".join(lines)


def write_projection(paths: list[Path], out: Path) -> Projection:
    projected = project(load_graph(paths))
    out.mkdir(parents=True, exist_ok=True)
    (out / "ontology.ossie.yaml").write_text(ossie_yaml(projected), encoding="utf-8")
    (out / "ontology.toml").write_text(foundry_toml(projected), encoding="utf-8")
    return projected


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Project OWL into Apache Ossie and Foundry ontology.toml.")
    parser.add_argument("owl", nargs="+", type=Path, help="RDF/XML, Turtle, or N-Triples. Manchester syntax is not read.")
    parser.add_argument("--out", type=Path, required=True, help="Directory for ontology.ossie.yaml and ontology.toml.")
    args = parser.parse_args(argv)
    missing = [str(path) for path in args.owl if not path.is_file()]
    if missing:
        print("import-owl: not a file: " + ", ".join(missing), file=sys.stderr)
        return 1
    projected = write_projection(args.owl, args.out)
    print(
        f"import-owl: {len(projected.types)} types, {len(projected.links)} links"
        f" -> {args.out / 'ontology.ossie.yaml'} and {args.out / 'ontology.toml'}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
