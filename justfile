# Lab recipes. `setup` is the initial Buena Vista procedure: lattice
# membership, the Helix project and database, and the ontology that
# ends the empty start. Signals Airflow remains the runner for later
# harvest and load flows.

# Join signals-hardware and signals to Buena Vista, create its ontology,
# and point model calls at the local lattice engine over OIP.
setup:
    ./scripts/setup-vista.sh

# Kvasir elects the tables, then this writes Apache Ossie and Foundry ontology.toml.
# The input is the realized Manchester file (.omn, or .owl Kvasir lowers as Manchester).
# Kvasir refuses an inconsistent ontology and writes no plan.
import-owl SOURCE OUT:
    python3 scripts/import_owl.py {{SOURCE}} --out {{OUT}}
