# ---------------------------------------------
# Terraform Variables for Lambda Deployment
# ---------------------------------------------
variable "fetcher_lambda_image_tag" {
  description = "Image tag for the fetcher Lambda container image (e.g., latest). Repository URL is automatically resolved from aws_ecr_repository.fetcher."
  type        = string
  default     = "latest"
}

variable "raw_bucket_name" {
  description = "Name of the S3 bucket where raw YouTube metadata should be stored."
  type        = string
  default     = "youtube-data-input-east1"
}

variable "content_prefix" {
  description = "Prefix within the S3 bucket for storing raw content ideas."
  type        = string
  default     = "content-ideas-raw"
}

variable "weekly_seed_key" {
  description = "S3 key that contains the weekly seed payload."
  type        = string
  default     = "weekly-seeds/current-seed.json"
}

variable "weekly_seed_week_id" {
  description = "Identifier for the week whose configuration lives in the seed file."
  type        = string
  default     = "2025-WDF"
}

variable "weekly_seed_schedule_cron" {
  description = "Cron expression that EventBridge should use to run the state machine."
  type        = string
  default     = "cron(0 12 ? * MON *)"
}

variable "ideas_table_name" {
  description = "DynamoDB table used to persist generated AI ideas."
  type        = string
  default     = "generated-youtube-ideas"
}

variable "idea_generator_lambda_image_tag" {
  description = "Image tag for the idea generator Lambda container image (e.g., latest). Repository URL is automatically resolved from aws_ecr_repository.idea_generator."
  type        = string
  default     = "latest"
}

variable "idea_generator_bedrock_model_id" {
  description = "Bedrock model identifier used by the AI Idea Generator."
  type        = string
  default     = "anthropic.claude-3-sonnet-20240229-v1:0"
}

variable "idea_generator_max_ideas" {
  description = "Default maximum number of ideas to request from the model."
  type        = number
  default     = 5
}

variable "email_dispatcher_lambda_image_tag" {
  description = "Image tag for the email dispatcher Lambda container image (e.g., latest). Repository URL is automatically resolved from aws_ecr_repository.email_dispatcher."
  type        = string
  default     = "latest"
}

variable "seed_loader_lambda_image_tag" {
  description = "Image tag for the seed loader Lambda container image (e.g., latest). Repository URL is automatically resolved from aws_ecr_repository.seed_loader."
  type        = string
  default     = "latest"
}

variable "subscribed_emails" {
  description = "Comma-separated list of email addresses to receive email notifications via SES."
  type        = string
  default     = "SUBSCRIBED_EMAILS_HERE"
}

variable "ses_from_email" {
  description = "Email address to send emails from (must be verified in SES)."
  type        = string
  default     = "FROM_EMAIL_HERE"
}

variable "youtube_api_key" {
  description = "YouTube Data API key (stored in SSM Parameter Store). Must be provided via terraform.tfvars or environment variable."
  type        = string
  sensitive   = true
  default     = "YOUTUBE_API_KEY_HERE"
}

