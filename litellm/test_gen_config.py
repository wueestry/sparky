"""Tests for gen-config.py: price matching and generation. Run: make test"""
import importlib.util
import json
import os
import tempfile
import unittest

spec = importlib.util.spec_from_file_location("gen_config", os.path.join(os.path.dirname(os.path.abspath(__file__)), "gen-config.py"))
g = importlib.util.module_from_spec(spec)
spec.loader.exec_module(g)

PRICES = {
    "sample_spec": {"note": "not a model"},
    "dashscope/qwen3.8-flash": {"input_cost_per_token": 1.5e-07, "output_cost_per_token": 4.7e-07, "cache_read_input_token_cost": 1.6e-08},
    "inferenceapis/Qwen/Qwen3.8-Flash": {"input_cost_per_token": 1.5e-07, "output_cost_per_token": 5e-07},
    "cheap/QWEN3.8-flash": {"input_cost_per_token": 1e-07, "output_cost_per_token": 9e-07},
    "free/qwen3.8-flash": {"input_cost_per_token": 0.0, "output_cost_per_token": 0.0},
    "nopricing/qwen3.8-flash": {"mode": "chat"},
    "dashscope/qwen3.8-flash-next-other": {"input_cost_per_token": 1e-09, "output_cost_per_token": 1e-09},
    "dashscope/qwen4-35b-a3b": {"input_cost_per_token": 5.7e-08, "output_cost_per_token": 3.39e-07},
}


def make_tree(root, stacks):
    for stack, (served, port, container) in stacks.items():
        d = os.path.join(root, "models", stack)
        os.makedirs(os.path.join(d, ".generated"))
        with open(os.path.join(d, "docker-compose.yml"), "w") as f:
            f.write(f"services:\n  {stack}:\n    container_name: {container}\n")
        with open(os.path.join(d, ".generated", "compose.env"), "w") as f:
            f.write(f"TF_SERVED_NAME={served}\nTF_PORT={port}\nTF_COMMAND='serve x'\n")
    return os.path.join(root, "models")


class Cheapest(unittest.TestCase):
    def test_cheapest_input_price_any_provider_case_insensitive(self):
        key, entry, n = g.cheapest(PRICES, "qwen3.8-flash")
        self.assertEqual(key, "cheap/QWEN3.8-flash")
        self.assertEqual(n, 3)  # free and unpriced entries are not candidates

    def test_tie_on_input_goes_to_lower_output(self):
        p = {"a/m": {"input_cost_per_token": 1e-7, "output_cost_per_token": 5e-7},
             "b/m": {"input_cost_per_token": 1e-7, "output_cost_per_token": 4e-7}}
        self.assertEqual(g.cheapest(p, "m")[0], "b/m")

    def test_exact_name_only(self):
        self.assertIsNone(g.cheapest(PRICES, "qwen3.8-flash-nex"))
        self.assertIsNone(g.cheapest(PRICES, "qwen3.8"))
        self.assertEqual(g.cheapest(PRICES, "qwen3.8-flash-next-other")[0], "dashscope/qwen3.8-flash-next-other")

    def test_price_format_is_a_plain_decimal(self):
        self.assertEqual(g.fmt_price(5.7e-08), "0.000000057")
        self.assertEqual(g.fmt_price(1e-07), "0.0000001")
        self.assertEqual(g.fmt_price(2), "2.0")


class Generate(unittest.TestCase):
    def gen(self, stacks, overrides, prices=PRICES):
        with tempfile.TemporaryDirectory() as t:
            md = make_tree(t, stacks)
            return g.generate(md, overrides, prices, "general_settings:\n  x: 1\n", "test")

    def test_entry_from_resolver_output(self):
        out = self.gen({"qwen4-35b-a3b": ("Qwen4-35B-FP8", "8891", "qwen4-35b-a3b")}, {"qwen4-35b-a3b": {"name": "qwen4-35b-a3b"}})
        self.assertIn("- model_name: qwen4-35b-a3b", out)
        self.assertIn("model: hosted_vllm/Qwen4-35B-FP8", out)
        self.assertIn("api_base: http://qwen4-35b-a3b:8891/v1", out)
        self.assertIn("input_cost_per_token: 0.000000057", out)
        self.assertIn("# price: dashscope/qwen4-35b-a3b", out)
        self.assertNotIn("cache_read_input_token_cost", out)  # the entry has none
        self.assertTrue(out.rstrip().endswith("x: 1"))

    def test_default_name_is_served_name_lowercased(self):
        out = self.gen({"m": ("Qwen4-35B-A3B", "1", "m")}, {})
        self.assertIn("- model_name: qwen4-35b-a3b", out)

    def test_price_as_maps_an_unmatched_model(self):
        stacks = {"qwen3.8-flash-next": ("Qwen3.8-Flash-Next", "8888", "qwen3.8-flash-next")}
        with self.assertRaises(g.Error) as e:
            self.gen(stacks, {})
        self.assertIn("price_as", str(e.exception))
        out = self.gen(stacks, {"qwen3.8-flash-next": {"price_as": "qwen3.8-flash"}})
        self.assertIn("# price: cheap/QWEN3.8-flash (cheapest of 3)", out)
        self.assertIn("output_cost_per_token: 0.0000009", out)

    def test_price_as_false_means_unpriced(self):
        out = self.gen({"m": ("Whatever", "1", "m")}, {"m": {"price_as": False}})
        self.assertNotIn("model_info", out)
        self.assertIn("deliberately unpriced", out)

    def test_extra_params_and_overridden_api_key(self):
        out = self.gen({"qwen4-35b-a3b": ("Qwen4-35B-FP8", "8891", "qwen4-35b-a3b")},
                       {"qwen4-35b-a3b": {"name": "qwen4-35b-a3b",
                                  "litellm_params": {"api_key": "os.environ/K", "timeout": 1800, "max_tokens": 32768}}})
        self.assertIn("api_key: os.environ/K", out)
        self.assertNotIn("not-needed-local-backend", out)
        self.assertIn("timeout: 1800", out)

    def test_container_name_not_stack_name(self):
        out = self.gen({"qwen4-35b-a3b": ("Qwen4-35B-FP8", "8891", "some-container")}, {"qwen4-35b-a3b": {"name": "qwen4-35b-a3b"}})
        self.assertIn("http://some-container:8891/v1", out)

    def test_missing_resolver_output_is_an_error(self):
        with tempfile.TemporaryDirectory() as t:
            md = make_tree(t, {"a": ("A", "1", "a")})
            os.remove(os.path.join(md, "a", ".generated", "compose.env"))
            with self.assertRaises(g.Error) as e:
                g.generate(md, {}, PRICES, "", "test")
            self.assertIn("make env", str(e.exception))

    def test_unknown_stack_in_models_json_is_an_error(self):
        with self.assertRaises(g.Error):
            self.gen({"a": ("Qwen4-35B-A3B", "1", "a")}, {"typo": {}})

    def test_duplicate_client_names_are_an_error(self):
        with self.assertRaises(g.Error):
            self.gen({"a": ("Qwen4-35B-A3B", "1", "a"), "b": ("qwen4-35b-a3b", "2", "b")}, {})


if __name__ == "__main__":
    unittest.main()
