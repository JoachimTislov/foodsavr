"""Offline tests for Remote Config template merge."""

import importlib.util
from pathlib import Path
import unittest

HERE = Path(__file__).resolve().parent


def load():
    spec = importlib.util.spec_from_file_location(
        "publish_remote_config", HERE / "publish_remote_config.py"
    )
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


publish = load()


class MergeParametersTest(unittest.TestCase):
    def test_adds_missing_keys_and_keeps_a_live_kill_switch(self):
        live = {
            "parameters": {
                "module_inventory": {
                    "defaultValue": {"value": "false"},
                    "valueType": "BOOLEAN",
                },
                "other_flag": {
                    "defaultValue": {"value": "keep"},
                    "valueType": "STRING",
                },
            }
        }
        desired = {
            "parameters": {
                "module_inventory": {
                    "defaultValue": {"value": "true"},
                    "valueType": "BOOLEAN",
                    "description": "Inventories",
                },
                "module_shopping_lists": {
                    "defaultValue": {"value": "true"},
                    "valueType": "BOOLEAN",
                },
            }
        }

        merged, added = publish.merge_parameters(live, desired)

        self.assertEqual(added, ["module_shopping_lists"])
        self.assertEqual(
            merged["parameters"]["module_inventory"]["defaultValue"]["value"],
            "false",
        )
        self.assertNotIn("description", merged["parameters"]["module_inventory"])
        self.assertEqual(
            merged["parameters"]["module_shopping_lists"]["defaultValue"]["value"],
            "true",
        )
        self.assertIn("other_flag", merged["parameters"])

    def test_a_grouped_live_key_is_not_added_again(self):
        live = {
            "parameterGroups": {
                "modules": {
                    "parameters": {
                        "module_inventory": {
                            "defaultValue": {"value": "false"},
                            "valueType": "BOOLEAN",
                        }
                    }
                }
            }
        }
        desired = {
            "parameters": {
                "module_inventory": {
                    "defaultValue": {"value": "true"},
                    "valueType": "BOOLEAN",
                },
                "module_activity": {
                    "defaultValue": {"value": "true"},
                    "valueType": "BOOLEAN",
                },
            }
        }

        merged, added = publish.merge_parameters(live, desired)

        self.assertEqual(added, ["module_activity"])
        self.assertNotIn("module_inventory", merged["parameters"])
        self.assertEqual(
            merged["parameterGroups"]["modules"]["parameters"]["module_inventory"][
                "defaultValue"
            ]["value"],
            "false",
        )

    def test_an_empty_live_template_takes_every_catalog_key(self):
        desired = {
            "parameters": {
                "module_activity": {
                    "defaultValue": {"value": "true"},
                    "valueType": "BOOLEAN",
                }
            }
        }

        merged, added = publish.merge_parameters({}, desired)

        self.assertEqual(added, ["module_activity"])
        self.assertEqual(merged["parameters"], desired["parameters"])

    def test_publish_refuses_a_missing_etag(self):
        def refuse_network(*_args, **_kwargs):
            raise AssertionError("publish must not call Remote Config without an ETag")

        original = publish.request
        publish.request = refuse_network
        try:
            with self.assertRaises(publish.ApiError) as raised:
                publish.publish("foodsavr-test", {"parameters": {}}, None)
            self.assertIn("ETag", str(raised.exception))
        finally:
            publish.request = original


if __name__ == "__main__":
    unittest.main()
