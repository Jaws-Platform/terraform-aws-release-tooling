from pathlib import Path
import re
import unittest

API = Path(__file__).resolve().parents[1] / "modules/postgresql/api.tf"


def block(kind, name):
    """Returns the text of one resource block of api.tf."""
    text = API.read_text()
    start = text.index(f'resource "{kind}" "{name}" {{')
    depth = 0
    for end in range(start, len(text)):
        depth += {"{": 1, "}": -1}.get(text[end], 0)
        if depth == 0 and text[end] == "}":
            return text[start:end + 1]
    raise AssertionError(f"{kind}.{name} never closes")


class PrivateDeploymentTest(unittest.TestCase):
    def test_the_deployment_follows_the_policy_without_reading_it_back(self):
        deployment = block("aws_api_gateway_deployment", "beacon")
        # AWS returns the policy in its own form during the apply, so a hash of
        # the resource's value changes between the plan and the apply.
        self.assertNotIn("aws_api_gateway_rest_api_policy.private.policy", deployment)
        # A new deployment takes the policy only once the policy is in place.
        depends = re.search(r"depends_on\s*=\s*\[([^\]]*)\]", deployment)
        self.assertIsNotNone(depends)
        self.assertIn("aws_api_gateway_rest_api_policy.private", depends.group(1))


if __name__ == "__main__":
    unittest.main()
