# YouTube Trend Analyzer - YouTube Trending Content Idea Generator

An automated AWS serverless application that scrapes YouTube trending videos, generates AI-powered content ideas using Amazon Bedrock, and sends weekly email notifications to subscribers. The system is orchestrated by AWS Step Functions and runs on a scheduled basis.

## 📋 Table of Contents

- [Overview](#overview)
- [Architecture](#architecture)
- [Features](#features)
- [Prerequisites](#prerequisites)
- [Setup Instructions](#setup-instructions)
- [Configuration](#configuration)
- [Deployment](#deployment)
- [Usage](#usage)
- [Project Structure](#project-structure)
- [Troubleshooting](#troubleshooting)
- [Security](#security)

## 🎯 Overview

This application automates the process of discovering trending YouTube content in specific niches and generating creative video ideas using AI. It's designed for content creators, marketers, and YouTubers who want to stay ahead of trends and get AI-generated content suggestions.

The workflow:
1. **Loads** weekly seed configuration (niche, max_results, max_ideas) from S3
2. **Scrapes** trending YouTube videos based on the configured niche
3. **Generates** AI-powered content ideas using Amazon Bedrock (Claude 3 Sonnet)
4. **Stores** results in DynamoDB for historical tracking
5. **Sends** formatted email summaries via Amazon SES

## 🏗️ Architecture

The application uses a serverless architecture on AWS:

```
┌──────────────────────────────┐
│   Amazon EventBridge         │
│  (Weekly Cron Schedule)      │
└────────────┬────────────────┘
             │
             ▼
┌──────────────────────────────┐
│   Step Functions Orchestrator│
│  (Weekly Scheduled Workflow) │
└────────────┬────────────────┘
             │
             ▼
┌──────────────────────────────┐
│ Step 1: Seed Loader Lambda   │
│ - Reads weekly_seed.json     │
│   from S3                    │
│ - Returns: niche, max_results│
│   max_ideas, week_id         │
└────────────┬────────────────┘
             │
             ▼
┌──────────────────────────────┐
│ Step 2: YouTube Scraper Lambda│
│ - Input: niche, max_results   │
│ - Uses YouTube Data API       │
│ - Saves raw data to S3        │
│ - Returns: summary_key (S3)  │
└────────────┬────────────────┘
             │
             ▼
┌──────────────────────────────┐
│ Step 3: AI Idea Generator    │
│ - Input: niche, summary_key, │
│   max_ideas                  │
│ - Reads raw data from S3     │
│ - Uses Bedrock + LangChain   │
│ - Generates video ideas      │
│ - Saves to DynamoDB          │
│ - Returns: generated_at      │
└────────────┬────────────────┘
             │
             ▼
┌──────────────────────────────┐
│ Step 4: Email Dispatcher     │
│ - Input: niche, generated_at │
│ - Reads ideas from DynamoDB   │
│ - Formats email content      │
│ - Sends via Amazon SES       │
└──────────────────────────────┘
```

### Data Flow

1. **EventBridge** triggers Step Functions on a weekly schedule (default: Mondays at 12:00 PM UTC)
2. **LoadSeed** Lambda reads the weekly seed configuration from S3 and returns `niche`, `max_results`, `max_ideas`, and `week_id`
3. **ScrapeStep** Lambda uses the seed data to fetch trending YouTube videos, saves raw data to S3, and returns the S3 `summary_key`
4. **GenerationStep** Lambda reads the raw data from S3 using the `summary_key`, generates ideas using Bedrock, saves to DynamoDB, and returns `generated_at`
5. **EmailStep** Lambda reads generated ideas from DynamoDB using `niche` and `generated_at`, formats them, and sends email notifications via SES

### Components

- **AWS Step Functions**: Orchestrates the workflow
- **AWS Lambda** (4 functions):
  - `youtube-trending-fetcher`: Scrapes YouTube trending videos
  - `youtube-trending-idea-generator`: Generates AI content ideas
  - `youtube-trending-email-dispatcher`: Sends email notifications
  - `youtube-trending-seed-loader`: Loads weekly configuration
- **Amazon S3**: Stores raw YouTube data and trend summaries
- **Amazon DynamoDB**: Persists generated ideas
- **Amazon SES**: Sends email notifications
- **Amazon Bedrock**: AI model for idea generation (Claude 3 Sonnet)
- **Amazon EventBridge**: Schedules weekly executions
- **Amazon ECR**: Container registry for Lambda images

## ✨ Features

- 🔄 **Automated Weekly Execution**: Runs on a configurable schedule (default: Mondays at 12:00 PM)
- 🤖 **AI-Powered Idea Generation**: Uses Claude 3 Sonnet via Amazon Bedrock
- 📧 **Email Notifications**: Sends formatted summaries to subscribers
- 📊 **Historical Tracking**: Stores all generated ideas in DynamoDB
- 🎯 **Niche-Specific**: Configurable niche targeting for YouTube content
- 🚀 **Serverless**: Fully serverless architecture with auto-scaling
- 🐳 **Container-Based**: Lambda functions deployed as Docker containers

## 📦 Prerequisites

Before you begin, ensure you have the following:

### Required Tools

- **AWS CLI** (v2.x or later) - [Installation Guide](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html)
- **Terraform** (>= 1.6.0) - [Installation Guide](https://developer.hashicorp.com/terraform/downloads)
- **Docker** - [Installation Guide](https://docs.docker.com/get-docker/)
- **Python 3.9+** (for local development/testing)

### AWS Account Requirements

- An AWS account with appropriate permissions
- AWS credentials configured (via `aws configure` or environment variables)
- Access to the following AWS services:
  - Lambda
  - Step Functions
  - S3
  - DynamoDB
  - SES
  - Bedrock
  - ECR
  - EventBridge
  - IAM
  - CloudWatch Logs

### External API Keys

- **YouTube Data API Key**: Get one from [Google Cloud Console](https://console.cloud.google.com/apis/credentials)

### Email Configuration

- **Amazon SES**: You must verify the sender email address in SES
- **Email Recipients**: Recipient email addresses should be verified if your SES account is in sandbox mode

## 🚀 Setup Instructions

### 1. Clone the Repository

```bash
git clone <repository-url>
cd YouTube_Trend_Analyzer
```

### 2. Configure AWS Credentials

Ensure your AWS credentials are configured:

```bash
aws configure
# Or set environment variables:
# export AWS_ACCESS_KEY_ID=your_access_key
# export AWS_SECRET_ACCESS_KEY=your_secret_key
# export AWS_DEFAULT_REGION=us-east-1
```

**Note**: This project uses `us-east-1` as the AWS region by default.

### 3. Verify SES Email Address

Before deploying, verify your sender email address in Amazon SES:

1. Go to AWS Console → SES → Verified identities
2. Click "Create identity"
3. Choose "Email address" and enter your sender email
4. Verify the email by clicking the confirmation link sent to your inbox

If you're in SES sandbox mode, also verify recipient email addresses.

### 4. Create Terraform Variables File

Copy the example variables file and fill in your values:

```bash
cd infra/terraform
cp terraform.tfvars.example terraform.tfvars
```

Edit `terraform.tfvars` with your configuration:

```hcl
# YouTube API Key (required)
youtube_api_key = "YOUR_YOUTUBE_API_KEY_HERE"

# Email Configuration (required)
ses_from_email = "your-email@example.com"
subscribed_emails = "recipient1@example.com,recipient2@example.com"

# Optional: Override defaults
# raw_bucket_name = "your-custom-bucket-name"
# ideas_table_name = "your-custom-table-name"
```

**Important**: Never commit `terraform.tfvars` to version control (it's already in `.gitignore`).

### 5. Configure Weekly Seed

The weekly seed file determines what niche to analyze each week. Edit `infra/terraform/weekly_seed.json`:

```json
{
  "week_id": "2025-W01",
  "niche": "Cloud computing",
  "max_results": 12,
  "max_ideas": 6,
  "notes": "Update this file or upload a new key to rotate the weekly seed payload."
}
```

You can update this file and upload it to S3 to change the weekly configuration without redeploying.

## ⚙️ Configuration

### Terraform Variables

Key variables you can configure in `terraform.tfvars`:

| Variable | Description | Default |
|----------|-------------|---------|
| `youtube_api_key` | YouTube Data API key | Required |
| `ses_from_email` | Sender email (must be verified in SES) | Required |
| `subscribed_emails` | Comma-separated recipient emails | Required |
| `raw_bucket_name` | S3 bucket for raw data | `youtube-data-input-east1` |
| `ideas_table_name` | DynamoDB table name | `generated-youtube-ideas` |
| `weekly_seed_schedule_cron` | Cron expression for schedule | `cron(0 12 ? * MON *)` |
| `idea_generator_max_ideas` | Max ideas to generate | `5` |
| `idea_generator_bedrock_model_id` | Bedrock model ID | `anthropic.claude-3-sonnet-20240229-v1:0` |

### Weekly Seed Configuration

The weekly seed (`weekly_seed.json`) contains:

- `week_id`: Identifier for the week (e.g., "2025-W01")
- `niche`: YouTube niche to analyze (e.g., "fitness", "technology", "cooking")
- `max_results`: Number of trending videos to fetch
- `max_ideas`: Number of AI-generated ideas to create
- `notes`: Optional notes about the week's configuration

## 🚢 Deployment

### Initial Deployment

Run the deployment script from the project root:

```bash
./infra/scripts/deploy.sh
```

This script will:
1. Validate required tools (Docker, AWS CLI, Terraform)
2. Authenticate Docker with ECR
3. Create ECR repositories (if needed)
4. Build and push Docker images for all Lambda functions
5. Deploy infrastructure with Terraform
6. Update Lambda functions with the latest images
7. Verify deployment

### Update Deployment

To update Lambda functions with new code:

```bash
./infra/scripts/deploy.sh --update-only
```

This rebuilds images and updates Lambda functions without running Terraform.

### Deployment Options

The deployment script supports several options:

```bash
# Full deployment (default)
./infra/scripts/deploy.sh

# Quick update: rebuild images and update Lambda functions only
./infra/scripts/deploy.sh --update-only

# Skip Docker build (use existing images)
./infra/scripts/deploy.sh --skip-build

# Skip Terraform (infrastructure changes only)
./infra/scripts/deploy.sh --skip-terraform

# Deploy with specific image tag
./infra/scripts/deploy.sh --image-tag v1.0.0

# Force rebuild even if images exist
./infra/scripts/deploy.sh --force-rebuild
```

### Manual Terraform Deployment

If you prefer to use Terraform directly:

```bash
cd infra/terraform
terraform init
terraform plan
terraform apply
```

## 📖 Usage

### Scheduled Execution

By default, the Step Functions workflow runs weekly on Mondays at 12:00 PM (UTC) via EventBridge. You can change this in `terraform.tfvars`:

```hcl
weekly_seed_schedule_cron = "cron(0 12 ? * MON *)"  # Every Monday at 12:00 PM
```

### Manual Execution

You can manually trigger the Step Functions workflow:

```bash
aws stepfunctions start-execution \
  --state-machine-arn <state-machine-arn> \
  --input '{"seed_key": "weekly-seeds/current-seed.json", "week_id": "2025-W01"}' \
  --region us-east-1
```

Or use the test script:

```bash
./infra/scripts/test-step-function.sh
```

### Viewing Results

**DynamoDB**: Check the `generated-youtube-ideas` table for stored ideas:

```bash
aws dynamodb scan --table-name generated-youtube-ideas --region us-east-1
```

**S3**: Raw YouTube data is stored in the S3 bucket under the `content-ideas-raw` prefix.

**CloudWatch Logs**: View Lambda execution logs:

```bash
# Fetcher logs
aws logs tail /aws/lambda/youtube-trending-fetcher --follow --region us-east-1

# Idea Generator logs
aws logs tail /aws/lambda/youtube-trending-idea-generator --follow --region us-east-1

# Email Dispatcher logs
aws logs tail /aws/lambda/youtube-trending-email-dispatcher --follow --region us-east-1
```

**Step Functions**: View execution history in the AWS Console:
- AWS Console → Step Functions → `youtube-trending-orchestrator`

### Email Notifications

Subscribers will receive email notifications containing:
- The niche analyzed
- Summary of trending content
- AI-generated video ideas
- Timestamp of generation

**Important Email Note**: If you're using the same email address for both the sender (`ses_from_email`) and receiver (`subscribed_emails`), the generated emails may be filtered to your spam/junk folder. This is a common behavior with email providers to prevent self-sending spam. Please check your spam folder if you don't see the emails in your inbox.

## 📁 Project Structure

```
YouTube_Trend_Analyzer/
├── infra/
│   ├── scripts/
│   │   ├── deploy.sh              # Main deployment script
│   │   ├── destroy-all.sh         # Teardown script
│   │   └── test-step-function.sh  # Test Step Functions
│   └── terraform/
│       ├── dynamodb.tf            # DynamoDB table definition
│       ├── eventbridge.tf         # EventBridge scheduler
│       ├── lambda.tf              # Lambda function definitions
│       ├── provider.tf            # Terraform provider config
│       ├── s3.tf                  # S3 bucket definitions
│       ├── step_functions.tf      # Step Functions state machine
│       ├── variables.tf           # Variable definitions
│       ├── outputs.tf             # Terraform outputs
│       ├── terraform.tfvars.example  # Example config
│       └── weekly_seed.json       # Weekly seed configuration
├── src/
│   └── lambda/
│       ├── youtube_scraper/       # Lambda #1: YouTube scraper
│       │   ├── Dockerfile.fetcher
│       │   ├── fetcher.py
│       │   └── requirements.txt
│       ├── ai_idea_generator/     # Lambda #2: AI idea generator
│       │   ├── Dockerfile
│       │   ├── generator.py
│       │   └── requirements.txt
│       ├── email_dispatcher/      # Lambda #3: Email dispatcher
│       │   ├── Dockerfile
│       │   ├── dispatcher.py
│       │   └── requirements.txt
│       └── seed_loader/           # Lambda #4: Seed loader
│           ├── Dockerfile
│           ├── loader.py
│           └── requirements.txt
├── requirements.txt               # Python dependencies
├── deploy.sh                     # Root-level deploy script (if exists)
├── destroy-all.sh                # Teardown script
├── architechture_flow.md         # Architecture diagram
├── deployment_flow.md            # Deployment process
└── README.md                     # This file
```

## 🔧 Troubleshooting

### Deployment Issues

**Issue**: Docker build fails
- **Solution**: Ensure Docker is running and you have sufficient disk space

**Issue**: ECR authentication fails
- **Solution**: Run `aws ecr get-login-password --region us-east-1 | docker login --username AWS --password-stdin <account-id>.dkr.ecr.us-east-1.amazonaws.com`

**Issue**: Terraform apply fails with permission errors
- **Solution**: Ensure your AWS credentials have permissions for all required services

### Runtime Issues

**Issue**: Step Functions execution fails
- **Solution**: Check CloudWatch Logs for each Lambda function to identify the error
- **Solution**: Verify the weekly seed file exists in S3 at the configured path

**Issue**: No emails received
- **Solution**: Check SES verification status for both sender and recipient emails
- **Solution**: If using the same email for sender and receiver, check your spam folder
- **Solution**: Verify SES is not in sandbox mode (or verify recipient emails if it is)
- **Solution**: Check CloudWatch Logs for the email dispatcher Lambda

**Issue**: YouTube API errors
- **Solution**: Verify your YouTube API key is valid and has quota remaining
- **Solution**: Check the API key is correctly set in SSM Parameter Store

**Issue**: Bedrock model access denied
- **Solution**: Ensure Bedrock model access is enabled in your AWS account
- **Solution**: Go to AWS Console → Bedrock → Model access and enable Claude 3 Sonnet

### Common Fixes

**Update Lambda function code only**:
```bash
./infra/scripts/deploy.sh --update-only
```

**View Step Functions execution**:
```bash
aws stepfunctions list-executions \
  --state-machine-arn <arn> \
  --region us-east-1
```

**Check Lambda function status**:
```bash
aws lambda get-function --function-name youtube-trending-fetcher --region us-east-1
```

## 🔒 Security

### Best Practices

- **Never commit sensitive data**: `terraform.tfvars` is in `.gitignore` for a reason
- **Use IAM roles**: Lambda functions use IAM roles with least-privilege permissions
- **Secure API keys**: YouTube API key is stored in SSM Parameter Store (encrypted)
- **SES verification**: Always verify email addresses in SES before deployment
- **Regular updates**: Keep dependencies updated for security patches

---
**Note**: This project uses `us-east-1` as the AWS region. The `AWS_REGION` environment variable is reserved and cannot be set manually in Lambda functions.
