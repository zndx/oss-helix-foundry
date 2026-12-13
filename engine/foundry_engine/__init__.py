"""Helix Foundry's lattice peer.

A hand-rolled gRPC engine. It registers three services on one port: the native
``foundry.engine.FoundryEngine``, the federation ``zndx.engine.v1.Engine``, and
KServe Open Inference Protocol. The protocol bytes come from the vendored
``components/signals-protocol`` tree, not from a published engine package.
"""

__version__ = "0.1.0"
