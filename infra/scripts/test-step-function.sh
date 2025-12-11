#!/bin/bash

# Script to trigger the Step Function with test JSON
# Usage: ./test-step-function.sh [step-function-name-or-arn]

set -e

# Default values
STEP_FUNCTION_NAME="${1:-}"
TEST_INPUT_FILE="/tmp/test-step-function-input.json"

# If no name provided, try to get it from Terraform outputs
if [ -z "$STEP_FUNCTION_NAME" ]; then
  echo "No Step Function name/ARN provided. Attempting to get from Terraform outputs..."
  cd "$(dirname "$0")/../terraform"
  
  # Try to get the ARN first
  STEP_FUNCTION_ARN=$(terraform output -raw step_functions_arn 2>/dev/null || echo "")
  
  if [ -z "$STEP_FUNCTION_ARN" ]; then
    # Try to get the name
    STEP_FUNCTION_NAME=$(terraform output -raw step_functions_name 2>/dev/null || echo "")
    
    if [ -z "$STEP_FUNCTION_NAME" ]; then
      echo "Error: Could not determine Step Function ARN or name."
      echo "Please provide the Step Function name or ARN as an argument:"
      echo "  ./test-step-function.sh <step-function-name-or-arn>"
      exit 1
    fi
  else
    STEP_FUNCTION_NAME="$STEP_FUNCTION_ARN"
  fi
fi

# Create test input JSON
cat > "$TEST_INPUT_FILE" <<EOF
{
  "seed_key": "weekly-seeds/current-seed.json"
}
EOF

echo "Test input JSON:"
cat "$TEST_INPUT_FILE"
echo ""
echo "Starting Step Function execution: $STEP_FUNCTION_NAME"
echo ""

# Start the execution
EXECUTION_ARN=$(aws stepfunctions start-execution \
  --state-machine-arn "$STEP_FUNCTION_NAME" \
  --input file://"$TEST_INPUT_FILE" \
  --region us-east-1 \
  --query 'executionArn' \
  --output text)

if [ $? -eq 0 ]; then
  echo "✓ Execution started successfully!"
  echo "Execution ARN: $EXECUTION_ARN"
  echo ""
  echo "To view the execution status, run:"
  echo "  aws stepfunctions describe-execution --execution-arn $EXECUTION_ARN --region us-east-1"
  echo ""
  echo "Or view it in the AWS Console:"
  echo "  https://console.aws.amazon.com/states/home?region=us-east-1#/executions/details/$EXECUTION_ARN"
else
  echo "✗ Failed to start execution"
  exit 1
fi

