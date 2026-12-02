#!/usr/bin/env python3
"""Idempotently apply Hạ Long Operational Batch-1 (5 priority POIs) to PostgreSQL staging/runtime DB.

Leaves frozen scientific benchmark files (gomate_places_freeze_v2.json) untouched while enriching
runtime/staging PostgreSQL `places` + `place_sources` with verified street addresses, schedules,
and official provenance (keeping unverified fields null). Second pass guarantees 0 mutations.
"""
from __future__ import annotations

import argparse
import asyncio
import json
import pathlib
import uuid
from typing import Any, Dict

import asyncpg

REPO_ROOT = pathlib.Path(__file__).resolve().parents[1]
DEFAULT_MANIFEST = REPO_ROOT / "data" / "enrichment" / "halong_operational_batch1_5pois_v1.json"


async def count_halong_coverage(conn: asyncpg.Connection) -> Dict[str, int]:
    rows = await conn.fetch(
        """
        SELECT p.id, p.name, p.opening_hours,
               (SELECT json_agg(ps.raw_data) FROM place_sources ps WHERE ps.place_id = p.id) AS raws
        FROM places p
        JOIN destinations d ON d.id = p.destination_id
        WHERE p.deleted_at IS NULL AND d.slug = 'ha-long'
          AND EXISTS (SELECT 1 FROM place_sources ps WHERE ps.place_id = p.id)
        """
    )
    with_street = 0
    with_hours = 0
    for r in rows:
        has_s = False
        has_h = bool(r["opening_hours"] and str(r["opening_hours"]).strip())
        raws_list = json.loads(r["raws"]) if isinstance(r["raws"], str) else (r["raws"] or [])
        for raw in raws_list:
            obj = json.loads(raw) if isinstance(raw, str) else (raw or {})
            tags = obj.get("tags", obj) if isinstance(obj, dict) else {}
            if isinstance(tags, dict):
                if tags.get("addr:street") or tags.get("addr:full"):
                    has_s = True
                if tags.get("opening_hours"):
                    has_h = True
        if has_s:
            with_street += 1
        if has_h:
            with_hours += 1
    return {
        "verified_halong_pois": len(rows),
        "with_street_address": with_street,
        "with_opening_hours": with_hours,
    }


async def apply_manifest(database_url: str, manifest_path: pathlib.Path) -> Dict[str, Any]:
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    dsn = database_url.split("?")[0]
    conn = await asyncpg.connect(dsn)
    try:
        before_counts = await count_halong_coverage(conn)
        dest_row = await conn.fetchrow("SELECT id FROM destinations WHERE slug = 'ha-long' LIMIT 1")
        if not dest_row:
            raise RuntimeError("Destination 'ha-long' not found in database.")
        dest_id = dest_row["id"]

        cat_row = await conn.fetchrow(
            "SELECT category_id FROM places WHERE id = '65562a67-84ff-44a0-990d-31917a2a9bd0'::uuid LIMIT 1"
        )
        cat_id = cat_row["category_id"] if cat_row else None

        mutations = 0
        per_item = []

        for item in manifest["items"]:
            target_ids = [item["place_id"]] + list(item.get("companion_place_ids") or [])
            item_mut = 0

            if item.get("is_new_staging_record"):
                pid_uuid = uuid.UUID(item["place_id"])
                existing = await conn.fetchrow(
                    "SELECT id, name, name_en, description, opening_hours FROM places WHERE id = $1",
                    pid_uuid,
                )
                addr_display = ", ".join(
                    p for p in [
                        item["osm_tags_patch"].get("addr:street"),
                        item["osm_tags_patch"].get("addr:suburb"),
                        item["osm_tags_patch"].get("addr:city"),
                    ] if p
                )
                if not existing:
                    await conn.execute(
                        """
                        INSERT INTO places (
                            id, destination_id, category_id, name, name_en, description,
                            address, latitude, longitude, opening_hours, images, review_count,
                            created_at, updated_at
                        ) VALUES (
                            $1, $2, $3, $4, $5, $6,
                            $7, $8, $9, $10, '{}'::text[], 0,
                            NOW(), NOW()
                        )
                        """,
                        pid_uuid,
                        dest_id,
                        cat_id,
                        item["name"],
                        item.get("name_en"),
                        item.get("description"),
                        addr_display,
                        float(item["latitude"]),
                        float(item["longitude"]),
                        item.get("opening_hours"),
                    )
                    item_mut += 1
                    mutations += 1
                else:
                    if (
                        existing["name"] != item["name"]
                        or existing["name_en"] != item.get("name_en")
                        or existing["description"] != item.get("description")
                        or existing["opening_hours"] != item.get("opening_hours")
                    ):
                        await conn.execute(
                            """
                            UPDATE places
                            SET name = $2, name_en = $3, description = $4, opening_hours = $5, updated_at = NOW()
                            WHERE id = $1
                            """,
                            pid_uuid,
                            item["name"],
                            item.get("name_en"),
                            item.get("description"),
                            item.get("opening_hours"),
                        )
                        item_mut += 1
                        mutations += 1

                # Ensure OSM place_source exists on new staging record
                osm_sid = item["osm_source_id"]
                osm_ps = await conn.fetchrow(
                    "SELECT id, raw_data FROM place_sources WHERE place_id = $1 AND source_name = 'osm'",
                    pid_uuid,
                )
                desired_osm_raw = {
                    "tags": item["osm_tags_patch"],
                    "osm_base": "2026-12-02T00:00:00Z",
                    "checked_date": manifest["checked_date"],
                }
                if not osm_ps:
                    ps_uuid = uuid.uuid5(uuid.NAMESPACE_URL, f"gomate:osm:{item['place_id']}:{osm_sid}")
                    await conn.execute(
                        """
                        INSERT INTO place_sources (
                            id, place_id, source_name, source_id, raw_name,
                            latitude, longitude, raw_data, confidence_score, created_at
                        ) VALUES ($1, $2, 'osm', $3, $4, $5, $6, $7::jsonb, 1.0, NOW())
                        """,
                        ps_uuid,
                        pid_uuid,
                        osm_sid,
                        item["name"],
                        float(item["latitude"]),
                        float(item["longitude"]),
                        json.dumps(desired_osm_raw, ensure_ascii=False),
                    )
                    item_mut += 1
                    mutations += 1

            for tid in target_ids:
                pid_uuid = uuid.UUID(tid)
                p_row = await conn.fetchrow(
                    "SELECT id, name, name_en, opening_hours, latitude, longitude FROM places WHERE id = $1",
                    pid_uuid,
                )
                if not p_row:
                    continue

                desired_name_en = p_row["name_en"] or item.get("name_en")
                desired_hours = item.get("opening_hours")
                if p_row["name_en"] != desired_name_en or p_row["opening_hours"] != desired_hours:
                    await conn.execute(
                        """
                        UPDATE places
                        SET name_en = $2, opening_hours = $3, updated_at = NOW()
                        WHERE id = $1
                        """,
                        pid_uuid,
                        desired_name_en,
                        desired_hours,
                    )
                    item_mut += 1
                    mutations += 1

                # Patch OSM raw_data tags idempotently
                osm_row = await conn.fetchrow(
                    "SELECT id, raw_data FROM place_sources WHERE place_id = $1 AND source_name = 'osm'",
                    pid_uuid,
                )
                if osm_row:
                    cur_raw = (
                        json.loads(osm_row["raw_data"])
                        if isinstance(osm_row["raw_data"], str)
                        else dict(osm_row["raw_data"] or {})
                    )
                    cur_tags = dict(cur_raw.get("tags") or {})
                    changed_tags = False
                    for tk, tv in item["osm_tags_patch"].items():
                        if cur_tags.get(tk) != tv:
                            cur_tags[tk] = tv
                            changed_tags = True
                    if item.get("opening_hours") is None and "opening_hours" not in item["osm_tags_patch"] and "opening_hours" in cur_tags:
                        cur_tags.pop("opening_hours", None)
                        changed_tags = True
                    if changed_tags:
                        cur_raw["tags"] = cur_tags
                        cur_raw["operational_batch1_checked_date"] = manifest["checked_date"]
                        await conn.execute(
                            "UPDATE place_sources SET raw_data = $2::jsonb WHERE id = $1",
                            osm_row["id"],
                            json.dumps(cur_raw, ensure_ascii=False),
                        )
                        item_mut += 1
                        mutations += 1

                # Upsert official provenance source row idempotently
                off = item["official_source"]
                eff_source_id = (
                    off["source_id"]
                    if tid == item["place_id"]
                    else f"{off['source_id']}:{tid[:8]}"
                )
                off_row = await conn.fetchrow(
                    "SELECT id, raw_data FROM place_sources WHERE place_id = $1 AND source_name = $2 AND source_id = $3",
                    pid_uuid,
                    off["source_name"],
                    eff_source_id,
                )
                off_raw = {
                    "url": off["url"],
                    "corroborating_urls": off["corroborating_urls"],
                    "license": off["license"],
                    "attribution": off["attribution"],
                    "checked_date": manifest["checked_date"],
                    "added_fields": item["added_fields"],
                    "kept_missing_fields": item["kept_missing_fields"],
                }
                if not off_row:
                    off_uuid = uuid.uuid5(
                        uuid.NAMESPACE_URL,
                        f"gomate:official:{tid}:{off['source_name']}:{eff_source_id}",
                    )
                    await conn.execute(
                        """
                        INSERT INTO place_sources (
                            id, place_id, source_name, source_id, raw_name,
                            latitude, longitude, raw_data, confidence_score, created_at
                        ) VALUES ($1, $2, $3, $4, $5, $6, $7, $8::jsonb, 1.0, NOW())
                        """,
                        off_uuid,
                        pid_uuid,
                        off["source_name"],
                        eff_source_id,
                        off["raw_name"],
                        float(p_row["latitude"]),
                        float(p_row["longitude"]),
                        json.dumps(off_raw, ensure_ascii=False),
                    )
                    item_mut += 1
                    mutations += 1
                else:
                    existing_off_raw = (
                        json.loads(off_row["raw_data"])
                        if isinstance(off_row["raw_data"], str)
                        else dict(off_row["raw_data"] or {})
                    )
                    if existing_off_raw != off_raw:
                        await conn.execute(
                            "UPDATE place_sources SET raw_data = $2::jsonb WHERE id = $1",
                            off_row["id"],
                            json.dumps(off_raw, ensure_ascii=False),
                        )
                        item_mut += 1
                        mutations += 1

            per_item.append({"place_id": item["place_id"], "name": item["name"], "mutations": item_mut})

        after_counts = await count_halong_coverage(conn)
        return {
            "manifest_version": manifest["manifest_version"],
            "checked_date": manifest["checked_date"],
            "total_mutations": mutations,
            "before_counts": before_counts,
            "after_counts": after_counts,
            "items": per_item,
        }
    finally:
        await conn.close()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--database-url",
        default="postgresql://postgres:postgres@127.0.0.1:5433/wanderai_ci_staging_customer",
    )
    parser.add_argument("--manifest", default=str(DEFAULT_MANIFEST))
    args = parser.parse_args()
    result = asyncio.run(apply_manifest(args.database_url, pathlib.Path(args.manifest)))
    print(json.dumps(result, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
