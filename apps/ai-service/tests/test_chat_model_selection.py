"""Regression tests reconciling default model configuration vs live runtime model selection in chat_llm."""
import asyncio
from types import SimpleNamespace
from unittest.mock import MagicMock

from app.config import settings
from app.llm import gemini as legacy_gemini
from app.services.chat_llm import GeminiProvider


def _fake_gemini_response(text: str = "Lịch trình Hạ Long"):
    part = SimpleNamespace(text=text, function_call=None)
    content = SimpleNamespace(parts=[part])
    cand = SimpleNamespace(content=content)
    return SimpleNamespace(candidates=[cand])


def test_chat_llm_uses_default_configured_model_when_no_env_override(monkeypatch):
    monkeypatch.delenv("CHAT_MODEL", raising=False)
    monkeypatch.setattr(settings, "PLANNER_MODEL", "gemini-3.5-flash")
    monkeypatch.setattr(legacy_gemini, "_MODEL", "gemini-3.5-flash")

    captured = {}

    def fake_generate(*, model, contents, config):
        captured["model"] = model
        captured["thinking_config"] = config.thinking_config
        return _fake_gemini_response()

    mock_models = MagicMock()
    mock_models.generate_content.side_effect = fake_generate
    monkeypatch.setattr(legacy_gemini, "_client", SimpleNamespace(models=mock_models))

    provider = GeminiProvider()
    res = asyncio.run(
        provider.chat_with_tools("Xin chào", tools=[], session_id="s-default", user_id="u1")
    )
    assert res["response"] == "Lịch trình Hạ Long"
    assert captured["model"] == "gemini-3.5-flash"
    assert captured["thinking_config"] is not None


def test_chat_llm_honors_planner_model_and_chat_model_override_used_in_live_run(monkeypatch):
    # 1) PLANNER_MODEL override (aligns /chat with /planner when operator switches model)
    monkeypatch.delenv("CHAT_MODEL", raising=False)
    monkeypatch.setattr(settings, "PLANNER_MODEL", "gemini-3-flash-preview")
    monkeypatch.setattr(legacy_gemini, "_MODEL", "gemini-3.5-flash")

    captured = []

    def fake_generate(*, model, contents, config):
        captured.append((model, config.thinking_config))
        return _fake_gemini_response()

    mock_models = MagicMock()
    mock_models.generate_content.side_effect = fake_generate
    monkeypatch.setattr(legacy_gemini, "_client", SimpleNamespace(models=mock_models))

    provider = GeminiProvider()
    asyncio.run(
        provider.chat_with_tools("Đi Hạ Long", tools=[], session_id="s-planner", user_id="u1")
    )
    assert captured[-1][0] == "gemini-3-flash-preview"
    assert captured[-1][1] is not None

    # 2) Explicit CHAT_MODEL takes highest precedence over PLANNER_MODEL
    monkeypatch.setenv("CHAT_MODEL", "gemini-3.5-flash-lite")
    asyncio.run(
        provider.chat_with_tools("Đi Hạ Long", tools=[], session_id="s-chat", user_id="u1")
    )
    assert captured[-1][0] == "gemini-3.5-flash-lite"
    assert captured[-1][1] is not None
