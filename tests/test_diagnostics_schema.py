"""Verify exported report fixtures without requiring a validator dependency."""

from datetime import datetime
import json
from pathlib import Path
import re
import unittest
from uuid import UUID


ROOT = Path(__file__).resolve().parents[1]


class DiagnosticFixtureTests(unittest.TestCase):
    def check_rows(self, rows, schema, checks_schema):
        fields = schema["$defs"]["check"]["properties"]
        self.assertIsInstance(rows, list)
        self.assertGreaterEqual(len(rows), checks_schema.get("minItems", 0))
        self.assertLessEqual(len(rows), checks_schema["maxItems"])
        keys = set()
        for check in rows:
            self.assertEqual(set(check), set(fields))
            for field in ("id", "source"):
                self.assertIsNotNone(re.fullmatch(fields[field]["pattern"], check[field]))
            self.assertIn(check["status"], fields["status"]["enum"])
            self.assertIsInstance(check["summary"], str)
            self.assertGreaterEqual(len(check["summary"]), fields["summary"]["minLength"])
            self.assertLessEqual(len(check["summary"]), fields["summary"]["maxLength"])
            key = (check["id"], check["source"])
            self.assertNotIn(key, keys)
            keys.add(key)

    def check_timestamp(self, value):
        timestamp = datetime.fromisoformat(value.replace("Z", "+00:00"))
        self.assertIsNotNone(timestamp.utcoffset())

    def reports(self, version):
        schema = json.loads((ROOT / f"docs/schema/diagnostics-v{version}.json").read_text())
        fixtures = sorted((ROOT / "tests/fixtures").glob(f"diagnostics-v{version}*.json"))
        self.assertTrue(fixtures)
        for fixture in fixtures:
            with self.subTest(fixture=fixture.name):
                report = json.loads(fixture.read_text())
                self.assertEqual(set(report), set(schema["required"]))
                self.assertEqual(type(report["schema_version"]), int)
                self.assertEqual(report["schema_version"], version)
                yield report, schema

    def test_report_fixtures_match_v1(self):
        for report, schema in self.reports(1):
            self.check_timestamp(report["generated_at"])
            self.check_rows(report["checks"], schema, schema["properties"]["checks"])

    def test_visit_fixtures_match_v2_and_preserve_capture_identity(self):
        for report, schema in self.reports(2):
            capture_schema = schema["$defs"]["capture"]
            properties = capture_schema["properties"]
            capture_list = schema["properties"]["captures"]
            self.assertIsInstance(report["captures"], list)
            self.assertGreaterEqual(len(report["captures"]), capture_list["minItems"])
            self.assertLessEqual(len(report["captures"]), capture_list["maxItems"])
            identities = set()
            for capture in report["captures"]:
                self.assertEqual(set(capture), set(capture_schema["required"]))
                identity = UUID(capture["capture_id"])
                self.assertEqual(str(identity), capture["capture_id"])
                self.assertNotIn(identity, identities)
                identities.add(identity)
                self.assertIn(capture["phase"], properties["phase"]["enum"])
                self.check_timestamp(capture["generated_at"])
                self.check_rows(capture["checks"], schema, properties["checks"])
