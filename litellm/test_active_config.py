import importlib.util
import os
import unittest

spec = importlib.util.spec_from_file_location(
    "active_config", os.path.join(os.path.dirname(os.path.abspath(__file__)), "active-config.py"))
a = importlib.util.module_from_spec(spec)
spec.loader.exec_module(a)

CONFIG = """# header

model_list:
  # models/one
  - model_name: one
    litellm_params:
      api_base: http://one:1/v1

  # models/one-more
  - model_name: one-more
    litellm_params:
      api_base: http://one-more:2/v1

# settings
router_settings:
  num_retries: 0
"""


class Active(unittest.TestCase):
    def test_keeps_only_running_engines(self):
        out = a.active(CONFIG, {"one-more", "litellm"})
        self.assertIn("- model_name: one-more", out)
        self.assertNotIn("- model_name: one\n", out)
        self.assertIn("router_settings:\n  num_retries: 0", out)

    def test_all_running_is_unchanged(self):
        self.assertEqual(a.active(CONFIG, {"one", "one-more"}), CONFIG)

    def test_nothing_running(self):
        out = a.active(CONFIG, set())
        self.assertIn("model_list: []\n", out)
        self.assertNotIn("model_name", out)
        self.assertIn("router_settings:", out)


if __name__ == "__main__":
    unittest.main()
