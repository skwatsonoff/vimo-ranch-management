"""Copies the kept conversations with VIMO out of Firestore for the review.

    python export_conversations.py <folder>

Writes <folder>/conversations.json, oldest first. People are numbered, not
named. Prints only counts: this repository is public, so its logs are too.
The workflow encrypts the folder before keeping it.
"""
from __future__ import annotations

import json
import pathlib
import sys

PROJECT = "my-ranch-sync"
FORMAT = "vimo.conversation.v1"


def collect(db) -> tuple[list[dict], int]:
    """All visits, and how many could not be read."""
    visits, broken = [], 0
    # list_documents also names people whose document has only the
    # collection below it.
    people = sorted(db.collection("voice_conversations").list_documents(), key=lambda ref: ref.id)
    for number, person in enumerate(people, start=1):
        for snap in person.collection("visits").stream():
            try:
                visit = json.loads((snap.to_dict() or {})["json"])
                visits.append({**visit, "id": snap.id, "person": number})
            except (KeyError, TypeError, ValueError):
                broken += 1
    visits.sort(key=lambda visit: visit["id"])
    return visits, broken


def main(dest: pathlib.Path) -> None:
    from google.cloud import firestore

    visits, broken = collect(firestore.Client(project=PROJECT))
    dest.mkdir(parents=True, exist_ok=True)
    (dest / "conversations.json").write_text(
        json.dumps({"format": FORMAT, "conversations": visits}, ensure_ascii=False), encoding="utf-8"
    )
    print(f"{len(visits)} conversations of {len({v['person'] for v in visits})} people, {broken} unreadable")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    main(pathlib.Path(sys.argv[1]))
