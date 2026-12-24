# Lab recipes. `setup` is the initial Buena Vista procedure: lattice
# membership, the Helix project and database, and the ontology that
# ends the empty start. Signals Airflow remains the runner for later
# harvest and load flows.

# Join signals-hardware and signals to Buena Vista, create its ontology,
# and point model calls at the local lattice engine over OIP.
setup:
    ./scripts/setup-vista.sh
