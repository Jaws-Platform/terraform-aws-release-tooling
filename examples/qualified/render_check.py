"""Render private AWS CLI inputs for the Worker v0.1.0 qualification check."""

import argparse
import hashlib
import json
import re
from pathlib import Path


MAX_NUMBER = (1 << 63) - 1
HOLD_REASON = "active policy does not match admission"


def digest(value):
    return hashlib.sha256(value.encode("utf-8")).hexdigest()


def make_seed(table, project, request_id, due_at):
    if re.fullmatch(r"[A-Za-z0-9_.-]{3,255}", table) is None:
        raise ValueError("supply the exact DynamoDB release table name")
    if re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]{0,63}", project) is None:
        raise ValueError("supply the exact qualification project name")
    if re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_-]{0,127}", request_id) is None:
        raise ValueError("supply a unique check ID with at most 128 letters, digits, underscores, or hyphens")
    if not 1 <= due_at <= MAX_NUMBER:
        raise ValueError("supply a positive Unix timestamp in seconds")

    release_id = "r-" + digest(project + "\0" + request_id)
    attempt = "a-" + digest(release_id + "\0" + "0")
    admission = {
        "release_id": release_id,
        "project": project,
        "request_id": request_id,
        "repository": "",
        "deployment": "qualification-wake",
        "image": "",
        "policy_revision": "",
        # A runtime policy is JSON. This opaque, NUL-containing preimage can
        # never be a valid policy document, even if a policy row exists.
        "runtime_policy_sha256": digest("wake qualification\0" + release_id),
        "grant": {"pipeline": "", "service": "", "route": [{}]},
    }
    return {
        "release_id": release_id,
        "put_item": {
            "TableName": table,
            "Item": {
                "project": {"S": project},
                "release_id": {"S": release_id},
                "admission": {"S": json.dumps(admission, separators=(",", ":"))},
                "progress": {"S": '{"stage_index":0,"status":"admitted"}'},
                "version": {"N": "1"},
                "current_attempt": {"S": attempt},
                "next_check_at": {"N": str(due_at)},
            },
            "ConditionExpression": "attribute_not_exists(#project) AND attribute_not_exists(#release)",
            "ExpressionAttributeNames": {"#project": "project", "#release": "release_id"},
        },
    }


def make_clear(seed, observed):
    put_item = seed["put_item"]
    seeded = put_item["Item"]
    row = observed["Item"]
    key = {name: seeded[name] for name in ("project", "release_id")}
    for name in (*key, "admission", "current_attempt"):
        if row[name] != seeded[name]:
            raise ValueError(f"readback differs from the seeded record for {name}")
    progress = json.loads(row["progress"]["S"])
    if progress != {"stage_index": 0, "status": "held", "reason": HOLD_REASON}:
        raise ValueError("readback does not show the expected qualification hold")
    version = int(row["version"]["N"])
    if not 1 < version < MAX_NUMBER or not 1 <= int(row["next_check_at"]["N"]) <= MAX_NUMBER:
        raise ValueError("readback must contain the advanced version and a recorded next check")
    return {
        "TableName": put_item["TableName"],
        "Key": key,
        "UpdateExpression": "SET #version = #version + :one REMOVE #due",
        "ConditionExpression": "#version = :version AND #attempt = :attempt AND #due = :due",
        "ExpressionAttributeNames": {
            "#version": "version",
            "#attempt": "current_attempt",
            "#due": "next_check_at",
        },
        "ExpressionAttributeValues": {
            ":one": {"N": "1"},
            ":version": row["version"],
            ":attempt": row["current_attempt"],
            ":due": row["next_check_at"],
        },
        "ReturnValues": "NONE",
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    seed = commands.add_parser("seed", help="render a guarded PutItem envelope")
    seed.add_argument("--table", required=True)
    seed.add_argument("--project", required=True)
    seed.add_argument("--request-id", required=True)
    seed.add_argument("--due-at", type=int, required=True)
    clear = commands.add_parser("clear", help="render a guarded UpdateItem for an observed hold")
    clear.add_argument("--seed", type=Path, required=True)
    clear.add_argument("--observed", type=Path, required=True)
    args = parser.parse_args()
    try:
        if args.command == "seed":
            payload = make_seed(args.table, args.project, args.request_id, args.due_at)
        else:
            payload = make_clear(json.loads(args.seed.read_bytes()), json.loads(args.observed.read_bytes()))
    except (KeyError, OSError, TypeError, ValueError) as error:
        parser.exit(1, f"{error}\n")
    print(json.dumps(payload, indent=2))


if __name__ == "__main__":
    main()
