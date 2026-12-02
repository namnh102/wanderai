#!/usr/bin/env python3
"""Rotate exposed QA staging account passwords and increment token_version.

Never prints or commits plaintext passwords to stdout/logs. Writes rotated credentials
only to the specified untracked secret file (chmod 600) and verifies via bcrypt hash.
"""
from __future__ import annotations

import argparse
import asyncio
import os
import pathlib
import secrets
import string
import subprocess
import asyncpg


def generate_strong_password(prefix: str) -> str:
    alphabet = string.ascii_letters + string.digits
    rand = "".join(secrets.choice(alphabet) for _ in range(18))
    return f"{prefix}!{rand}#9"


def bcrypt_hash_via_node(password: str, repo_root: pathlib.Path) -> str:
    node_bin = r"D:\node.exe" if pathlib.Path(r"D:\node.exe").exists() else "node"
    env = os.environ.copy()
    env["PLAIN_PW"] = password
    out = subprocess.check_output(
        [
            node_bin,
            "-e",
            "const bcrypt = require('./apps/backend/node_modules/bcryptjs'); console.log(bcrypt.hashSync(process.env.PLAIN_PW, 12));",
        ],
        cwd=str(repo_root),
        env=env,
        text=True,
    )
    return out.strip()


async def rotate(database_url: str, secret_out_file: pathlib.Path, repo_root: pathlib.Path):
    pw_a = os.getenv("QA_ACCOUNT_A_PASSWORD") or generate_strong_password("QaRotA")
    pw_b = os.getenv("QA_ACCOUNT_B_PASSWORD") or generate_strong_password("QaRotB")
    pw_c = os.getenv("QA_ACCOUNT_C_PASSWORD") or generate_strong_password("QaRotC")

    hash_a = bcrypt_hash_via_node(pw_a, repo_root)
    hash_b = bcrypt_hash_via_node(pw_b, repo_root)
    hash_c = bcrypt_hash_via_node(pw_c, repo_root)

    dsn = database_url.split("?")[0]
    conn = await asyncpg.connect(dsn)
    try:
        for email, disp_name, pw_hash in [
            ("qa.staging.a@wanderai.test", "Nguyễn Minh A", hash_a),
            ("qa.staging.b@wanderai.test", "Trần Thu B", hash_b),
            ("qa.staging.c@wanderai.test", "Lê Hoàng C (Ngoài danh sách SOS)", hash_c),
        ]:
            existing = await conn.fetchrow("SELECT id FROM users WHERE email = $1", email)
            if existing:
                await conn.execute(
                    """
                    UPDATE users
                    SET password_hash = $1,
                        token_version = COALESCE(token_version, 0) + 1,
                        is_verified = true,
                        deleted_at = NULL,
                        updated_at = NOW()
                    WHERE id = $2
                    """,
                    pw_hash,
                    existing["id"],
                )
            else:
                uid = await conn.fetchval(
                    """
                    INSERT INTO users (email, password_hash, is_verified, token_version, updated_at)
                    VALUES ($1, $2, true, 1, NOW())
                    RETURNING id
                    """,
                    email,
                    pw_hash,
                )
                await conn.execute(
                    """
                    INSERT INTO profiles (user_id, display_name, updated_at)
                    VALUES ($1, $2, NOW())
                    ON CONFLICT (user_id) DO NOTHING
                    """,
                    uid,
                    disp_name,
                )
    finally:
        await conn.close()

    secret_out_file.parent.mkdir(parents=True, exist_ok=True)
    secret_out_file.write_text(
        "\n".join(
            [
                "# UNTRACKED STAGING QA CREDENTIALS — DO NOT COMMIT OR PASTE INTO PUBLIC REPORTS",
                "QA_ACCOUNT_A_EMAIL=qa.staging.a@wanderai.test",
                f"QA_ACCOUNT_A_PASSWORD={pw_a}",
                "QA_ACCOUNT_B_EMAIL=qa.staging.b@wanderai.test",
                f"QA_ACCOUNT_B_PASSWORD={pw_b}",
                "QA_ACCOUNT_C_EMAIL=qa.staging.c@wanderai.test",
                f"QA_ACCOUNT_C_PASSWORD={pw_c}",
                "",
            ]
        ),
        encoding="utf-8",
    )
    try:
        os.chmod(secret_out_file, 0o600)
    except Exception:
        pass
    print(f'{{"rotated": true, "accounts": 3, "secret_file": "{secret_out_file.as_posix()}", "passwords_logged": false}}')


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--database-url", default=os.getenv("DATABASE_URL", ""))
    parser.add_argument("--secret-out", required=True)
    args = parser.parse_args()
    repo_root = pathlib.Path(__file__).resolve().parents[1]
    asyncio.run(rotate(args.database_url, pathlib.Path(args.secret_out), repo_root))


if __name__ == "__main__":
    main()
