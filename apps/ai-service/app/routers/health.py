import os
from fastapi import APIRouter
from app.config import settings

router = APIRouter(tags=["health"])

@router.get("/health")
async def health_check():
    return {
        "status": "ok",
        "version": "1.0.0",
        "service": "gomate-fastapi-ai-service",
        "llm_provider": settings.LLM_PROVIDER,
        "release_pin": {
            "ai_commit": os.getenv("AI_GIT_COMMIT", "staging-g1-g9-0212"),
            "chat_model": os.getenv("CHAT_MODEL", settings.PLANNER_MODEL),
            "planner_model": settings.PLANNER_MODEL,
            "wandy_startup_prewarm": os.getenv("AI_PREWARM_RAG_ON_STARTUP", "true").lower() not in {"0", "false", "no", "off"},
            "day_count_intent_v2": True,
            "youtube_live_configured": bool((os.getenv("YOUTUBE_API_KEY") or "").strip()),
        },
    }
