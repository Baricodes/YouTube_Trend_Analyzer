import os
import boto3

def _get_ssm_parameter(parameter_name: str) -> str:
    """Retrieve a parameter from SSM Parameter Store."""
    ssm = boto3.client('ssm', region_name=os.getenv('AWS_REGION', 'us-east-1'))
    try:
        response = ssm.get_parameter(Name=parameter_name, WithDecryption=True)
        return response['Parameter']['Value']
    except Exception as e:
        raise EnvironmentError(f"Failed to retrieve SSM parameter {parameter_name}: {e}")

# Required environment variables; values should be managed externally (e.g., Terraform)
# Try SSM first, then environment variable, then fallback to empty string
ssm_param_name = os.getenv("YOUTUBE_API_KEY_SSM")
if ssm_param_name:
    YOUTUBE_API_KEY = _get_ssm_parameter(ssm_param_name)
else:
    YOUTUBE_API_KEY = os.getenv("YOUTUBE_API_KEY", "")

RAW_BUCKET = os.getenv("RAW_CONTENT_BUCKET", "youtube-data-input")
CONTENT_PREFIX = os.getenv("CONTENT_PREFIX", "content-ideas-raw")
AWS_REGION = os.getenv("AWS_REGION", "us-east-1")
API_BASE_URL = os.getenv(
    "YOUTUBE_API_BASE_URL", "https://www.googleapis.com/youtube/v3/search"
)


def validate_fetcher_configuration() -> None:
    """Ensure fetcher Lambda configuration is present."""
    missing = []
    if not YOUTUBE_API_KEY or YOUTUBE_API_KEY.startswith("REPLACE_WITH"):
        missing.append("YOUTUBE_API_KEY")
    if not RAW_BUCKET or RAW_BUCKET.startswith("REPLACE_WITH"):
        missing.append("RAW_CONTENT_BUCKET")
    if missing:
        raise EnvironmentError(
            f"Missing or placeholder configuration values: {', '.join(missing)}"
        )

