import os
import pathlib
import subprocess
from fastapi import APIRouter
from app.config import settings

router = APIRouter(tags=["health"])


def _resolve_ai_commit() -> str:
    try:
        out = subprocess.check_output(
            ["git", "rev-parse", "--short", "HEAD"],
            cwd=str(pathlib.Path(__file__).resolve().parent),
            stderr=subprocess.DEVNULL,
            timeout=1.5,
            text=True,
        ).strip()
        if out:
            return out
    except Exception:
        pass
    return os.getenv("AI_GIT_COMMIT", "staging-g1-g9-0212")


_RUNTIME_AI_COMMIT = _resolve_ai_commit()


@router.get("/health")
async def health_check():
    return {
        "status": "ok",
        "version": "1.0.0",
        "service": "gomate-fastapi-ai-service",
        "llm_provider": settings.LLM_PROVIDER,
        "release_pin": {
            "ai_commit": _RUNTIME_AI_COMMIT,
            "chat_model": os.getenv("CHAT_MODEL", settings.PLANNER_MODEL),
            "planner_model": settings.PLANNER_MODEL,
            "wandy_startup_prewarm": os.getenv("AI_PREWARM_RAG_ON_STARTUP", "true").lower() not in {"0", "false", "no", "off"},
            "day_count_intent_v2": True,
            "youtube_live_configured": bool((os.getenv("YOUTUBE_API_KEY") or "").strip()),
        },
    }
