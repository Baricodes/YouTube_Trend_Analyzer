"""
Configuration helpers for the AI Idea Generator Lambda.
"""

import os

# Required environment variables; Terraform should supply real values.
SUMMARY_BUCKET = os.getenv("SUMMARY_BUCKET", "youtube-data-input")
IDEAS_TABLE = os.getenv("IDEAS_TABLE", "replace-with-ideas-table")
BEDROCK_MODEL_ID = os.getenv(
    "BEDROCK_MODEL_ID", "anthropic.claude-3-sonnet-20240229-v1:0"
)
AWS_REGION = os.getenv("AWS_REGION", "us-east-1")

try:
    MAX_IDEAS = int(os.getenv("MAX_IDEAS", "5"))
except ValueError:
    MAX_IDEAS = 5


def validate_configuration() -> None:
    """Ensure required configuration values are present and not placeholders."""
    missing = []
    for key, value in {
        "SUMMARY_BUCKET": SUMMARY_BUCKET,
        "IDEAS_TABLE": IDEAS_TABLE,
        "BEDROCK_MODEL_ID": BEDROCK_MODEL_ID,
    }.items():
        if not value or str(value).startswith("REPLACE_WITH"):
            missing.append(key)

    if missing:
        raise EnvironmentError(
            f"Missing or placeholder configuration values: {', '.join(missing)}"
        )


__all__ = [
    "SUMMARY_BUCKET",
    "IDEAS_TABLE",
    "BEDROCK_MODEL_ID",
    "AWS_REGION",
    "MAX_IDEAS",
    "validate_configuration",
]


