import logging

from foundry_engine.server import serve

logging.basicConfig(level=logging.INFO, format="%(levelname)s %(name)s: %(message)s")
serve()
