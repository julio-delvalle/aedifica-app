"""Offline pin of the GT detector contract (no board, no Roboflow): python3 tools/test_detector_config.py

GT switched from aedifica/13 to aedifica/14 on 2026-11-26. These checks fail if the endpoint, the
served model, the request parameters or the taxonomy change without updating this file, and they
show that a response served by /13 is refused instead of being recorded as /14.
"""
import unittest
import urllib.parse

import roboflow_capture as rc


def response(model_id):
    return {"image": {"width": 1600, "height": 1200}, "resolved_model": {"model_id": model_id},
            "predictions": [{"x": 800, "y": 600, "width": 160, "height": 280, "confidence": 0.9,
                             "class": "3001", "class_id": 1}]}


class DetectorConfig(unittest.TestCase):
    def test_endpoint_and_served_model(self):
        self.assertEqual(rc.ENDPOINT, "https://serverless.roboflow.com/aedifica/14")
        self.assertEqual(rc.SERVED_MODEL_ID, "jdelvallegalileo/aedifica-14-yolo26l-t1")

    def test_request_parameters(self):
        self.assertEqual(rc.PARAMS, {"confidence": "0.5", "overlap": "0.30", "format": "json",
                                     "disable_active_learning": "true"})
        self.assertEqual(urllib.parse.urlencode(rc.PARAMS),
                         "confidence=0.5&overlap=0.30&format=json&disable_active_learning=true")

    def test_taxonomy_unchanged(self):
        self.assertEqual(rc.TAXONOMY, {0: "3003", 1: "3001", 2: "3040"})

    def test_accepts_aedifica14(self):
        w, h, preds = rc.validate(response("jdelvallegalileo/aedifica-14-yolo26l-t1"))
        self.assertEqual((w, h, len(preds)), (1600, 1200, 1))

    def test_refuses_aedifica13_and_lookalikes(self):
        for model_id in ("jdelvallegalileo/aedifica-13-yolo26l-t1", "aedifica/14",
                         "jdelvallegalileo/aedifica-14-yolo26l-t1 ", "jdelvallegalileo/aedifica-140-yolo26l-t1"):
            with self.subTest(model_id=model_id), self.assertRaises(ValueError):
                rc.validate(response(model_id))


if __name__ == "__main__":
    unittest.main()
