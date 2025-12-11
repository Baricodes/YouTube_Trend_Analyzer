"""
Lambda #3: Email Dispatcher
---------------------------------
Reads AI-generated ideas from DynamoDB, formats them into email messages,
and sends notifications via SES to subscribed email addresses.
"""

from __future__ import annotations

import json
import logging
from typing import Any, Dict, List

import boto3
from botocore.exceptions import ClientError

from .config import (
    AWS_REGION,
    IDEAS_TABLE,
    SES_FROM_EMAIL,
    SUBSCRIBED_EMAILS,
    validate_configuration,
)

logger = logging.getLogger(__name__)
logger.setLevel(logging.INFO)

_dynamodb_resource = boto3.resource("dynamodb", region_name=AWS_REGION)
_ses_client = boto3.client("ses", region_name=AWS_REGION)


def handler(event: Dict[str, Any], _context: Any) -> Dict[str, Any]:
    """
    Entry point for Lambda #3.

    Expected event payload example:
    {
        "niche": "fitness",
        "generated_at": "2024-02-01T12:00:00+00:00"
    }
    """
    logger.info("Email Dispatcher received event: %s", json.dumps(event or {}))

    validate_configuration()

    event = event or {}
    niche = event.get("niche")
    generated_at = event.get("generated_at")

    if not niche or not isinstance(niche, str):
        logger.error("Invalid or missing 'niche' value in event payload.")
        raise ValueError("Event payload must include a non-empty 'niche' string.")

    if not generated_at or not isinstance(generated_at, str):
        logger.error("Invalid or missing 'generated_at' value in event payload.")
        raise ValueError("Event payload must include a non-empty 'generated_at' string.")

    try:
        ideas_record = _fetch_ideas_from_dynamodb(niche, generated_at)
    except Exception as exc:  # pylint: disable=broad-exception-caught
        logger.exception("Failed retrieving ideas from DynamoDB: %s", exc)
        raise

    if not ideas_record:
        logger.error("No ideas found for niche '%s' at timestamp '%s'.", niche, generated_at)
        raise ValueError(f"No ideas found for niche '{niche}' at timestamp '{generated_at}'.")

    ideas = ideas_record.get("ideas", [])
    if not ideas:
        logger.warning("Ideas record found but 'ideas' array is empty.")
        raise ValueError("Ideas record contains no ideas to send.")

    try:
        email_html, email_text = _format_email(niche, ideas)
        recipient_emails = _parse_subscribed_emails()
        _send_email(recipient_emails, email_html, email_text)
    except Exception as exc:  # pylint: disable=broad-exception-caught
        logger.exception("Failed sending email via SES: %s", exc)
        raise

    response = {
        "message": "Successfully sent email notifications.",
        "niche": niche,
        "generated_at": generated_at,
        "ideas_count": len(ideas),
        "recipients_count": len(recipient_emails),
        "recipients": recipient_emails,
    }

    logger.info(
        "Sent %d ideas for niche '%s' to %d recipients via email.",
        len(ideas),
        niche,
        len(recipient_emails),
    )

    return response


def _fetch_ideas_from_dynamodb(niche: str, generated_at: str) -> Dict[str, Any]:
    """Retrieve the ideas record from DynamoDB using niche and generated_at keys."""
    table = _dynamodb_resource.Table(IDEAS_TABLE)
    logger.info(
        "Fetching ideas from DynamoDB table '%s' for niche '%s' at '%s'.",
        IDEAS_TABLE,
        niche,
        generated_at,
    )

    try:
        response = table.get_item(
            Key={
                "niche": niche,
                "generated_at": generated_at,
            }
        )
    except ClientError as exc:
        logger.exception("DynamoDB get_item failed: %s", exc)
        raise

    item = response.get("Item")
    if not item:
        logger.warning(
            "No item found in DynamoDB for niche '%s' and generated_at '%s'.",
            niche,
            generated_at,
        )
        return {}

    logger.info("Successfully retrieved ideas record from DynamoDB.")
    return item


def _format_email(niche: str, ideas: List[Dict[str, Any]]) -> tuple[str, str]:
    """Format email message in both HTML and plain text formats."""
    # Plain text version
    text_parts = [
        f"New video ideas have been generated for the {niche} niche.",
        "",
        "Here are the ideas:",
        "",
    ]

    # HTML version
    html_parts = [
        f"<html><body>",
        f"<h2>New Video Ideas for {niche.capitalize()} Niche</h2>",
        "<hr>",
        "<ul>",
    ]

    for idx, idea in enumerate(ideas, start=1):
        title = idea.get("title", "").strip()
        angle = idea.get("angle", "").strip()
        hook = idea.get("hook", "").strip()

        # Plain text
        text_parts.append(f"Idea {idx}: {title}")
        if angle:
            text_parts.append(f"  Angle: {angle}")
        if hook:
            text_parts.append(f"  Hook: {hook}")
        text_parts.append("")

        # HTML
        html_parts.append(f"<li><strong>Idea {idx}: {title}</strong>")
        if angle:
            html_parts.append(f"<br><em>Angle:</em> {angle}")
        if hook:
            html_parts.append(f"<br><em>Hook:</em> {hook}")
        html_parts.append("</li>")

    text_parts.extend([
        "---",
        "Generated by AI Idea Generator"
    ])

    html_parts.extend([
        "</ul>",
        "<hr>",
        "<p><em>Generated by AI Idea Generator</em></p>",
        "</body></html>"
    ])

    return "\n".join(html_parts), "\n".join(text_parts)


def _parse_subscribed_emails() -> List[str]:
    """Parse comma-separated email addresses from environment variable."""
    emails = [e.strip() for e in SUBSCRIBED_EMAILS.split(",") if e.strip()]
    if not emails:
        raise ValueError("No valid email addresses found in SUBSCRIBED_EMAILS")
    return emails


def _send_email(recipient_emails: List[str], html_body: str, text_body: str) -> None:
    """Send email via SES to all recipients."""
    logger.info("Sending email to %d recipients via SES.", len(recipient_emails))

    if not SES_FROM_EMAIL:
        raise ValueError("SES_FROM_EMAIL must be configured to send emails via SES")

    subject = "New Video Ideas Notification"

    try:
        response = _ses_client.send_email(
            Source=SES_FROM_EMAIL,
            Destination={"ToAddresses": recipient_emails},
            Message={
                "Subject": {"Data": subject, "Charset": "UTF-8"},
                "Body": {
                    "Html": {"Data": html_body, "Charset": "UTF-8"},
                    "Text": {"Data": text_body, "Charset": "UTF-8"},
                },
            },
        )
        logger.info("SES send_email succeeded. MessageId: %s", response.get("MessageId"))
    except ClientError as exc:
        logger.exception("SES send_email failed: %s", exc)
        raise


__all__ = ["handler"]

