import json
import logging
from datetime import datetime, timezone
from typing import Any, Dict, List

import boto3
import requests

from .config import (
    API_BASE_URL,
    AWS_REGION,
    CONTENT_PREFIX,
    RAW_BUCKET,
    YOUTUBE_API_KEY,
    validate_fetcher_configuration,
)

logger = logging.getLogger(__name__)
logger.setLevel(logging.INFO)


def handler(event: Dict[str, Any], _context: Any) -> Dict[str, Any]:
    """
    Entry point for the YouTube scraping Lambda.

    Expected event payload: {"niche": "fitness", "max_results": 50}
    """
    logger.debug("Fetcher received event: %s", json.dumps(event))

    validate_fetcher_configuration()

    niche = (event or {}).get("niche")
    max_results = (event or {}).get("max_results", 50)

    if not niche or not isinstance(niche, str):
        logger.error("Invalid or missing 'niche' in event payload.")
        raise ValueError("Event payload must include a non-empty 'niche' string.")

    logger.info("Fetching YouTube trending videos for niche '%s'.", niche)

    try:
        videos = _fetch_trending_videos(niche, int(max_results))
        object_key = _write_results_to_s3(niche, videos)
    except Exception as exc:
        logger.exception("Failed processing YouTube trending videos: %s", exc)
        raise

    response = {
        "message": "YouTube trending videos fetched and stored successfully.",
        "niche": niche,
        "results_count": len(videos),
        "s3_object_key": object_key,
        "raw_bucket": RAW_BUCKET,
        "region": AWS_REGION,
    }

    logger.info(
        "Successfully stored %d videos for niche '%s' in s3://%s/%s",
        len(videos),
        niche,
        RAW_BUCKET,
        object_key,
    )

    return response


def _fetch_trending_videos(niche: str, max_results: int) -> List[Dict[str, Any]]:
    """Call the YouTube Data API to retrieve trending videos for the given niche."""
    if max_results <= 0:
        logger.warning("max_results <= 0 supplied; defaulting to 50.")
        max_results = 50
    if max_results > 50:
        logger.info(
            "max_results capped at 50 by YouTube API; received %d.",
            max_results,
        )
        max_results = 50

    params = {
        "part": "snippet",
        "type": "video",
        "order": "viewCount",
        "maxResults": max_results,
        "q": niche,
        "key": YOUTUBE_API_KEY,
    }

    logger.debug("Calling YouTube Data API with params (excluding API key).")
    response = requests.get(API_BASE_URL, params=params, timeout=10)

    try:
        response.raise_for_status()
    except requests.HTTPError as err:
        logger.error(
            "YouTube Data API request failed with status %s and body %s",
            response.status_code,
            response.text,
        )
        raise err

    data = response.json()
    items = data.get("items", [])
    logger.info(
        "YouTube Data API returned %d items for niche '%s'.",
        len(items),
        niche,
    )

    return items


def _write_results_to_s3(niche: str, videos: List[Dict[str, Any]]) -> str:
    """Serialize trending data and write to S3, returning the object key used."""
    timestamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    object_key = f"{CONTENT_PREFIX.rstrip('/')}/{niche}/{timestamp}.json"

    s3_client = boto3.client("s3", region_name=AWS_REGION)

    payload = {
        "niche": niche,
        "fetched_at": timestamp,
        "count": len(videos),
        "videos": videos,
    }

    logger.debug(
        "Uploading YouTube trending payload to s3://%s/%s "
        "(size: %d items).",
        RAW_BUCKET,
        object_key,
        len(videos),
    )

    s3_client.put_object(
        Bucket=RAW_BUCKET,
        Key=object_key,
        Body=json.dumps(payload).encode("utf-8"),
        ContentType="application/json",
    )

    return object_key

