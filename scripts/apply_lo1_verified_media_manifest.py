"""Idempotent PostgreSQL sync for Lô 1 (16 Hạ Long / Đà Nẵng POIs) verified media manifest.

Reads `data/enrichment/lo1_16_poi_verified_manifest_v1.json` and updates `places.images`
and `places.cover_image` for the 16 Lô 1 POIs (including populating `Bánh Xèo Bà Dưỡng`,
retaining verified `Bảo tàng Quảng Ninh` media, and purging disqualified images on
`Ha Long International Cruise Port`, `Chợ Hạ Long II`, and `Động Thiên Cung`).
"""
from __future__ import annotations

import argparse
import asyncio
import json
import os
from pathlib import Path
from typing import Any, Dict, List
from urllib.parse import parse_qsl, urlencode, urlsplit, urlunsplit

import asyncpg

REPO_ROOT = Path(__file__).resolve().parent.parent
DEFAULT_MANIFEST = REPO_ROOT / "data" / "enrichment" / "lo1_16_poi_verified_manifest_v1.json"
BATCH2_MANIFEST = REPO_ROOT / "data" / "enrichment" / "batch2_40_poi_verified_media_manifest_v1.json"
_PRISMA_ONLY_PARAMS = {"schema", "connection_limit", "pool_timeout", "pgbouncer", "sslmode"}


def _strip_prisma_query(dsn: str) -> str:
    parsed = urlsplit(dsn.strip())
    kept = [(k, v) for k, v in parse_qsl(parsed.query, keep_blank_values=True) if k not in _PRISMA_ONLY_PARAMS]
    return urlunsplit((parsed.scheme, parsed.netloc, parsed.path, urlencode(kept), ""))


async def apply_manifest(
    dsn: str,
    manifest_path: Path,
    dry_run: bool = False,
    extra_manifests: List[Path] | None = None,
) -> Dict[str, Any]:
    all_paths = [manifest_path] + list(extra_manifests or [])
    items: List[Dict[str, Any]] = []
    for mp in all_paths:
        payload = json.loads(mp.read_text(encoding="utf-8"))
        items.extend(list(payload.get("items") or []))
    use_no_ssl = "sslmode=disable" in dsn or "@127.0.0.1" in dsn or "@localhost" in dsn
    clean_dsn = _strip_prisma_query(dsn)

    conn = await asyncpg.connect(clean_dsn, ssl=False if use_no_ssl else None)
    try:
        updated: List[Dict[str, Any]] = []
        missing_in_db: List[str] = []

        for item in items:
            place_id = (item.get("place_id") or "").strip()
            if not place_id:
                continue
            row = await conn.fetchrow(
                "SELECT id::text AS id, name, COALESCE(images, ARRAY[]::text[]) AS images, cover_image FROM places WHERE id = $1::uuid",
                place_id,
            )
            if not row:
                missing_in_db.append(place_id)
                continue

            eligible = list(item.get("eligible_images") or [])
            new_images = [
                str(im["image_url"]).strip()
                for im in eligible
                if isinstance(im, dict)
                and isinstance(im.get("image_url"), str)
                and str(im["image_url"]).strip().startswith("https://")
            ]
            new_cover = new_images[0] if new_images else None

            before_images = list(row["images"] or [])
            before_cover = row["cover_image"]

            if not dry_run:
                await conn.execute(
                    """
                    UPDATE places
                    SET images = $2::text[],
                        cover_image = $3,
                        updated_at = NOW()
                    WHERE id = $1::uuid
                    """,
                    place_id,
                    new_images,
                    new_cover,
                )

            updated.append(
                {
                    "place_id": place_id,
                    "name": row["name"],
                    "before_image_count": len(before_images),
                    "after_image_count": len(new_images),
                    "before_cover": before_cover,
                    "after_cover": new_cover,
                    "changed": (before_images != new_images) or (before_cover != new_cover),
                }
            )

        return {
            "manifest": "+".join(mp.name for mp in all_paths),
            "dry_run": dry_run,
            "total_manifest_items": len(items),
            "matched_places": len(updated),
            "changed_places": sum(1 for u in updated if u["changed"]),
            "missing_in_db": missing_in_db,
            "items": updated,
        }
    finally:
        await conn.close()


def main() -> int:
    parser = argparse.ArgumentParser(description="Sync verified POI media manifests (Lô 1 + Batch 2) to PostgreSQL.")
    parser.add_argument("--database-url", default=os.environ.get("DATABASE_URL", ""), help="PostgreSQL DSN")
    parser.add_argument("--manifest", type=Path, default=DEFAULT_MANIFEST, help="Primary verified manifest JSON")
    parser.add_argument("--lo1-only", action="store_true", help="Sync only the primary --manifest without Batch 2")
    parser.add_argument("--dry-run", action="store_true", help="Report changes without mutating PostgreSQL")
    args = parser.parse_args()

    if not args.database_url:
        raise SystemExit("DATABASE_URL or --database-url is required")
    if not args.manifest.is_file():
        raise SystemExit(f"Manifest not found: {args.manifest}")

    extra: List[Path] = []
    if not args.lo1_only and args.manifest.resolve() == DEFAULT_MANIFEST.resolve() and BATCH2_MANIFEST.is_file():
        extra.append(BATCH2_MANIFEST)

    report = asyncio.run(
        apply_manifest(args.database_url, args.manifest, dry_run=args.dry_run, extra_manifests=extra)
    )
    print(json.dumps(report, ensure_ascii=False, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
