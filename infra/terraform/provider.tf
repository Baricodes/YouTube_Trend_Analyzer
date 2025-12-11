# ---------------------------------------------
# Terraform Backend and Provider Requirements
# ---------------------------------------------
terraform {
  required_version = ">= 1.6.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.0"
    }
  }
}

# ---------------------------------------------
# AWS Provider Configuration
# ---------------------------------------------
provider "aws" {
  region = "us-east-1"
}

# ---------------------------------------------
# Project-Wide Local Settings
# ---------------------------------------------
locals {
  project               = "youtube-trending"
  fetcher_lambda_name   = "${local.project}-fetcher"
  processor_lambda_name = "${local.project}-processor"
  fetcher_description   = "Fetches niche YouTube trending videos and stores raw metadata to S3."
  processor_description = "Processes raw YouTube data, invokes SageMaker, and stores processed results."
  idea_generator_lambda_name = "${local.project}-idea-generator"
  idea_generator_description = "Generates AI video ideas from trend summaries using Bedrock."
  email_dispatcher_lambda_name = "${local.project}-email-dispatcher"
  email_dispatcher_description = "Formats AI-generated video ideas and sends email notifications via SES."
  seed_loader_lambda_name = "${local.project}-seed-loader"
  seed_loader_description = "Loads weekly seed configuration from S3 for the Step Functions orchestrator."
}

