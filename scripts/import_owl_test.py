"""The Foundry and Ossie writings of one Kvasir plan."""

from __future__ import annotations

import unittest

from import_owl import foundry_toml, ossie_yaml

PLAN = {
    "tables": [
        {
            "class": "https://signals.zndx.org/sdg#Person",
            "name": "person",
            "label": "Person",
            "columns": [
                {"name": "id", "sql_type": "VARCHAR(255)", "nullable": False, "pk": True},
                {"name": "name", "sql_type": "VARCHAR(255)", "nullable": True, "pk": False, "prop": "https://signals.zndx.org/sdg#name"},
                {"name": "employer", "sql_type": "VARCHAR(255)", "nullable": False, "pk": False, "prop": "https://signals.zndx.org/sdg#employer"},
            ],
            "fks": [
                {
                    "column": "employer",
                    "target_class": "https://signals.zndx.org/sdg#Org",
                    "target_table": "org",
                }
            ],
        },
        {
            "class": "https://signals.zndx.org/sdg#Org",
            "name": "org",
            "columns": [
                {"name": "id", "sql_type": "VARCHAR(255)", "nullable": False, "pk": True},
            ],
            "fks": [],
        },
    ],
    "junctions": [
        {
            "name": "person_knows",
            "subject_table": "person",
            "subject_col": "person_id",
            "target_table": "person",
            "target_col": "known_id",
            "prop": "https://signals.zndx.org/sdg#knows",
        }
    ],
    "underspecified": ["https://signals.zndx.org/sdg#Bare"],
}


class PlanWritingTest(unittest.TestCase):
    def test_foundry_records_follow_the_plan(self) -> None:
        toml = foundry_toml(PLAN)
        self.assertIn("[types.person]", toml)
        self.assertIn('name = "string"', toml)
        self.assertIn("[links.person__employer]", toml)
        self.assertIn('cardinality = "one"', toml)
        self.assertIn("required = true", toml)
        self.assertIn("[links.person_knows]", toml)
        self.assertIn('cardinality = "many"', toml)
        self.assertIn("1 declared classes were not elected", toml)

    def test_ossie_names_the_class_iri(self) -> None:
        text = ossie_yaml(PLAN)
        self.assertIn("type: EntityType", text)
        self.assertIn("https://signals.zndx.org/sdg#Person", text)
        self.assertIn("multiplicity: OneToOne", text)
        self.assertIn("concept: org", text)


if __name__ == "__main__":
    unittest.main()
