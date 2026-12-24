# Lab recipes. `setup` is the initial Buena Vista procedure: lattice
# membership, the Helix project and database, and the ontology that
# ends the empty start. Signals Airflow remains the runner for later
# harvest and load flows.

# Join signals-hardware and signals to Buena Vista, create its ontology,
# and point model calls at the local lattice engine over OIP.
setup:
    ./scripts/setup-vista.sh

# Project a realized OWL file into Apache Ossie and Foundry ontology.toml.
# Pass RDF/XML, Turtle, or N-Triples. SKOS and SHACL in the same graph
# are read as the annotation and constraint faces. Manchester syntax is not.
# Entailment is not re-run: give it the OWL Aegir has already certified.
import-owl OWL OUT:
    uv run --no-project --with rdflib python scripts/import_owl.py {{OWL}} --out {{OUT}}
