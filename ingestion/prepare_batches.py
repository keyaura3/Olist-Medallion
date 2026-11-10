"""Split the static Olist dataset into incremental "drops" that simulate data
arriving over time, and generate a semi-structured order-events feed.

Input : data/source/*.csv   (the 9 Kaggle files, untouched)
Output: data/landing/batch_01/<table>/<file>
        data/landing/batch_02/<table>/<file>
        ...

Values are copied byte-for-byte as strings (csv module, no pandas) so bronze
really is "exactly as landed".

Usage:
    python ingestion/prepare_batches.py
    python ingestion/prepare_batches.py --cutoffs 2018-05-01 2018-08-01
"""

from __future__ import annotations

import argparse
import bisect
import csv
import json
import random
import sys
import uuid
from collections import Counter
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_CONFIG = ROOT / "ingestion" / "config.yml"

# Olist review comments contain very long multiline fields.
csv.field_size_limit(sys.maxsize)

EVENT_NAMESPACE = uuid.UUID("6f1c2a52-7d0e-4c1b-9a43-0e5b8c1d2f00")

# (source column on orders, event_type)
LIFECYCLE_EVENTS = [
    ("order_purchase_timestamp", "order_placed"),
    ("order_approved_at", "payment_approved"),
    ("order_delivered_carrier_date", "handed_to_carrier"),
    ("order_delivered_customer_date", "delivered"),
]
TERMINAL_STATUSES = {"canceled", "unavailable"}


def batch_name(i: int) -> str:
    return f"batch_{i + 1:02d}"


def read_csv(path: Path) -> tuple[list[str], list[list[str]]]:
    # utf-8-sig strips the BOM some Olist files carry.
    with path.open(newline="", encoding="utf-8-sig") as f:
        reader = csv.reader(f)
        header = next(reader)
        return header, list(reader)


def write_csv(path: Path, header: list[str], rows: list[list[str]]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", newline="", encoding="utf-8") as f:
        writer = csv.writer(f, quoting=csv.QUOTE_MINIMAL, lineterminator="\n")
        writer.writerow(header)
        writer.writerows(rows)


def assign_batch(ts: str, cutoffs: list[str]) -> int:
    # Timestamps are ISO-like ("2017-10-02 10:56:33"), so string compare works.
    # A missing timestamp goes to the first batch.
    return bisect.bisect_right(cutoffs, ts[:10]) if ts else 0


def build_events(order: dict[str, str], rng: random.Random, dup_rate: float) -> list[dict]:
    events = []
    last_ts = None
    for col, event_type in LIFECYCLE_EVENTS:
        ts = order.get(col)
        if ts:
            events.append((event_type, ts))
            last_ts = ts
    if order["order_status"] in TERMINAL_STATUSES and last_ts:
        events.append((f"order_{order['order_status']}", last_ts))

    out = []
    for seq, (event_type, ts) in enumerate(events, start=1):
        evt = {
            "event_id": str(uuid.uuid5(EVENT_NAMESPACE, f"{order['order_id']}|{event_type}")),
            "event_type": event_type,
            "event_ts": ts.replace(" ", "T"),
            "order_id": order["order_id"],
            "source_system": "oms",
            "schema_version": 1,
            "payload": {
                "sequence": seq,
                "order_status_at_extract": order["order_status"],
                "customer_id": order["customer_id"],
                "estimated_delivery": (order.get("order_estimated_delivery_date") or None),
            },
        }
        out.append(evt)
        if rng.random() < dup_rate:  # at-least-once delivery
            out.append(evt)
    return out


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--config", type=Path, default=DEFAULT_CONFIG)
    p.add_argument("--source-dir", type=Path, default=ROOT / "data" / "source")
    p.add_argument("--landing-dir", type=Path, default=ROOT / "data" / "landing")
    p.add_argument("--cutoffs", nargs="*", help="Override batching.cutoffs (YYYY-MM-DD)")
    p.add_argument("--dup-rate", type=float, default=0.01, help="Share of events duplicated")
    p.add_argument("--seed", type=int, default=42)
    args = p.parse_args()

    cfg = yaml.safe_load(args.config.read_text())
    tables = cfg["tables"]
    cutoffs = sorted(args.cutoffs if args.cutoffs else cfg["batching"]["cutoffs"])
    date_col = cfg["batching"]["date_column"]
    n_batches = len(cutoffs) + 1

    missing = [t["file"] for t in tables.values()
               if t["split_by"] != "generated" and not (args.source_dir / t["file"]).exists()]
    if missing:
        sys.exit(f"Missing source files in {args.source_dir}: {missing}\n"
                 f"Run scripts/download_data.sh first.")

    # 1. Orders decide everything else.
    o_cfg = tables["orders"]
    o_header, o_rows = read_csv(args.source_dir / o_cfg["file"])
    idx = {c: i for i, c in enumerate(o_header)}
    order_batch: dict[str, int] = {}
    customer_batch: dict[str, int] = {}
    orders_dicts: list[tuple[int, dict]] = []
    for row in o_rows:
        b = assign_batch(row[idx[date_col]], cutoffs)
        order_batch[row[idx["order_id"]]] = b
        customer_batch[row[idx["customer_id"]]] = b
        orders_dicts.append((b, dict(zip(o_header, row))))

    summary: Counter = Counter()

    # 2. CSV tables.
    for name, t in tables.items():
        if t["split_by"] == "generated":
            continue
        header, rows = read_csv(args.source_dir / t["file"])
        if header != t["columns"]:
            sys.exit(f"{t['file']}: header {header} != config columns {t['columns']}")
        col = {c: i for i, c in enumerate(header)}
        buckets: list[list[list[str]]] = [[] for _ in range(n_batches)]

        for row in rows:
            mode = t["split_by"]
            if mode == "order":
                b = order_batch[row[col["order_id"]]]
            elif mode == "order_id":
                b = order_batch.get(row[col["order_id"]], 0)   # orphans -> batch_01
            elif mode == "customer_id":
                b = customer_batch.get(row[col["customer_id"]], 0)
            elif mode == "none":
                b = 0
            else:
                sys.exit(f"Unknown split_by '{mode}' for {name}")
            buckets[b].append(row)

        for b, bucket in enumerate(buckets):
            if bucket:
                write_csv(args.landing_dir / batch_name(b) / name / t["file"], header, bucket)
                summary[(name, batch_name(b))] = len(bucket)

    # 3. Generated JSON events (newline-delimited).
    rng = random.Random(args.seed)
    ev_cfg = tables["order_events"]
    ev_buckets: list[list[dict]] = [[] for _ in range(n_batches)]
    for b, order in orders_dicts:
        ev_buckets[b].extend(build_events(order, rng, args.dup_rate))
    for b, events in enumerate(ev_buckets):
        if events:
            path = args.landing_dir / batch_name(b) / "order_events" / ev_cfg["file"]
            path.parent.mkdir(parents=True, exist_ok=True)
            with path.open("w", encoding="utf-8") as f:
                for e in events:
                    f.write(json.dumps(e, ensure_ascii=False) + "\n")
            summary[("order_events", batch_name(b))] = len(events)

    # 4. Report.
    print(f"Cutoffs: {cutoffs}  ->  {n_batches} batches in {args.landing_dir}")
    print(f"{'table':<22}" + "".join(f"{batch_name(b):>12}" for b in range(n_batches)))
    for name in tables:
        print(f"{name:<22}" + "".join(f"{summary.get((name, batch_name(b)), 0):>12,}" for b in range(n_batches)))


if __name__ == "__main__":
    main()
