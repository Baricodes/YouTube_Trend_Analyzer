import json
import logging
from typing import Any, Dict

import boto3
from botocore.exceptions import ClientError

from .config import AWS_REGION, RAW_BUCKET, validate_configuration

logger = logging.getLogger(__name__)
logger.setLevel(logging.INFO)


def handler(event: Dict[str, Any], _context: Any) -> Dict[str, Any]:
    """
    Entry point for the seed loader Lambda.
    
    Expected event payload: {"bucket": "bucket-name", "key": "path/to/seed.json"}
    Returns: The parsed JSON content from the S3 object.
    """
    logger.debug("Seed loader received event: %s", json.dumps(event))
    
    validate_configuration()
    
    bucket = event.get("bucket") or RAW_BUCKET
    key = event.get("key")
    
    if not bucket:
        logger.error("Missing 'bucket' in event payload and RAW_CONTENT_BUCKET not configured.")
        raise ValueError("Event payload must include 'bucket' or RAW_CONTENT_BUCKET must be set.")
    
    if not key or not isinstance(key, str):
        logger.error("Invalid or missing 'key' in event payload.")
        raise ValueError("Event payload must include a non-empty 'key' string.")
    
    logger.info("Loading seed from s3://%s/%s", bucket, key)
    
    try:
        s3_client = boto3.client("s3", region_name=AWS_REGION)
        
        # Get object from S3
        response = s3_client.get_object(Bucket=bucket, Key=key)
        
        # Read and parse JSON content
        body = response["Body"].read()
        seed_data = json.loads(body.decode("utf-8"))
        
        logger.info("Successfully loaded seed from s3://%s/%s", bucket, key)
        logger.debug("Seed data: %s", json.dumps(seed_data))
        
        return seed_data
        
    except ClientError as e:
        error_code = e.response.get("Error", {}).get("Code", "")
        if error_code == "NoSuchKey":
            logger.error("Seed file not found: s3://%s/%s", bucket, key)
            raise FileNotFoundError(f"Seed file not found: s3://{bucket}/{key}") from e
        logger.error("S3 error loading seed file: %s", e)
        raise
    except json.JSONDecodeError as e:
        logger.error("Failed to parse JSON from seed file: %s", e)
        raise ValueError(f"Invalid JSON in seed file: {e}")
    except Exception as exc:
        logger.exception("Failed to load seed from S3: %s", exc)
        raise

