import importlib.util
import json
from copy import deepcopy
from pathlib import Path
from unittest import TestCase


RENDERER = Path(__file__).resolve().parents[1] / "examples" / "qualified" / "render_check.py"
SPEC = importlib.util.spec_from_file_location("render_check", RENDERER)
render_check = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(render_check)


class QualificationRendererTest(TestCase):
    def setUp(self):
        self.seed = render_check.make_seed("release-records", "wake-check", "example-1", 1764812500)
        self.row = deepcopy(self.seed["put_item"]["Item"])

    def test_seed_matches_worker_identifiers_and_rejects_overwrite(self):
        release = "r-79fc001a4c408c04d60a0027f666cb1aabe857c0c178b7fff17563ba77db3dd8"
        attempt = "a-8a89ee42bd1c38946cada965fb9f160d1f3ee999d0094eebd41cf1c9a6c26d62"
        self.assertEqual(release, self.seed["release_id"])
        self.assertEqual({"S": release}, self.row["release_id"])
        self.assertEqual({"S": attempt}, self.row["current_attempt"])
        self.assertEqual("attribute_not_exists(#project) AND attribute_not_exists(#release)",
                         self.seed["put_item"]["ConditionExpression"])
        admission = json.loads(self.row["admission"]["S"])
        self.assertEqual([{}], admission["grant"]["route"])
        self.assertEqual("", admission["image"])

    def test_cleanup_fences_the_exact_hold_and_advances_the_version(self):
        self.row["progress"]["S"] = json.dumps({
            "stage_index": 0,
            "status": "held",
            "reason": "active policy does not match admission",
        })
        self.row["version"]["N"] = "2"
        clear = render_check.make_clear(self.seed, {"Item": self.row})
        self.assertEqual("SET #version = #version + :one REMOVE #due", clear["UpdateExpression"])
        self.assertEqual("#version = :version AND #attempt = :attempt AND #due = :due",
                         clear["ConditionExpression"])
        self.assertEqual({"N": "2"}, clear["ExpressionAttributeValues"][":version"])
        self.assertEqual(self.row["current_attempt"], clear["ExpressionAttributeValues"][":attempt"])
        self.assertEqual(self.row["next_check_at"], clear["ExpressionAttributeValues"][":due"])
        self.row["version"]["N"] = "1"
        with self.assertRaisesRegex(ValueError, "advanced version"):
            render_check.make_clear(self.seed, {"Item": self.row})
        self.row["admission"]["S"] = "{}"
        with self.assertRaisesRegex(ValueError, "seeded record for admission"):
            render_check.make_clear(self.seed, {"Item": self.row})
