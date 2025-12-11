"""
Configuration helpers for the Email Dispatcher Lambda.
"""

import os

# Required environment variables; Terraform should supply real values.
IDEAS_TABLE = os.getenv("IDEAS_TABLE", "replace-with-ideas-table")
SUBSCRIBED_EMAILS = os.getenv("SUBSCRIBED_EMAILS", "")
SES_FROM_EMAIL = os.getenv("SES_FROM_EMAIL", "")
AWS_REGION = os.getenv("AWS_REGION", "us-east-1")


def validate_configuration() -> None:
    """Ensure required configuration values are present and not placeholders."""
    missing = []
    for key, value in {
        "IDEAS_TABLE": IDEAS_TABLE,
        "SES_FROM_EMAIL": SES_FROM_EMAIL,
    }.items():
        if not value or str(value).startswith("REPLACE_WITH") or str(value).startswith("replace-with"):
            missing.append(key)

    if missing:
        raise EnvironmentError(
            f"Missing or placeholder configuration values: {', '.join(missing)}"
        )

    # SES_FROM_EMAIL is required for email delivery via SES
    if not SES_FROM_EMAIL:
        raise EnvironmentError("SES_FROM_EMAIL must be configured for email delivery via SES")


__all__ = [
    "IDEAS_TABLE",
    "SUBSCRIBED_EMAILS",
    "SES_FROM_EMAIL",
    "AWS_REGION",
    "validate_configuration",
]

