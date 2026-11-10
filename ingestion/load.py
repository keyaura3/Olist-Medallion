"""Metadata-driven loader: local landing files -> Snowflake stage -> RAW (bronze).

For each table in config.yml:
  1. CREATE TABLE IF NOT EXISTS RAW.<table> (all VARCHAR + load metadata)
  2. PUT files to @RAW.LANDING/<table>/<batch>/
  3. COPY INTO RAW.<table> FROM @RAW.LANDING/<table>/
     Snowflake's load metadata skips files it has already loaded, so re-running
     is idempotent and only new files are ingested (incremental by design).
  4. Write one row per file to RAW._LOAD_AUDIT.

Usage:
    python ingestion/load.py --batch batch_01      # initial load
    python ingestion/load.py --batch batch_02      # incremental drop
    python ingestion/load.py --batch all
    python ingestion/load.py --batch batch_01 --dry-run   # print SQL only
    python ingestion/load.py --tables orders order_items --batch batch_02
"""

from __future__ import annotations

import argparse
import os
import sys
import uuid
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_CONFIG = ROOT / "ingestion" / "config.yml"

METADATA_COLUMNS = [
    ("_source_file", "varchar", "metadata$filename"),
    ("_source_row_number", "number", "metadata$file_row_number"),
    ("_loaded_at", "timestamp_ltz", "current_timestamp()"),
]


# ----------------------------------------------------------------------------
# SQL generation (pure functions, easy to test / dry-run)
# ----------------------------------------------------------------------------
def fq(cfg: dict, name: str) -> str:
    t = cfg["target"]
    return f"{t['database']}.{t['schema']}.{name}".upper()


def ddl_setup(cfg: dict) -> list[str]:
    stmts = []
    for ff in cfg["file_formats"].values():
        stmts.append(f"create file format if not exists {fq(cfg, ff['name'])} {ff['ddl']}")
    stmts.append(
        f"create stage if not exists {fq(cfg, cfg['target']['stage'])} "
        f"directory = (enable = true) comment = 'Landing zone for Olist batches'"
    )
    stmts.append(
        f"create table if not exists {fq(cfg, '_LOAD_AUDIT')} ("
        "load_id varchar, table_name varchar, batch varchar, file_name varchar, "
        "status varchar, rows_parsed number, rows_loaded number, errors_seen number, "
        "first_error varchar, loaded_at timestamp_ltz default current_timestamp())"
    )
    return stmts


def ddl_table(cfg: dict, name: str, t: dict) -> str:
    if t["format"] == "json":
        cols = ["payload variant"]
    else:
        cols = [f"{c} varchar" for c in t["columns"]]  # bronze = untyped, as landed
    cols += [f"{c} {typ}" for c, typ, _ in METADATA_COLUMNS]
    return f"create table if not exists {fq(cfg, name)} (\n  " + ",\n  ".join(cols) + "\n)"


def put_sql(cfg: dict, name: str, batch: str, local_dir: Path) -> str:
    # Quote the file URI so paths with spaces work.
    uri = (local_dir.resolve() / "*").as_posix()
    return (f"put 'file://{uri}' @{fq(cfg, cfg['target']['stage'])}/{name}/{batch}/ "
            f"auto_compress = true overwrite = false parallel = 4")


def copy_sql(cfg: dict, name: str, t: dict) -> str:
    ff = cfg["file_formats"][t["format"]]["name"]
    src_cols = ["t.$1"] if t["format"] == "json" else [f"t.${i}" for i in range(1, len(t["columns"]) + 1)]
    tgt_cols = (["payload"] if t["format"] == "json" else list(t["columns"])) + [c for c, _, _ in METADATA_COLUMNS]
    select = ", ".join(src_cols + [expr for _, _, expr in METADATA_COLUMNS])
    return (
        f"copy into {fq(cfg, name)} ({', '.join(tgt_cols)})\n"
        f"from (select {select}\n"
        f"      from @{fq(cfg, cfg['target']['stage'])}/{name}/ t)\n"
        f"file_format = (format_name = '{fq(cfg, ff)}')\n"
        f"on_error = 'abort_statement'"
    )


# ----------------------------------------------------------------------------
# Snowflake connection (key-pair auth)
# ----------------------------------------------------------------------------
def connect(cfg: dict):
    import snowflake.connector
    from cryptography.hazmat.primitives import serialization

    def env(key: str) -> str:
        val = os.environ.get(key)
        if not val:
            sys.exit(f"Missing environment variable {key} (see .env.example)")
        return val

    key_path = Path(env("SNOWFLAKE_PRIVATE_KEY_PATH")).expanduser()
    passphrase = os.environ.get("SNOWFLAKE_PRIVATE_KEY_PASSPHRASE")
    private_key = serialization.load_pem_private_key(
        key_path.read_bytes(), password=passphrase.encode() if passphrase else None
    ).private_bytes(
        encoding=serialization.Encoding.DER,
        format=serialization.PrivateFormat.PKCS8,
        encryption_algorithm=serialization.NoEncryption(),
    )
    t = cfg["target"]
    return snowflake.connector.connect(
        account=env("SNOWFLAKE_ACCOUNT"),
        user=env("SNOWFLAKE_USER"),
        private_key=private_key,
        role=t["role"],
        warehouse=t["warehouse"],
        database=t["database"],
        schema=t["schema"],
        session_parameters={"QUERY_TAG": "olist-ingestion"},
    )


def load_dotenv(path: Path) -> None:
    """Tiny .env reader so we don't need python-dotenv."""
    if not path.exists():
        return
    for line in path.read_text().splitlines():
        line = line.strip()
        if line and not line.startswith("#") and "=" in line:
            k, v = line.split("=", 1)
            os.environ.setdefault(k.strip(), v.strip().strip('"').strip("'"))


# ----------------------------------------------------------------------------
# Main
# ----------------------------------------------------------------------------
def main() -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--config", type=Path, default=DEFAULT_CONFIG)
    p.add_argument("--landing-dir", type=Path, default=ROOT / "data" / "landing")
    p.add_argument("--batch", required=True, help="batch_01, batch_02, ... or 'all'")
    p.add_argument("--tables", nargs="*", help="Subset of tables (default: all in config)")
    p.add_argument("--dry-run", action="store_true", help="Print SQL, don't connect")
    args = p.parse_args()

    load_dotenv(ROOT / ".env")
    cfg = yaml.safe_load(args.config.read_text())
    tables = {k: v for k, v in cfg["tables"].items() if not args.tables or k in args.tables}
    if args.tables and (unknown := set(args.tables) - set(cfg["tables"])):
        sys.exit(f"Unknown tables: {sorted(unknown)}")

    if args.batch == "all":
        batches = sorted(d.name for d in args.landing_dir.glob("batch_*") if d.is_dir())
    else:
        batches = [args.batch]
    if not args.dry_run and not batches:
        sys.exit(f"No batches found in {args.landing_dir}. Run prepare_batches.py first.")

    load_id = str(uuid.uuid4())
    plan: list[tuple[str, str, str | None]] = [("setup", s, None) for s in ddl_setup(cfg)]
    for name, t in tables.items():
        plan.append(("ddl", ddl_table(cfg, name, t), name))
        for b in batches:
            local = args.landing_dir / b / name
            if local.exists() or args.dry_run:
                plan.append(("put", put_sql(cfg, name, b, local), name))
        plan.append(("copy", copy_sql(cfg, name, t), name))

    if args.dry_run:
        for kind, sql, _ in plan:
            print(f"-- [{kind}]\n{sql};\n")
        return

    batch_label = ",".join(batches)
    totals: dict[str, int] = {}
    conn = connect(cfg)
    try:
        cur = conn.cursor()
        for kind, sql, name in plan:
            cur.execute(sql)
            if kind == "put":
                rows = cur.fetchall()
                uploaded = sum(1 for r in rows if str(r[6]).upper() == "UPLOADED")
                print(f"  PUT  {name:<22} {uploaded} uploaded, {len(rows) - uploaded} skipped (already staged)")
            elif kind == "copy":
                cols = [d[0].lower() for d in cur.description]
                rows = [dict(zip(cols, r)) for r in cur.fetchall()]
                if "file" not in cols:  # "Copy executed with 0 files processed."
                    print(f"  COPY {name:<22} no new files")
                    totals[name] = 0
                    continue
                loaded = sum(int(r.get("rows_loaded") or 0) for r in rows)
                totals[name] = loaded
                print(f"  COPY {name:<22} {len(rows)} file(s), {loaded:,} rows")
                cur.executemany(
                    f"insert into {fq(cfg, '_LOAD_AUDIT')} "
                    "(load_id, table_name, batch, file_name, status, rows_parsed, rows_loaded, errors_seen, first_error) "
                    "values (%s, %s, %s, %s, %s, %s, %s, %s, %s)",
                    [(load_id, name, batch_label, r["file"], r["status"], r.get("rows_parsed"),
                      r.get("rows_loaded"), r.get("errors_seen"), r.get("first_error")) for r in rows],
                )
    finally:
        conn.close()

    print(f"\nLoad {load_id} complete: {sum(totals.values()):,} new rows across {len(totals)} tables.")


if __name__ == "__main__":
    main()
