"""
Lambda #2: AI Idea Generator
---------------------------------
Reads trend summaries from S3, generates new content ideas via Bedrock + LangChain,
and stores the ideas in DynamoDB for downstream consumption.
"""

from __future__ import annotations

import json
import logging
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional

import boto3
from botocore.exceptions import ClientError
from langchain.prompts import ChatPromptTemplate
from langchain_aws.chat_models import ChatBedrock

from .config import (
    AWS_REGION,
    BEDROCK_MODEL_ID,
    IDEAS_TABLE,
    MAX_IDEAS,
    SUMMARY_BUCKET,
    validate_configuration,
)

logger = logging.getLogger(__name__)
logger.setLevel(logging.INFO)

_s3_client = boto3.client("s3", region_name=AWS_REGION)
_dynamodb_resource = boto3.resource("dynamodb", region_name=AWS_REGION)
_bedrock_client = boto3.client("bedrock-runtime", region_name=AWS_REGION)


def handler(event: Dict[str, Any], _context: Any) -> Dict[str, Any]:
    """
    Entry point for Lambda #2.

    Expected event payload example:
    {
        "niche": "fitness",
        "summary_key": "trend-summaries/fitness/20240201T120000Z.json",
        "max_ideas": 5
    }

    When `summary_key` is omitted, the Lambda attempts to resolve the most recent
    summary object for the supplied niche by listing objects under the configured prefix.
    """
    logger.info("AI Idea Generator received event: %s", json.dumps(event or {}))

    validate_configuration()

    event = event or {}
    niche = event.get("niche")
    if not niche or not isinstance(niche, str):
        logger.error("Invalid or missing 'niche' value in event payload.")
        raise ValueError("Event payload must include a non-empty 'niche' string.")

    summary_key = event.get("summary_key")
    max_ideas_override = event.get("max_ideas")

    if not summary_key or not isinstance(summary_key, str):
        logger.error("Invalid or missing 'summary_key' in event payload.")
        raise ValueError("Event payload must include a non-empty 'summary_key' string.")

    try:
        summary_payload = _load_summary_from_s3(summary_key)
    except Exception as exc:  # pylint: disable=broad-exception-caught
        logger.exception("Failed retrieving summary data from S3: %s", exc)
        raise

    ideas = _generate_ideas(
        niche=niche,
        summary=summary_payload,
        max_ideas=max_ideas_override,
    )

    if not ideas:
        logger.error("Model returned no ideas for niche '%s'.", niche)
        raise RuntimeError("AI Idea Generator produced no ideas.")

    try:
        record = _persist_ideas(niche=niche, summary_key=summary_key, ideas=ideas)
    except Exception as exc:  # pylint: disable=broad-exception-caught
        logger.exception("Failed persisting ideas to DynamoDB: %s", exc)
        raise

    response = {
        "message": "Successfully generated and stored AI video ideas.",
        "niche": niche,
        "ideas_count": len(ideas),
        "dynamodb_table": IDEAS_TABLE,
        "summary_s3_key": summary_key,
        "item": record,
    }

    logger.info(
        "Stored %d ideas for niche '%s' in DynamoDB table '%s'.",
        len(ideas),
        niche,
        IDEAS_TABLE,
    )

    return response


def _load_summary_from_s3(summary_key: str) -> Dict[str, Any]:
    """Read the summary JSON payload from S3."""
    logger.info(
        "Loading trend summary from s3://%s/%s.", SUMMARY_BUCKET, summary_key
    )
    try:
        response = _s3_client.get_object(Bucket=SUMMARY_BUCKET, Key=summary_key)
    except ClientError as exc:
        logger.exception(
            "Failed to fetch summary object s3://%s/%s.", SUMMARY_BUCKET, summary_key
        )
        raise exc

    payload = response["Body"].read().decode("utf-8")
    return json.loads(payload)


def _generate_ideas(
    niche: str,
    summary: Dict[str, Any],
    max_ideas: Optional[int] = None,
) -> List[Dict[str, Any]]:
    """Invoke Bedrock via LangChain to generate new video ideas."""
    prompt = _build_prompt_template()
    llm = ChatBedrock(
        client=_bedrock_client,
        model_id=BEDROCK_MODEL_ID,
        model_kwargs={
            "temperature": 0.4,
            "top_p": 0.9,
        },
    )

    summary_text = json.dumps(summary, indent=2, ensure_ascii=False)

    final_max_ideas = _coerce_max_ideas(max_ideas)
    logger.info(
        "Requesting up to %d ideas from model '%s' for niche '%s'.",
        final_max_ideas,
        BEDROCK_MODEL_ID,
        niche,
    )

    messages = prompt.format_messages(
        niche=niche,
        max_ideas=final_max_ideas,
        summary=summary_text,
    )
    completion = llm.invoke(messages)
    raw_output = (
        completion.content
        if hasattr(completion, "content")
        else str(completion)
    )

    logger.debug("Raw model output: %s", raw_output)

    ideas = _parse_model_output(raw_output, final_max_ideas)
    return ideas


def _build_prompt_template() -> ChatPromptTemplate:
    """Build the chat prompt template used for the Bedrock model."""
    system_message = (
        "You are an expert YouTube content strategist. "
        "Given trend analysis data, create concise, actionable video concepts tailored "
        "to the niche. Respond in compact JSON with an 'ideas' array."
    )

    human_template = (
        "Niche: {niche}\n"
        "Maximum ideas requested: {max_ideas}\n\n"
        "Trend analysis summary (JSON):\n"
        "{summary}\n\n"
        "Return JSON following this schema:\n"
        "{{\n"
        '  "ideas": [\n'
        "    {{\n"
        '      "title": "Compelling video title",\n'
        '      "angle": "Unique angle or insight",\n'
        '      "hook": "1-2 sentence hook for intro"\n'
        "    }}\n"
        "  ]\n"
        "}}\n"
        "Do not include extra commentary."
    )

    return ChatPromptTemplate.from_messages(
        [
            ("system", system_message),
            ("human", human_template),
        ]
    )


def _parse_model_output(output: str, desired_count: int) -> List[Dict[str, Any]]:
    """Normalize model output into a list of idea dictionaries."""
    ideas: List[Dict[str, Any]] = []

    try:
        data = json.loads(output)
        if isinstance(data, dict) and "ideas" in data:
            data = data.get("ideas", [])
        if isinstance(data, list):
            normalized: List[Dict[str, Any]] = []
            for item in data:
                idea = _normalize_idea(item)
                if idea.get("title"):
                    normalized.append(idea)
            ideas = normalized
    except json.JSONDecodeError:
        logger.warning(
            "Model response was not valid JSON; falling back to heuristic parsing."
        )
        ideas = _parse_fallback(output)

    if len(ideas) > desired_count:
        ideas = ideas[:desired_count]

    return ideas


def _normalize_idea(item: Any) -> Dict[str, Any]:
    """Convert a single idea entry into a normalized dictionary."""
    if isinstance(item, str):
        return {
            "title": item.strip(),
            "angle": "",
            "hook": "",
        }
    if isinstance(item, dict):
        return {
            "title": str(item.get("title", "")).strip(),
            "angle": str(item.get("angle", "")).strip(),
            "hook": str(item.get("hook", "")).strip(),
        }
    return {"title": "", "angle": "", "hook": ""}


def _parse_fallback(output: str) -> List[Dict[str, Any]]:
    """Fallback parser for non-JSON model responses."""
    ideas: List[Dict[str, Any]] = []
    for line in output.splitlines():
        cleaned = line.strip().lstrip("-*0123456789. ").strip()
        if cleaned:
            ideas.append({"title": cleaned, "angle": "", "hook": ""})
    return ideas


def _coerce_max_ideas(max_ideas_override: Optional[int]) -> int:
    """Return a sanitized max ideas value."""
    default = MAX_IDEAS
    if max_ideas_override is None:
        return default

    try:
        coerced = int(max_ideas_override)
        if coerced <= 0:
            raise ValueError
        return min(coerced, 20)
    except (TypeError, ValueError):
        logger.warning(
            "Invalid 'max_ideas' override (%s); defaulting to %d.",
            max_ideas_override,
            default,
        )
        return default


def _persist_ideas(
    niche: str,
    summary_key: str,
    ideas: List[Dict[str, Any]],
) -> Dict[str, Any]:
    """Persist generated ideas to DynamoDB."""
    table = _dynamodb_resource.Table(IDEAS_TABLE)
    generated_at = datetime.now(timezone.utc).isoformat()

    item = {
        "niche": niche,
        "generated_at": generated_at,
        "summary_s3_key": summary_key,
        "model_id": BEDROCK_MODEL_ID,
        "ideas": ideas,
    }

    table.put_item(Item=item)
    return item



__all__ = ["handler"]


