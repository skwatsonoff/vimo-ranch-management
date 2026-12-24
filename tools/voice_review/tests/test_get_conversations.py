"""The way of a conversation from Firestore to the one who asked for it."""
import json
import os
import pathlib
import shutil
import subprocess
import sys

import pytest

HERE = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(HERE))
import export_conversations  # noqa: E402

VISIT = {"started": "2027-01-01T06:00:00+05:30", "cows": ["Kanmani"], "turns": [{"n": 1, "owner": "Kanmani 5 litre"}]}


class Snap:
    def __init__(self, id, data):
        self.id, self._data = id, data

    def to_dict(self):
        return self._data


class Person:
    def __init__(self, id, visits):
        self.id, self._visits = id, visits

    def collection(self, name):
        assert name == "visits"
        return self

    def stream(self):
        return [Snap(k, v) for k, v in self._visits.items()]


class Db:
    def __init__(self, people):
        self._people = people

    def collection(self, name):
        assert name == "voice_conversations"
        return self

    def list_documents(self):
        return self._people


def test_people_are_numbered_and_visits_in_order():
    visits, broken = export_conversations.collect(Db([
        Person("uid-b", {"20270102T060000Z": {"json": json.dumps(VISIT)}}),
        Person("uid-a", {"20270103T060000Z": {"json": json.dumps(VISIT)}, "20270104T060000Z": {"json": "{broken"}}),
    ]))
    assert [(v["id"], v["person"]) for v in visits] == [("20270102T060000Z", 2), ("20270103T060000Z", 1)]
    assert broken == 1
    assert "uid" not in json.dumps(visits)


def workflow_step(name: str) -> str:
    """The shell lines of a workflow step, as GitHub runs them."""
    text = (HERE.parent.parent / ".github/workflows/voice-recordings-export.yml").read_text(encoding="utf-8")
    lines = text[text.index(f"- name: {name}"):].split("run: |\n", 1)[1].splitlines()
    return "\n".join(line[10:] for line in lines[: next(i for i, l in enumerate(lines) if not l.startswith(" " * 10))])


@pytest.mark.skipif(not all(map(shutil.which, ("openssl", "unzip", "bash"))), reason="needs openssl and unzip")
def test_only_the_one_who_asks_can_open_it(tmp_path):
    """get.sh against a stand-in for GitHub that runs the real encryption step."""
    github = tmp_path / "github"
    (github / "rec").mkdir(parents=True)
    (github / "rec/conversations.json").write_text(json.dumps({"conversations": [VISIT]}))
    (github / "rec/review.md").write_text("# VIMO voice conversations")
    (tmp_path / "encrypt.sh").write_text(workflow_step("Encrypt"))
    fake = tmp_path / "bin/gh"
    fake.parent.mkdir()
    fake.write_text(f"""#!{sys.executable}
import json, os, pathlib, subprocess, sys, zipfile
home = pathlib.Path({str(github)!r}); path = next(a for a in sys.argv[2:] if a.startswith("repos/"))
if path.endswith("/dispatches"):
    asked = json.load(sys.stdin); assert asked["ref"] == "main" and asked["inputs"]["what"] == "conversations"
    (home / "tag").write_text(asked["inputs"]["tag"])
    subprocess.run(["bash", {str(tmp_path / 'encrypt.sh')!r}], check=True, stdout=subprocess.DEVNULL,
        env={{**os.environ, "RUNNER_TEMP": str(home), "PUBLIC_KEY": asked["inputs"]["public_key"]}})
elif "/runs?" in path:
    print(json.dumps({{"workflow_runs": [
        {{"id": 7, "conclusion": "failure", "display_title": "Export voice data recordings"}},
        {{"id": 8, "conclusion": "success", "display_title": "Export voice data conversations " + (home / "tag").read_text()}}]}}))
elif path.endswith("/runs/8/artifacts"):
    print(json.dumps({{"artifacts": [{{"id": 9}}]}}))
elif path.endswith("/artifacts/9/zip"):
    with zipfile.ZipFile(sys.stdout.buffer, "w") as z:
        for f in (home / "out").iterdir(): z.write(f, f.name)
else: sys.exit(1)
""")
    fake.chmod(0o755)
    env = {**os.environ, "PATH": f"{fake.parent}:{os.environ['PATH']}", "VIMO_REVIEW_WAIT": "0"}
    out = tmp_path / "review"
    done = subprocess.run([str(HERE / "get.sh"), str(out)], env=env, capture_output=True, text=True)
    assert done.returncode == 0, done.stderr
    assert done.stdout.strip() == f"{out}/review.md"
    assert json.loads((out / "conversations.json").read_text())["conversations"] == [VISIT]
    sealed = (github / "out/rec.tgz.enc").read_bytes()
    assert sealed.startswith(b"Salted__") and b"Kanmani" not in sealed
    assert not (github / "rec").exists()


def test_never_into_the_public_repository():
    done = subprocess.run([str(HERE / "get.sh"), str(HERE / "tests")], capture_output=True, text=True)
    assert done.returncode == 64
