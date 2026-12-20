#!/usr/bin/env python3
"""Unit tests for make_manifest.py. Run: python3 base-image/test_make_manifest.py"""
import gzip
import hashlib
import importlib.util
import json
import os
import random
import re
import sys
import tempfile
import unittest

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))


def load_module():
    spec = importlib.util.spec_from_file_location("make_manifest", os.path.join(HERE, "make_manifest.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def sha256_bytes(data):
    return hashlib.sha256(data).hexdigest()


class MakeManifestTests(unittest.TestCase):
    def setUp(self):
        self.mod = load_module()
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        rng = random.Random(1234)
        self.image = rng.randbytes(700 * 1024)  # incompressible so it splits into several parts
        self.template = rng.randbytes(8 * 1024)
        self.image_path = os.path.join(self.tmp.name, "image.img")
        self.template_path = os.path.join(self.tmp.name, "template.img")
        with open(self.image_path, "wb") as f:
            f.write(self.image)
        with open(self.template_path, "wb") as f:
            f.write(self.template)
        self.out = os.path.join(self.tmp.name, "release")

    def run_build(self, **kwargs):
        params = dict(out=self.out, image=self.image_path, template=self.template_path,
                      repo="munnaos/munnaos-images", tag="base-test", image_id="ubuntu-24.04-arm64-desktop-20261220",
                      part_size=200 * 1024)
        params.update(kwargs)
        return self.mod.build(**params)

    def test_parts_manifest_and_sums(self):
        manifest = self.run_build()
        with open(os.path.join(self.out, "manifest.json"), encoding="utf-8") as f:
            on_disk = json.load(f)
        self.assertEqual(on_disk, manifest)

        expected_keys = {"id", "distro", "version", "arch", "compression", "parts",
                         "imageSha256", "imageSize", "overlayDevice", "overlayTemplate"}
        self.assertEqual(set(on_disk), expected_keys)
        self.assertEqual(on_disk["compression"], "gzip")
        self.assertEqual(on_disk["arch"], "arm64")
        self.assertEqual(on_disk["overlayDevice"], "/dev/vdb")
        self.assertEqual(on_disk["imageSha256"], sha256_bytes(self.image))
        self.assertEqual(on_disk["imageSize"], len(self.image))
        self.assertGreaterEqual(len(on_disk["parts"]), 3)

        base_url = "https://github.com/munnaos/munnaos-images/releases/download/base-test"
        joined = b""
        names = []
        for i, part in enumerate(on_disk["parts"]):
            name = f"ubuntu-24.04-arm64-desktop-20261220.img.gz.part-{chr(97 + i // 26)}{chr(97 + i % 26)}"
            names.append(name)
            self.assertEqual(part["url"], f"{base_url}/{name}")
            self.assertLessEqual(part["size"], 200 * 1024)
            path = os.path.join(self.out, name)
            self.assertTrue(os.path.isfile(path), name)
            with open(path, "rb") as f:
                data = f.read()
            self.assertEqual(len(data), part["size"])
            self.assertEqual(sha256_bytes(data), part["sha256"])
            joined += data
        self.assertEqual(gzip.decompress(joined), self.image)
        self.assertRegex(names[0], r"\.img\.gz\.part-aa$")

        tmpl = on_disk["overlayTemplate"]
        self.assertEqual(tmpl["url"], f"{base_url}/overlay-template.img.gz")
        tmpl_path = os.path.join(self.out, "overlay-template.img.gz")
        with open(tmpl_path, "rb") as f:
            tmpl_gz = f.read()
        self.assertEqual(tmpl["size"], len(tmpl_gz))
        self.assertEqual(tmpl["sha256"], sha256_bytes(tmpl_gz))
        self.assertEqual(gzip.decompress(tmpl_gz), self.template)

        # SHA256SUMS covers every release file and every checksum matches.
        sums_path = os.path.join(self.out, "SHA256SUMS")
        self.assertTrue(os.path.isfile(sums_path))
        listed = {}
        with open(sums_path, encoding="utf-8") as f:
            for line in f:
                digest, name = line.strip().split("  ", 1)
                listed[name] = digest
        expected_files = set(names) | {"overlay-template.img.gz", "manifest.json"}
        self.assertEqual(set(listed), expected_files)
        for name, digest in listed.items():
            with open(os.path.join(self.out, name), "rb") as f:
                self.assertEqual(sha256_bytes(f.read()), digest, name)

    def test_single_part_small_image(self):
        manifest = self.run_build(part_size=10 * 1024 * 1024)
        self.assertEqual(len(manifest["parts"]), 1)
        self.assertTrue(manifest["parts"][0]["url"].endswith(".img.gz.part-aa"))

    def test_rejects_bad_inputs(self):
        with self.assertRaises(ValueError):
            self.run_build(repo="not-a-repo")
        with self.assertRaises(ValueError):
            self.run_build(image_id="../evil")
        with self.assertRaises(ValueError):
            self.run_build(tag="")
        with self.assertRaises(ValueError):
            self.run_build(part_size=0)
        empty = os.path.join(self.tmp.name, "empty.img")
        open(empty, "wb").close()
        with self.assertRaises(ValueError):
            self.run_build(image=empty)
        with self.assertRaises(ValueError):
            self.run_build(template=os.path.join(self.tmp.name, "missing.img"))

    def test_removes_stale_parts(self):
        self.run_build()
        stale = os.path.join(self.out, "ubuntu-24.04-arm64-desktop-20261220.img.gz.part-zz")
        with open(stale, "wb") as f:
            f.write(b"old")
        self.run_build(part_size=10 * 1024 * 1024)
        self.assertFalse(os.path.exists(stale))


if __name__ == "__main__":
    unittest.main(verbosity=2)
