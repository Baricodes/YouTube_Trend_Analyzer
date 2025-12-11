#!/bin/bash

set -euo pipefail

# ---------------------------------------------
# Configuration
# ---------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
TERRAFORM_DIR="${PROJECT_ROOT}/infra/terraform"
AWS_REGION="us-east-1"

# ---------------------------------------------
# Colors for output
# ---------------------------------------------
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# ---------------------------------------------
# Helper Functions
# ---------------------------------------------
log_info() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

log_warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# ---------------------------------------------
# Validate Required Tools
# ---------------------------------------------
log_info "Validating required tools..."

check_command() {
    if ! command -v "$1" &> /dev/null; then
        log_error "$1 is not installed or not in PATH"
        exit 1
    fi
}

check_command aws
check_command terraform

# Check for jq (optional but recommended)
if ! command -v jq &> /dev/null; then
    log_warn "jq is not installed. Some operations may be limited."
    JQ_AVAILABLE=false
else
    JQ_AVAILABLE=true
fi

log_info "All required tools are available"

# ---------------------------------------------
# Get AWS Account ID
# ---------------------------------------------
log_info "Getting AWS account ID..."
AWS_ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text --region "${AWS_REGION}")

if [ -z "${AWS_ACCOUNT_ID}" ]; then
    log_error "Failed to get AWS account ID. Ensure AWS credentials are configured."
    exit 1
fi

log_info "AWS Account ID: ${AWS_ACCOUNT_ID}"

# ---------------------------------------------
# Get Resource Names from Terraform
# ---------------------------------------------
cd "${TERRAFORM_DIR}"

# Initialize terraform if needed
if [ ! -d ".terraform" ]; then
    log_info "Initializing Terraform..."
    terraform init
fi

# Get S3 bucket name
log_info "Getting S3 bucket name from Terraform state..."
S3_BUCKET_NAME=$(terraform state show aws_s3_bucket.raw_content 2>/dev/null | grep -E '^\s+id\s+=' | awk '{print $3}' || echo "")

# If state doesn't exist, try to get from output or use default
if [ -z "${S3_BUCKET_NAME}" ]; then
    log_warn "Could not get bucket name from state. Trying default or variable..."
    S3_BUCKET_NAME=$(terraform output -raw raw_bucket_name 2>/dev/null || echo "youtube-data-input-east1")
fi

log_info "S3 Bucket: ${S3_BUCKET_NAME}"

# Get ECR repository names
log_info "Getting ECR repository names..."
FETCHER_REPO="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com/youtube-trending-fetcher"
IDEA_GENERATOR_REPO="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com/youtube-trending-idea-generator"
EMAIL_DISPATCHER_REPO="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com/youtube-trending-email-dispatcher"

# Try to get actual repository names from terraform state
FETCHER_REPO_NAME=$(terraform state show aws_ecr_repository.fetcher 2>/dev/null | grep -E '^\s+name\s+=' | awk '{print $3}' || echo "youtube-trending-fetcher")
IDEA_GENERATOR_REPO_NAME=$(terraform state show aws_ecr_repository.idea_generator 2>/dev/null | grep -E '^\s+name\s+=' | awk '{print $3}' || echo "youtube-trending-idea-generator")
EMAIL_DISPATCHER_REPO_NAME=$(terraform state show aws_ecr_repository.email_dispatcher 2>/dev/null | grep -E '^\s+name\s+=' | awk '{print $3}' || echo "youtube-trending-email-dispatcher")
SEED_LOADER_REPO_NAME=$(terraform state show aws_ecr_repository.seed_loader 2>/dev/null | grep -E '^\s+name\s+=' | awk '{print $3}' || echo "youtube-trending-seed-loader")

log_info "ECR Repositories:"
log_info "  - ${FETCHER_REPO_NAME}"
log_info "  - ${IDEA_GENERATOR_REPO_NAME}"
log_info "  - ${EMAIL_DISPATCHER_REPO_NAME}"
log_info "  - ${SEED_LOADER_REPO_NAME}"

# ---------------------------------------------
# Empty S3 Bucket
# ---------------------------------------------
log_info "Emptying S3 bucket: ${S3_BUCKET_NAME}..."

if aws s3api head-bucket --bucket "${S3_BUCKET_NAME}" --region "${AWS_REGION}" 2>/dev/null; then
    # Remove all object versions (for versioned buckets)
    log_info "Removing all object versions..."
    aws s3api list-object-versions \
        --bucket "${S3_BUCKET_NAME}" \
        --region "${AWS_REGION}" \
        --output json \
        --query '{Objects: Versions[].{Key:Key,VersionId:VersionId}}' > /tmp/s3_versions.json 2>/dev/null || echo '{"Objects":[]}' > /tmp/s3_versions.json
    
    if [ -s /tmp/s3_versions.json ]; then
        if [ "${JQ_AVAILABLE}" = true ]; then
            OBJ_COUNT=$(cat /tmp/s3_versions.json | jq -r '.Objects | length')
        else
            OBJ_COUNT=$(grep -c '"Key"' /tmp/s3_versions.json 2>/dev/null || echo "0")
        fi
        
        if [ "${OBJ_COUNT}" -gt 0 ]; then
            aws s3api delete-objects \
                --bucket "${S3_BUCKET_NAME}" \
                --region "${AWS_REGION}" \
                --delete file:///tmp/s3_versions.json \
                --output text > /dev/null
            log_info "Deleted ${OBJ_COUNT} object version(s)"
        fi
    fi
    
    # Remove all delete markers
    log_info "Removing delete markers..."
    aws s3api list-object-versions \
        --bucket "${S3_BUCKET_NAME}" \
        --region "${AWS_REGION}" \
        --output json \
        --query '{Objects: DeleteMarkers[].{Key:Key,VersionId:VersionId}}' > /tmp/s3_delete_markers.json 2>/dev/null || echo '{"Objects":[]}' > /tmp/s3_delete_markers.json
    
    if [ -s /tmp/s3_delete_markers.json ]; then
        if [ "${JQ_AVAILABLE}" = true ]; then
            MARKER_COUNT=$(cat /tmp/s3_delete_markers.json | jq -r '.Objects | length')
        else
            MARKER_COUNT=$(grep -c '"Key"' /tmp/s3_delete_markers.json 2>/dev/null || echo "0")
        fi
        
        if [ "${MARKER_COUNT}" -gt 0 ]; then
            aws s3api delete-objects \
                --bucket "${S3_BUCKET_NAME}" \
                --region "${AWS_REGION}" \
                --delete file:///tmp/s3_delete_markers.json \
                --output text > /dev/null
            log_info "Deleted ${MARKER_COUNT} delete marker(s)"
        fi
    fi
    
    # Remove all objects (non-versioned)
    log_info "Removing all objects..."
    aws s3 rm "s3://${S3_BUCKET_NAME}" --recursive --region "${AWS_REGION}" 2>/dev/null || true
    
    log_info "S3 bucket emptied successfully"
else
    log_warn "S3 bucket ${S3_BUCKET_NAME} does not exist or is not accessible"
fi

# Clean up temp files
rm -f /tmp/s3_versions.json /tmp/s3_delete_markers.json

# ---------------------------------------------
# Empty ECR Repositories
# ---------------------------------------------
empty_ecr_repo() {
    local repo_name=$1
    log_info "Emptying ECR repository: ${repo_name}..."
    
    # Step 1: Verify repository exists (using exit code check as per documentation)
    if ! aws ecr describe-repositories \
        --repository-names "${repo_name}" \
        --region "${AWS_REGION}" > /dev/null 2>&1; then
        log_warn "ECR repository ${repo_name} does not exist or is not accessible"
        return 0
    fi
    
    # Keep trying to delete until repository is empty
    MAX_ITERATIONS=10
    ITERATION=0
    
    while [ "${ITERATION}" -lt "${MAX_ITERATIONS}" ]; do
        # Step 2: List all images (both tagged and untagged)
        # Get full JSON response first, then extract imageIds
        IMAGES_JSON=$(aws ecr list-images \
            --repository-name "${repo_name}" \
            --region "${AWS_REGION}" \
            --output json 2>/dev/null || echo '{"imageIds":[]}')
        
        # Extract imageIds array from the response
        if [ "${JQ_AVAILABLE}" = true ]; then
            IMAGE_IDS_JSON=$(echo "${IMAGES_JSON}" | jq -c '.imageIds // []')
            IMAGE_COUNT=$(echo "${IMAGES_JSON}" | jq -r '.imageIds | length // 0')
        else
            # Fallback: try to extract imageIds array manually
            IMAGE_IDS_JSON=$(echo "${IMAGES_JSON}" | grep -o '"imageIds":\[.*\]' | sed 's/"imageIds"://' || echo "[]")
            IMAGE_COUNT=$(echo "${IMAGES_JSON}" | grep -c '"imageDigest\|"imageTag"' 2>/dev/null || echo "0")
        fi
        
        # Step 3: Check if repository is empty
        if [ "${IMAGE_COUNT}" -eq 0 ]; then
            log_info "Repository ${repo_name} is empty"
            return 0
        fi
        
        log_info "Found ${IMAGE_COUNT} image(s) in ${repo_name}, deleting (attempt $((ITERATION + 1))/${MAX_ITERATIONS})..."
        
        # Step 4: Batch delete all images using --image-ids with JSON array (as per documentation)
        if [ "${JQ_AVAILABLE}" = true ]; then
            # Use jq to extract and format imageIds as compact JSON array (as shown in documentation)
            IMAGE_IDS_ARRAY=$(echo "${IMAGES_JSON}" | jq -c '.imageIds')
            DELETE_OUTPUT=$(aws ecr batch-delete-image \
                --repository-name "${repo_name}" \
                --region "${AWS_REGION}" \
                --image-ids "${IMAGE_IDS_ARRAY}" \
                --output json 2>&1)
        else
            # Fallback: use cli-input-json with temp file when jq is not available
            TEMP_FILE=$(mktemp)
            cat > "${TEMP_FILE}" <<EOF
{
  "imageIds": ${IMAGE_IDS_JSON}
}
EOF
            DELETE_OUTPUT=$(aws ecr batch-delete-image \
                --repository-name "${repo_name}" \
                --region "${AWS_REGION}" \
                --cli-input-json file://"${TEMP_FILE}" \
                --output json 2>&1)
            rm -f "${TEMP_FILE}"
        fi
        
        DELETE_EXIT_CODE=$?
        
        if [ "${DELETE_EXIT_CODE}" -eq 0 ]; then
            # Check if any images failed to delete
            if [ "${JQ_AVAILABLE}" = true ]; then
                ERRORS=$(echo "${DELETE_OUTPUT}" | jq -r '.failures | length // 0' 2>/dev/null || echo "0")
                if [ "${ERRORS}" -gt 0 ]; then
                    log_warn "Some images failed to delete in ${repo_name}, will retry..."
                    # Log failure details if available
                    FAILURE_DETAILS=$(echo "${DELETE_OUTPUT}" | jq -r '.failures[]? | "\(.imageId.imageDigest // .imageId.imageTag // "unknown"): \(.failureReason // "unknown error")"' 2>/dev/null || echo "")
                    if [ -n "${FAILURE_DETAILS}" ]; then
                        log_warn "Failure details: ${FAILURE_DETAILS}"
                    fi
                else
                    log_info "Deleted images from ${repo_name}"
                fi
            else
                ERRORS=$(echo "${DELETE_OUTPUT}" | grep -c '"failures"' 2>/dev/null || echo "0")
                if [ "${ERRORS}" -gt 0 ]; then
                    log_warn "Some images failed to delete in ${repo_name}, will retry..."
                else
                    log_info "Deleted images from ${repo_name}"
                fi
            fi
        else
            log_warn "Error deleting images from ${repo_name}: ${DELETE_OUTPUT}, continuing..."
        fi
        
        # Wait between attempts to allow AWS to process deletions
        if [ "${ITERATION}" -lt $((MAX_ITERATIONS - 1)) ]; then
            sleep 3
        fi
        
        ITERATION=$((ITERATION + 1))
    done
    
    # Final verification - check repository is empty
    FINAL_IMAGES_JSON=$(aws ecr list-images \
        --repository-name "${repo_name}" \
        --region "${AWS_REGION}" \
        --output json 2>/dev/null || echo '{"imageIds":[]}')
    
    if [ "${JQ_AVAILABLE}" = true ]; then
        FINAL_COUNT=$(echo "${FINAL_IMAGES_JSON}" | jq -r '.imageIds | length // 0')
    else
        FINAL_COUNT=$(echo "${FINAL_IMAGES_JSON}" | grep -c '"imageDigest\|"imageTag"' 2>/dev/null || echo "0")
    fi
    
    if [ "${FINAL_COUNT}" -gt 0 ]; then
        log_error "Repository ${repo_name} still contains ${FINAL_COUNT} image(s) after ${MAX_ITERATIONS} attempts"
        log_warn "You may need to manually delete images or use 'force_delete' in Terraform"
        return 1
    else
        log_info "Repository ${repo_name} emptied successfully"
        return 0
    fi
}

log_info "Emptying ECR repositories before Terraform destroy..."
empty_ecr_repo "${FETCHER_REPO_NAME}"
empty_ecr_repo "${IDEA_GENERATOR_REPO_NAME}"
empty_ecr_repo "${EMAIL_DISPATCHER_REPO_NAME}"
empty_ecr_repo "${SEED_LOADER_REPO_NAME}"
log_info "ECR repository emptying completed"

# ---------------------------------------------
# Destroy Infrastructure with Terraform
# ---------------------------------------------
log_warn "This will destroy all infrastructure resources!"
read -p "Are you sure you want to continue? (yes/no): " -r
echo
if [[ ! $REPLY =~ ^[Yy][Ee][Ss]$ ]]; then
    log_info "Destroy cancelled"
    exit 0
fi

log_info "Destroying infrastructure with Terraform..."

cd "${TERRAFORM_DIR}"

terraform destroy -auto-approve

log_info "Destroy completed successfully!"

