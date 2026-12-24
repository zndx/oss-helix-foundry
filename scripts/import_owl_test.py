"""A class, a column, a functional link, SKOS text, and a SHACL minimum."""

from __future__ import annotations

import tempfile
import unittest
from pathlib import Path

from import_owl import project, write_projection
from rdflib import Graph, Literal, Namespace, URIRef
from rdflib.namespace import OWL, RDF, RDFS, SKOS, XSD

SH = Namespace("http://www.w3.org/ns/shacl#")
EX = Namespace("https://example.test/sdg#")


def graph() -> Graph:
    g = Graph()
    g.add((EX.Person, RDF.type, OWL.Class))
    g.add((EX.Person, SKOS.definition, Literal("A human being.")))
    g.add((EX.Person, RDFS.subClassOf, EX.Agent))
    g.add((EX.Agent, RDF.type, OWL.Class))
    g.add((EX.employer, RDF.type, OWL.ObjectProperty))
    g.add((EX.employer, RDF.type, OWL.FunctionalProperty))
    g.add((EX.employer, RDFS.domain, EX.Person))
    g.add((EX.employer, RDFS.range, EX.Org))
    g.add((EX.Org, RDF.type, OWL.Class))
    g.add((EX.name, RDF.type, OWL.DatatypeProperty))
    g.add((EX.name, RDFS.domain, EX.Person))
    g.add((EX.name, RDFS.range, XSD.string))
    shape = URIRef("https://example.test/sdg#PersonShape")
    prop = URIRef("https://example.test/sdg#employerShape")
    g.add((shape, RDF.type, SH.NodeShape))
    g.add((shape, SH.targetClass, EX.Person))
    g.add((shape, SH.property, prop))
    g.add((prop, SH.path, EX.employer))
    g.add((prop, SH.minCount, Literal(1)))
    return g


class ImportOwlTest(unittest.TestCase):
    def test_projects_the_triad_into_foundry_records(self) -> None:
        projected = project(graph())
        person = next(item for item in projected.types if item.name == "Person")
        self.assertEqual(person.description, "A human being.")
        self.assertEqual(person.parents, ["Agent"])
        self.assertEqual(person.props["name"], "string")
        link = next(item for item in projected.links if item.name == "employer")
        self.assertEqual((link.source, link.target, link.cardinality, link.required), ("Person", "Org", "one", True))

    def test_writes_ossie_and_foundry(self) -> None:
        with tempfile.TemporaryDirectory() as raw:
            path = Path(raw) / "mini.ttl"
            graph().serialize(path, format="turtle")
            out = Path(raw) / "out"
            write_projection([path], out)
            ossie = (out / "ontology.ossie.yaml").read_text(encoding="utf-8")
            toml = (out / "ontology.toml").read_text(encoding="utf-8")
        self.assertIn("type: EntityType", ossie)
        self.assertIn("multiplicity: OneToOne", ossie)
        self.assertIn("[types.Person]", toml)
        self.assertIn('cardinality = "one"', toml)
        self.assertIn("required = true", toml)
        self.assertIn("Subtype of Agent.", toml)


if __name__ == "__main__":
    unittest.main()
