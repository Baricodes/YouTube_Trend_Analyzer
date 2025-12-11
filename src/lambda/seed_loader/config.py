import os

AWS_REGION = os.getenv("AWS_REGION", "us-east-1")
RAW_BUCKET = os.getenv("RAW_CONTENT_BUCKET", "")


def validate_configuration() -> None:
    """Ensure seed loader Lambda configuration is present."""
    missing = []
    if not RAW_BUCKET or RAW_BUCKET.startswith("REPLACE_WITH"):
        missing.append("RAW_CONTENT_BUCKET")
    if missing:
        raise EnvironmentError(
            f"Missing or placeholder configuration values: {', '.join(missing)}"
        )

