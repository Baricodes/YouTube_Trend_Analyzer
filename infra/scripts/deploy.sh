#!/bin/bash

set -euo pipefail

# ---------------------------------------------
# Configuration
# ---------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
TERRAFORM_DIR="${PROJECT_ROOT}/infra/terraform"
AWS_REGION="us-east-1"
IMAGE_TAG="latest"
PROJECT_NAME="youtube-trending"

# Deployment mode flags
SKIP_BUILD=false
SKIP_TERRAFORM=false
UPDATE_ONLY=false
FORCE_REBUILD=false

# Lambda function names (must match Terraform local.project value)
FETCHER_LAMBDA_NAME="${PROJECT_NAME}-fetcher"
IDEA_GENERATOR_LAMBDA_NAME="${PROJECT_NAME}-idea-generator"
EMAIL_DISPATCHER_LAMBDA_NAME="${PROJECT_NAME}-email-dispatcher"
SEED_LOADER_LAMBDA_NAME="${PROJECT_NAME}-seed-loader"

# ---------------------------------------------
# Colors for output
# ---------------------------------------------
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# ---------------------------------------------
# Parse Command Line Arguments
# ---------------------------------------------
parse_arguments() {
    while [[ $# -gt 0 ]]; do
        case $1 in
            --skip-build)
                SKIP_BUILD=true
                shift
                ;;
            --skip-terraform)
                SKIP_TERRAFORM=true
                shift
                ;;
            --update-only)
                UPDATE_ONLY=true
                SKIP_BUILD=false
                SKIP_TERRAFORM=false
                shift
                ;;
            --force-rebuild)
                FORCE_REBUILD=true
                shift
                ;;
            --image-tag)
                IMAGE_TAG="$2"
                shift 2
                ;;
            --help|-h)
                cat <<EOF
Usage: $0 [OPTIONS]

Deploy or update the YouTube Trend Analyzer infrastructure and Lambda functions.

OPTIONS:
    --skip-build          Skip Docker image build and push steps
    --skip-terraform      Skip Terraform infrastructure deployment
    --update-only         Quick update: rebuild images and update Lambda functions only
    --force-rebuild       Force rebuild of Docker images even if they exist
    --image-tag TAG       Use specific image tag (default: latest)
    --help, -h            Show this help message

EXAMPLES:
    $0                    # Full deployment (initial or update)
    $0 --update-only      # Quick update: rebuild and update Lambda functions
    $0 --skip-build       # Update infrastructure only (no image rebuild)
    $0 --image-tag v1.0.0 # Deploy with specific image tag
EOF
                exit 0
                ;;
            *)
                log_error "Unknown option: $1"
                log_info "Use --help for usage information"
                exit 1
                ;;
        esac
    done
}

# Parse arguments
parse_arguments "$@"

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

log_step() {
    echo -e "${BLUE}[STEP]${NC} $1"
}

# ---------------------------------------------
# Resource Detection Functions
# ---------------------------------------------
check_lambda_exists() {
    local function_name=$1
    aws lambda get-function --function-name "${function_name}" --region "${AWS_REGION}" &>/dev/null
}

check_infrastructure_deployed() {
    # Check if at least one Lambda function exists
    if check_lambda_exists "${FETCHER_LAMBDA_NAME}" || \
       check_lambda_exists "${IDEA_GENERATOR_LAMBDA_NAME}" || \
       check_lambda_exists "${EMAIL_DISPATCHER_LAMBDA_NAME}" || \
       check_lambda_exists "${SEED_LOADER_LAMBDA_NAME}"; then
        return 0
    fi
    return 1
}

detect_deployment_mode() {
    if check_infrastructure_deployed; then
        log_info "Existing infrastructure detected - performing UPDATE"
        return 0
    else
        log_info "No existing infrastructure detected - performing INITIAL DEPLOYMENT"
        return 1
    fi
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

check_command docker
check_command aws
check_command terraform

log_info "All required tools are available"

# ---------------------------------------------
# Detect Deployment Mode
# ---------------------------------------------
IS_UPDATE=false
if detect_deployment_mode; then
    IS_UPDATE=true
fi

# ---------------------------------------------
# Generate Lambda Image Tags Auto-TFVars File
# ---------------------------------------------
generate_lambda_image_tags_tfvars() {
    local tfvars_file="${TERRAFORM_DIR}/lambda-image-tags.auto.tfvars"
    
    log_info "Generating lambda-image-tags.auto.tfvars file..."
    
    cat > "${tfvars_file}" <<EOF
# Auto-generated Lambda image tag variables
# This file is automatically generated by deploy.sh and should not be edited manually

fetcher_lambda_image_tag = "${IMAGE_TAG}"
idea_generator_lambda_image_tag = "${IMAGE_TAG}"
email_dispatcher_lambda_image_tag = "${IMAGE_TAG}"
seed_loader_lambda_image_tag = "${IMAGE_TAG}"
EOF
    
    log_info "Generated ${tfvars_file}"
}

# Generate the auto.tfvars file early in the deployment process
generate_lambda_image_tags_tfvars

# ---------------------------------------------
# Initialize Terraform
# ---------------------------------------------
cd "${TERRAFORM_DIR}"

log_info "Initializing Terraform..."
terraform init -upgrade > /dev/null 2>&1

cd "${PROJECT_ROOT}"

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
# Authenticate Docker with ECR
# ---------------------------------------------
log_info "Authenticating Docker with ECR..."
aws ecr get-login-password --region "${AWS_REGION}" | docker login --username AWS --password-stdin "${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com" > /dev/null 2>&1

# ---------------------------------------------
# Ensure ECR Repositories Exist
# ---------------------------------------------
log_step "Phase 1: Ensuring ECR repositories exist..."

cd "${TERRAFORM_DIR}"

# Function to check if ECR repository exists
check_ecr_repo_exists() {
    local repo_name=$1
    aws ecr describe-repositories --repository-names "${repo_name}" --region "${AWS_REGION}" &>/dev/null
}

# Try to get repository URIs from Terraform outputs first
# Use -no-color to avoid ANSI codes and redirect stderr to suppress warnings
get_terraform_output() {
    local output_name=$1
    local output_value=$(terraform output -no-color -raw "${output_name}" 2>/dev/null || echo "")
    # Validate that we got an actual URI (should contain .dkr.ecr.)
    if [ -n "${output_value}" ] && [[ "${output_value}" =~ \.dkr\.ecr\. ]]; then
        echo "${output_value}"
    else
        echo ""
    fi
}

FETCHER_REPO_URI=$(get_terraform_output fetcher_ecr_repository_uri)
IDEA_GENERATOR_REPO_URI=$(get_terraform_output idea_generator_ecr_repository_uri)
EMAIL_DISPATCHER_REPO_URI=$(get_terraform_output email_dispatcher_ecr_repository_uri)
SEED_LOADER_REPO_URI=$(get_terraform_output seed_loader_ecr_repository_uri)

# If outputs don't exist, check if repos exist directly and construct URIs
if [ -z "${FETCHER_REPO_URI}" ] || [ -z "${IDEA_GENERATOR_REPO_URI}" ] || [ -z "${EMAIL_DISPATCHER_REPO_URI}" ] || [ -z "${SEED_LOADER_REPO_URI}" ]; then
    log_warn "Terraform outputs not available. Checking if repositories exist..."
    
    FETCHER_REPO_NAME="${PROJECT_NAME}-fetcher"
    IDEA_GENERATOR_REPO_NAME="${PROJECT_NAME}-idea-generator"
    EMAIL_DISPATCHER_REPO_NAME="${PROJECT_NAME}-email-dispatcher"
    SEED_LOADER_REPO_NAME="${PROJECT_NAME}-seed-loader"
    
    # Check if repositories exist
    if check_ecr_repo_exists "${FETCHER_REPO_NAME}" && \
       check_ecr_repo_exists "${IDEA_GENERATOR_REPO_NAME}" && \
       check_ecr_repo_exists "${EMAIL_DISPATCHER_REPO_NAME}" && \
       check_ecr_repo_exists "${SEED_LOADER_REPO_NAME}"; then
        log_info "ECR repositories exist. Constructing URIs..."
        FETCHER_REPO_URI="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com/${FETCHER_REPO_NAME}"
        IDEA_GENERATOR_REPO_URI="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com/${IDEA_GENERATOR_REPO_NAME}"
        EMAIL_DISPATCHER_REPO_URI="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com/${EMAIL_DISPATCHER_REPO_NAME}"
        SEED_LOADER_REPO_URI="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com/${SEED_LOADER_REPO_NAME}"
    else
        log_warn "ECR repositories don't exist yet. Creating them with targeted Terraform apply..."
        
        log_info "Creating ECR repositories..."
        terraform apply \
            -target=aws_ecr_repository.fetcher \
            -target=aws_ecr_repository.idea_generator \
            -target=aws_ecr_repository.email_dispatcher \
            -target=aws_ecr_repository.seed_loader \
            -auto-approve > /dev/null 2>&1 || {
            log_error "Failed to create ECR repositories. Please check Terraform configuration."
            exit 1
        }
        
        # Get repository URIs from Terraform outputs
        FETCHER_REPO_URI=$(get_terraform_output fetcher_ecr_repository_uri)
        IDEA_GENERATOR_REPO_URI=$(get_terraform_output idea_generator_ecr_repository_uri)
        EMAIL_DISPATCHER_REPO_URI=$(get_terraform_output email_dispatcher_ecr_repository_uri)
        SEED_LOADER_REPO_URI=$(get_terraform_output seed_loader_ecr_repository_uri)
        
        # Verify we got the URIs
        if [ -z "${FETCHER_REPO_URI}" ] || [ -z "${IDEA_GENERATOR_REPO_URI}" ] || [ -z "${EMAIL_DISPATCHER_REPO_URI}" ] || [ -z "${SEED_LOADER_REPO_URI}" ]; then
            log_error "Failed to retrieve ECR repository URIs after creation"
            exit 1
        fi
        
        log_info "ECR repositories created successfully"
    fi
fi

log_info "Fetcher ECR URI: ${FETCHER_REPO_URI}"
log_info "Idea Generator ECR URI: ${IDEA_GENERATOR_REPO_URI}"
log_info "Email Dispatcher ECR URI: ${EMAIL_DISPATCHER_REPO_URI}"
log_info "Seed Loader ECR URI: ${SEED_LOADER_REPO_URI}"

# ---------------------------------------------
# Build and Push Docker Images (Parallel)
# ---------------------------------------------
if [ "${SKIP_BUILD}" = true ]; then
    log_step "Phase 2: Skipping Docker image build (--skip-build flag set)"
    log_info "Using existing images with tag: ${IMAGE_TAG}"
    
    # Construct image URIs using the REPO_URI variables set in Phase 1
    # If REPO_URI variables are not set, construct them from repo names
    if [ -z "${FETCHER_REPO_URI}" ]; then
        FETCHER_REPO_URI="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com/${PROJECT_NAME}-fetcher"
    fi
    if [ -z "${IDEA_GENERATOR_REPO_URI}" ]; then
        IDEA_GENERATOR_REPO_URI="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com/${PROJECT_NAME}-idea-generator"
    fi
    if [ -z "${EMAIL_DISPATCHER_REPO_URI}" ]; then
        EMAIL_DISPATCHER_REPO_URI="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com/${PROJECT_NAME}-email-dispatcher"
    fi
    if [ -z "${SEED_LOADER_REPO_URI}" ]; then
        SEED_LOADER_REPO_URI="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com/${PROJECT_NAME}-seed-loader"
    fi
    
    FETCHER_IMAGE_URI="${FETCHER_REPO_URI}:${IMAGE_TAG}"
    IDEA_GENERATOR_IMAGE_URI="${IDEA_GENERATOR_REPO_URI}:${IMAGE_TAG}"
    EMAIL_DISPATCHER_IMAGE_URI="${EMAIL_DISPATCHER_REPO_URI}:${IMAGE_TAG}"
    SEED_LOADER_IMAGE_URI="${SEED_LOADER_REPO_URI}:${IMAGE_TAG}"
    
    log_info "Fetcher image URI: ${FETCHER_IMAGE_URI}"
    log_info "Idea Generator image URI: ${IDEA_GENERATOR_IMAGE_URI}"
    log_info "Email Dispatcher image URI: ${EMAIL_DISPATCHER_IMAGE_URI}"
    log_info "Seed Loader image URI: ${SEED_LOADER_IMAGE_URI}"
else
    log_step "Phase 2: Building and pushing Docker images..."

    cd "${PROJECT_ROOT}"

# Build and push functions
build_and_push_fetcher() {
    local image_uri="${FETCHER_REPO_URI}:${IMAGE_TAG}"
    
    log_info "[fetcher] Building Docker image..."
    if docker build \
        --file "src/lambda/youtube_scraper/Dockerfile.fetcher" \
        --tag "${image_uri}" \
        --provenance=false \
        .; then
        log_info "[fetcher] Pushing image to ECR..."
        if docker push "${image_uri}"; then
            log_info "[fetcher] ✓ Build and push completed successfully"
            return 0
        else
            log_error "[fetcher] ✗ Failed to push image"
            return 1
        fi
    else
        log_error "[fetcher] ✗ Failed to build image"
        return 1
    fi
}

build_and_push_idea_generator() {
    local image_uri="${IDEA_GENERATOR_REPO_URI}:${IMAGE_TAG}"
    
    log_info "[idea-generator] Building Docker image..."
    if docker build \
        --file "src/lambda/ai_idea_generator/Dockerfile" \
        --tag "${image_uri}" \
        --provenance=false \
        .; then
        log_info "[idea-generator] Pushing image to ECR..."
        if docker push "${image_uri}"; then
            log_info "[idea-generator] ✓ Build and push completed successfully"
            return 0
        else
            log_error "[idea-generator] ✗ Failed to push image"
            return 1
        fi
    else
        log_error "[idea-generator] ✗ Failed to build image"
        return 1
    fi
}

build_and_push_email_dispatcher() {
    local image_uri="${EMAIL_DISPATCHER_REPO_URI}:${IMAGE_TAG}"
    
    log_info "[email-dispatcher] Building Docker image..."
    if docker build \
        --file "src/lambda/email_dispatcher/Dockerfile" \
        --tag "${image_uri}" \
        --provenance=false \
        .; then
        log_info "[email-dispatcher] Pushing image to ECR..."
        if docker push "${image_uri}"; then
            log_info "[email-dispatcher] ✓ Build and push completed successfully"
            return 0
        else
            log_error "[email-dispatcher] ✗ Failed to push image"
            return 1
        fi
    else
        log_error "[email-dispatcher] ✗ Failed to build image"
        return 1
    fi
}

build_and_push_seed_loader() {
    local image_uri="${SEED_LOADER_REPO_URI}:${IMAGE_TAG}"
    
    log_info "[seed-loader] Building Docker image..."
    if docker build \
        --file "src/lambda/seed_loader/Dockerfile" \
        --tag "${image_uri}" \
        --provenance=false \
        .; then
        log_info "[seed-loader] Pushing image to ECR..."
        if docker push "${image_uri}"; then
            log_info "[seed-loader] ✓ Build and push completed successfully"
            return 0
        else
            log_error "[seed-loader] ✗ Failed to push image"
            return 1
        fi
    else
        log_error "[seed-loader] ✗ Failed to build image"
        return 1
    fi
}

# Build and push images sequentially
build_and_push_fetcher || {
    log_error "Failed to build and push fetcher image. Deployment aborted."
    exit 1
}

build_and_push_idea_generator || {
    log_error "Failed to build and push idea-generator image. Deployment aborted."
    exit 1
}

build_and_push_email_dispatcher || {
    log_error "Failed to build and push email-dispatcher image. Deployment aborted."
    exit 1
}

build_and_push_seed_loader || {
    log_error "Failed to build and push seed-loader image. Deployment aborted."
    exit 1
}

# Set image URIs
FETCHER_IMAGE_URI="${FETCHER_REPO_URI}:${IMAGE_TAG}"
IDEA_GENERATOR_IMAGE_URI="${IDEA_GENERATOR_REPO_URI}:${IMAGE_TAG}"
EMAIL_DISPATCHER_IMAGE_URI="${EMAIL_DISPATCHER_REPO_URI}:${IMAGE_TAG}"
SEED_LOADER_IMAGE_URI="${SEED_LOADER_REPO_URI}:${IMAGE_TAG}"

    log_info ""
    log_info "All images built and pushed successfully ✓"
    log_info "Fetcher image URI: ${FETCHER_IMAGE_URI}"
    log_info "Idea Generator image URI: ${IDEA_GENERATOR_IMAGE_URI}"
    log_info "Email Dispatcher image URI: ${EMAIL_DISPATCHER_IMAGE_URI}"
    log_info "Seed Loader image URI: ${SEED_LOADER_IMAGE_URI}"
    log_info ""
fi

# ---------------------------------------------
# Deploy/Update Infrastructure with Terraform
# ---------------------------------------------
if [ "${SKIP_TERRAFORM}" = true ]; then
    log_step "Phase 3: Skipping Terraform deployment (--skip-terraform flag set)"
    log_info "Infrastructure will not be updated"
else
    log_step "Phase 3: Deploying infrastructure with Terraform..."

    cd "${TERRAFORM_DIR}"

    if [ "${IS_UPDATE}" = true ]; then
        log_info "Updating existing infrastructure with Terraform..."
    else
        log_info "Creating new infrastructure with Terraform..."
    fi

    log_info "Applying Terraform configuration..."
    terraform apply \
        -auto-approve || {
        log_error "Terraform apply failed"
        exit 1
    }
    
    log_info "Terraform deployment completed successfully"
fi

# ---------------------------------------------
# Update Lambda Functions (Direct AWS CLI)
# ---------------------------------------------
log_step "Phase 4: Updating Lambda functions with latest container images..."

update_lambda_image() {
    local function_name=$1
    local image_uri=$2
    
    # Check if function exists
    if ! check_lambda_exists "${function_name}"; then
        log_warn "⚠ ${function_name} does not exist yet. Skipping update."
        log_info "  Function will be created/updated by Terraform in the next run."
        return 1
    fi
    
    # Check current image URI
    local current_image=$(aws lambda get-function \
        --function-name "${function_name}" \
        --region "${AWS_REGION}" \
        --query 'Code.ImageUri' \
        --output text 2>/dev/null || echo "")
    
    if [ -n "${current_image}" ] && [ "${current_image}" = "${image_uri}" ] && [ "${FORCE_REBUILD}" = false ]; then
        log_info "✓ ${function_name} already using image ${image_uri} (skipping update)"
        return 0
    fi
    
    log_info "Updating ${function_name} with image ${image_uri}..."
    
    if aws lambda update-function-code \
        --function-name "${function_name}" \
        --image-uri "${image_uri}" \
        --region "${AWS_REGION}" \
        > /dev/null 2>&1; then
        
        # Wait for the update to complete
        log_info "Waiting for ${function_name} update to complete..."
        aws lambda wait function-updated \
            --function-name "${function_name}" \
            --region "${AWS_REGION}" \
            > /dev/null 2>&1
        
        log_info "✓ ${function_name} updated successfully"
        return 0
    else
        log_warn "⚠ Failed to update ${function_name}"
        return 1
    fi
}

# Update Lambda functions
if [ "${UPDATE_ONLY}" = true ] || [ "${IS_UPDATE}" = true ]; then
    log_info "Updating Lambda functions to use the latest container images..."
else
    log_info "Ensuring Lambda functions are using the latest container images..."
fi

UPDATED_COUNT=0
FAILED_COUNT=0

update_lambda_image "${FETCHER_LAMBDA_NAME}" "${FETCHER_IMAGE_URI}" && UPDATED_COUNT=$((UPDATED_COUNT + 1)) || FAILED_COUNT=$((FAILED_COUNT + 1))
update_lambda_image "${IDEA_GENERATOR_LAMBDA_NAME}" "${IDEA_GENERATOR_IMAGE_URI}" && UPDATED_COUNT=$((UPDATED_COUNT + 1)) || FAILED_COUNT=$((FAILED_COUNT + 1))
update_lambda_image "${EMAIL_DISPATCHER_LAMBDA_NAME}" "${EMAIL_DISPATCHER_IMAGE_URI}" && UPDATED_COUNT=$((UPDATED_COUNT + 1)) || FAILED_COUNT=$((FAILED_COUNT + 1))
update_lambda_image "${SEED_LOADER_LAMBDA_NAME}" "${SEED_LOADER_IMAGE_URI}" && UPDATED_COUNT=$((UPDATED_COUNT + 1)) || FAILED_COUNT=$((FAILED_COUNT + 1))

if [ $UPDATED_COUNT -gt 0 ]; then
    log_info "${UPDATED_COUNT} Lambda function(s) updated successfully"
fi

if [ $FAILED_COUNT -gt 0 ] && [ "${UPDATE_ONLY}" = true ]; then
    log_warn "${FAILED_COUNT} Lambda function(s) could not be updated"
    log_info "This may be normal if functions don't exist yet or Terraform needs to create them first"
fi

# ---------------------------------------------
# Verification
# ---------------------------------------------
log_step "Phase 5: Verifying deployment..."

verify_lambda_image() {
    local function_name=$1
    local expected_image_uri=$2
    
    local current_image=$(aws lambda get-function \
        --function-name "${function_name}" \
        --region "${AWS_REGION}" \
        --query 'Code.ImageUri' \
        --output text 2>/dev/null || echo "")
    
    if [ -n "${current_image}" ] && [ "${current_image}" = "${expected_image_uri}" ]; then
        log_info "✓ ${function_name} is using the correct image"
        return 0
    elif [ -z "${current_image}" ]; then
        log_warn "⚠ ${function_name} not found (may not be deployed yet)"
        return 1
    else
        log_warn "⚠ ${function_name} image mismatch (expected: ${expected_image_uri}, got: ${current_image})"
        return 1
    fi
}

verify_lambda_image "${FETCHER_LAMBDA_NAME}" "${FETCHER_IMAGE_URI}" || true
verify_lambda_image "${IDEA_GENERATOR_LAMBDA_NAME}" "${IDEA_GENERATOR_IMAGE_URI}" || true
verify_lambda_image "${EMAIL_DISPATCHER_LAMBDA_NAME}" "${EMAIL_DISPATCHER_IMAGE_URI}" || true
verify_lambda_image "${SEED_LOADER_LAMBDA_NAME}" "${SEED_LOADER_IMAGE_URI}" || true

log_info ""
log_info "================================================"
if [ "${IS_UPDATE}" = true ]; then
    log_info "Update completed successfully! ✓"
else
    log_info "Deployment completed successfully! ✓"
fi
log_info "================================================"
if [ "${UPDATE_ONLY}" = true ]; then
    log_info ""
    log_info "Quick update mode: Only Lambda functions were updated"
    log_info "Run without --update-only to update infrastructure if needed"
fi
log_info ""
