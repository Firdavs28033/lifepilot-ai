"""Domain modules of the modular monolith.

Each future domain (identity, planner, tasks, goals, habits, journal, ...)
gets its own sub-package with ``models``, ``schemas``, ``service`` and
``router`` modules. Modules talk to each other only through their service
layer, never through another module's ORM models.

Phase 01 intentionally contains no domain modules.
"""
