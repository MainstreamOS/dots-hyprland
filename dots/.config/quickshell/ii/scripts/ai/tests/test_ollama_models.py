"""The local model list names the models Ollama runs on ollama.com, so the
local-only setting can count them as online."""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.dont_write_bytecode = True
SCRIPT = Path(__file__).resolve().parents[1] / "show-installed-ollama-models.sh"
LISTED = """NAME                  ID              SIZE      MODIFIED
llama3.2:3b           a80c4f17acd5    2.0 GB    2 hours ago
gpt-oss:120b-cloud    569662207105    -         3 days ago
my-copy:latest        569662207105    -         1 day ago
"""
REMOTE = {"remote_model": "gpt-oss:120b", "remote_host": "https://ollama.com:443"}
TAGS = {"models": [
    {"name": "llama3.2:3b", "model": "llama3.2:3b", "size": 2019393189},
    {"name": "gpt-oss:120b-cloud", "model": "gpt-oss:120b-cloud", **REMOTE},
    {"name": "my-copy:latest", "model": "my-copy:latest", **REMOTE},
]}
MODELS = ["llama3.2:3b", "gpt-oss:120b-cloud", "my-copy:latest"]


@unittest.skipUnless(shutil.which("jq"), "needs jq")
class OllamaListTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.bin = Path(folder.name)

    def tool(self, name, text):
        path = self.bin / name
        path.write_text(f"#!/bin/sh\n{text}\n")
        path.chmod(0o755)

    def listed(self, curl):
        self.tool("curl", curl)
        env = {**os.environ, "PATH": f"{self.bin}:{os.environ['PATH']}"}
        env.pop("OLLAMA_HOST", None)
        run = subprocess.run(["bash", str(SCRIPT)], env=env, cwd="/", check=True, capture_output=True, text=True)
        return json.loads(run.stdout)

    def test_the_tag_list_names_every_cloud_model_even_one_copied_to_a_plain_name(self):
        self.tool("ollama", f"cat <<'EOF'\n{LISTED}EOF")
        self.assertEqual(self.listed(f"cat <<'EOF'\n{json.dumps(TAGS)}\nEOF"),
                         {"state": "ok", "models": MODELS, "cloud": ["gpt-oss:120b-cloud", "my-copy:latest"]})

    def test_a_tag_list_that_cannot_be_read_still_lists_the_models_and_says_so(self):
        self.tool("ollama", f"cat <<'EOF'\n{LISTED}EOF")
        for curl in ("exit 7", "echo '<html>busy</html>'", "echo '{\"models\": null}'", "echo '[]'"):
            with self.subTest(curl):
                self.assertEqual(self.listed(curl), {"state": "ok", "models": MODELS, "cloud": None})

    def test_a_tag_list_without_remote_models_names_none(self):
        self.tool("ollama", f"cat <<'EOF'\n{LISTED}EOF")
        tags = {"models": [TAGS["models"][0], "not-a-model"]}
        self.assertEqual(self.listed(f"cat <<'EOF'\n{json.dumps(tags)}\nEOF"),
                         {"state": "ok", "models": MODELS, "cloud": []})

    def test_a_server_that_does_not_answer_lists_nothing(self):
        self.tool("ollama", "exit 1")
        self.assertEqual(self.listed("exit 7"), {"state": "stopped", "models": [], "cloud": []})


if __name__ == "__main__":
    unittest.main()
