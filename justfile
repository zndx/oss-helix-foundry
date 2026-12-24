# Lab recipes. `setup` is the initial Buena Vista procedure: lattice
# membership, the Helix project and database, and the ontology that
# ends the empty start. Signals Airflow remains the runner for later
# harvest and load flows.

# Join signals-hardware and signals to Buena Vista, then create its ontology.
setup:
    ./scripts/setup-vista.sh
