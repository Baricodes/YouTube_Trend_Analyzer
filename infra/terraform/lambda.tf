# ---------------------------------------------
# ECR Repositories for Lambda Container Images
# ---------------------------------------------
resource "aws_ecr_repository" "fetcher" {
  name                 = "${local.project}-fetcher"
  image_tag_mutability = "MUTABLE"
  force_delete         = true

  image_scanning_configuration {
    scan_on_push = true
  }

  tags = {
    Purpose = "lambda-container"
  }
}

resource "aws_ecr_repository" "idea_generator" {
  name                 = "${local.project}-idea-generator"
  image_tag_mutability = "MUTABLE"
  force_delete         = true

  image_scanning_configuration {
    scan_on_push = true
  }

  tags = {
    Purpose = "lambda-container"
  }
}

resource "aws_ecr_repository" "email_dispatcher" {
  name                 = "${local.project}-email-dispatcher"
  image_tag_mutability = "MUTABLE"
  force_delete         = true

  image_scanning_configuration {
    scan_on_push = true
  }

  tags = {
    Purpose = "lambda-container"
  }
}

resource "aws_ecr_repository" "seed_loader" {
  name                 = "${local.project}-seed-loader"
  image_tag_mutability = "MUTABLE"
  force_delete         = true

  image_scanning_configuration {
    scan_on_push = true
  }

  tags = {
    Purpose = "lambda-container"
  }
}

# ---------------------------------------------
# SSM Parameter for YouTube API Key
# ---------------------------------------------
resource "aws_ssm_parameter" "youtube_api_key" {
  name        = "/${local.project}/youtube-api-key"
  description = "YouTube Data API key for fetching trending videos"
  type        = "SecureString"
  value       = var.youtube_api_key != "" ? var.youtube_api_key : "REPLACE_WITH_YOUTUBE_API_KEY"

  tags = {
    Purpose = "api-credentials"
  }
}

# ---------------------------------------------
# Shared Lambda Assume Role Policy
# ---------------------------------------------
data "aws_iam_policy_document" "lambda_assume_role" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

# ---------------------------------------------
# Fetcher Lambda IAM Role and Policies
# ---------------------------------------------
resource "aws_iam_role" "fetcher_role" {
  name               = "${local.fetcher_lambda_name}-role"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume_role.json
}

data "aws_iam_policy_document" "fetcher_policy" {
  statement {
    actions = [
      "s3:PutObject",
      "s3:PutObjectAcl"
    ]

    resources = [
      "${aws_s3_bucket.raw_content.arn}/*"
    ]
  }

  statement {
    actions = [
      "logs:CreateLogGroup",
      "logs:CreateLogStream",
      "logs:PutLogEvents"
    ]

    resources = ["arn:aws:logs:us-east-1:*:*"]
  }

  statement {
    actions = [
      "ssm:GetParameter",
      "ssm:GetParameters"
    ]

    resources = [
      aws_ssm_parameter.youtube_api_key.arn
    ]
  }
}

resource "aws_iam_policy" "fetcher_policy" {
  name   = "${local.fetcher_lambda_name}-policy"
  policy = data.aws_iam_policy_document.fetcher_policy.json
}

resource "aws_iam_role_policy_attachment" "fetcher_policy_attachment" {
  role       = aws_iam_role.fetcher_role.name
  policy_arn = aws_iam_policy.fetcher_policy.arn
}

resource "aws_lambda_function" "fetcher" {
  function_name = local.fetcher_lambda_name
  description   = local.fetcher_description
  role          = aws_iam_role.fetcher_role.arn
  package_type  = "Image"
  image_uri      = "${aws_ecr_repository.fetcher.repository_url}:${var.fetcher_lambda_image_tag}"

  timeout = 30

  environment {
    variables = {
      YOUTUBE_API_KEY_SSM  = aws_ssm_parameter.youtube_api_key.name
      RAW_CONTENT_BUCKET   = aws_s3_bucket.raw_content.bucket
      CONTENT_PREFIX       = var.content_prefix
      YOUTUBE_API_BASE_URL = "https://www.googleapis.com/youtube/v3/search"
    }
  }

  tracing_config {
    mode = "PassThrough"
  }

  lifecycle {
    ignore_changes = [
      image_uri
    ]
  }
}

resource "aws_cloudwatch_log_group" "fetcher_logs" {
  name              = "/aws/lambda/${aws_lambda_function.fetcher.function_name}"
  retention_in_days = 30
}

# ---------------------------------------------
# Idea Generator Lambda IAM Role and Policies
# ---------------------------------------------
resource "aws_iam_role" "idea_generator_role" {
  name               = "${local.idea_generator_lambda_name}-role"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume_role.json
}

data "aws_iam_policy_document" "idea_generator_policy" {
  statement {
    actions = [
      "s3:GetObject",
      "s3:GetObjectVersion",
      "s3:ListBucket"
    ]

    resources = [
      aws_s3_bucket.raw_content.arn,
      "${aws_s3_bucket.raw_content.arn}/*"
    ]
  }

  statement {
    actions = [
      "dynamodb:PutItem"
    ]

    resources = [
      aws_dynamodb_table.ideas.arn
    ]
  }

  statement {
    actions = [
      "bedrock:InvokeModel",
      "bedrock:InvokeModelWithResponseStream"
    ]

    resources = [
      "*"
    ]
  }

  statement {
    actions = [
      "aws-marketplace:ViewSubscriptions",
      "aws-marketplace:Subscribe"
    ]

    resources = [
      "*"
    ]
  }

  statement {
    actions = [
      "logs:CreateLogGroup",
      "logs:CreateLogStream",
      "logs:PutLogEvents"
    ]

    resources = ["arn:aws:logs:us-east-1:*:*"]
  }
}

resource "aws_iam_policy" "idea_generator_policy" {
  name   = "${local.idea_generator_lambda_name}-policy"
  policy = data.aws_iam_policy_document.idea_generator_policy.json
}

resource "aws_iam_role_policy_attachment" "idea_generator_policy_attachment" {
  role       = aws_iam_role.idea_generator_role.name
  policy_arn = aws_iam_policy.idea_generator_policy.arn
}

# ---------------------------------------------
# Idea Generator Lambda Function Configuration
# ---------------------------------------------
resource "aws_lambda_function" "idea_generator" {
  function_name = local.idea_generator_lambda_name
  description   = local.idea_generator_description
  role          = aws_iam_role.idea_generator_role.arn
  package_type  = "Image"
  image_uri      = "${aws_ecr_repository.idea_generator.repository_url}:${var.idea_generator_lambda_image_tag}"

  timeout     = 90
  memory_size = 1024

  environment {
    variables = {
      SUMMARY_BUCKET   = aws_s3_bucket.raw_content.bucket
      IDEAS_TABLE      = aws_dynamodb_table.ideas.name
      BEDROCK_MODEL_ID = var.idea_generator_bedrock_model_id
      MAX_IDEAS        = tostring(var.idea_generator_max_ideas)
    }
  }

  tracing_config {
    mode = "PassThrough"
  }

  lifecycle {
    ignore_changes = [
      image_uri
    ]
  }
}

resource "aws_cloudwatch_log_group" "idea_generator_logs" {
  name              = "/aws/lambda/${aws_lambda_function.idea_generator.function_name}"
  retention_in_days = 30
}

# ---------------------------------------------
# Email Dispatcher Lambda IAM Role and Policies
# ---------------------------------------------
resource "aws_iam_role" "email_dispatcher_role" {
  name               = "${local.email_dispatcher_lambda_name}-role"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume_role.json
}

data "aws_iam_policy_document" "email_dispatcher_policy" {
  statement {
    actions = [
      "dynamodb:GetItem"
    ]

    resources = [
      aws_dynamodb_table.ideas.arn
    ]
  }

  statement {
    actions = [
      "ses:SendEmail",
      "ses:SendRawEmail"
    ]

    resources = [
      "*"
    ]
  }

  statement {
    actions = [
      "logs:CreateLogGroup",
      "logs:CreateLogStream",
      "logs:PutLogEvents"
    ]

    resources = ["arn:aws:logs:us-east-1:*:*"]
  }
}

resource "aws_iam_policy" "email_dispatcher_policy" {
  name   = "${local.email_dispatcher_lambda_name}-policy"
  policy = data.aws_iam_policy_document.email_dispatcher_policy.json
}

resource "aws_iam_role_policy_attachment" "email_dispatcher_policy_attachment" {
  role       = aws_iam_role.email_dispatcher_role.name
  policy_arn = aws_iam_policy.email_dispatcher_policy.arn
}

# ---------------------------------------------
# Email Dispatcher Lambda Function Configuration
# ---------------------------------------------
resource "aws_lambda_function" "email_dispatcher" {
  function_name = local.email_dispatcher_lambda_name
  description   = local.email_dispatcher_description
  role          = aws_iam_role.email_dispatcher_role.arn
  package_type  = "Image"
  image_uri      = "${aws_ecr_repository.email_dispatcher.repository_url}:${var.email_dispatcher_lambda_image_tag}"

  timeout = 30

  environment {
    variables = {
      IDEAS_TABLE       = aws_dynamodb_table.ideas.name
      SUBSCRIBED_EMAILS = var.subscribed_emails
      SES_FROM_EMAIL    = var.ses_from_email
    }
  }

  tracing_config {
    mode = "PassThrough"
  }

  lifecycle {
    ignore_changes = [
      image_uri
    ]
  }
}

resource "aws_cloudwatch_log_group" "email_dispatcher_logs" {
  name              = "/aws/lambda/${aws_lambda_function.email_dispatcher.function_name}"
  retention_in_days = 30
}

# ---------------------------------------------
# Seed Loader Lambda IAM Role and Policies
# ---------------------------------------------
resource "aws_iam_role" "seed_loader_role" {
  name               = "${local.seed_loader_lambda_name}-role"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume_role.json
}

data "aws_iam_policy_document" "seed_loader_policy" {
  statement {
    actions = [
      "s3:GetObject",
      "s3:GetObjectVersion"
    ]

    resources = [
      "${aws_s3_bucket.raw_content.arn}/*"
    ]
  }

  statement {
    actions = [
      "logs:CreateLogGroup",
      "logs:CreateLogStream",
      "logs:PutLogEvents"
    ]

    resources = ["arn:aws:logs:us-east-1:*:*"]
  }
}

resource "aws_iam_policy" "seed_loader_policy" {
  name   = "${local.seed_loader_lambda_name}-policy"
  policy = data.aws_iam_policy_document.seed_loader_policy.json
}

resource "aws_iam_role_policy_attachment" "seed_loader_policy_attachment" {
  role       = aws_iam_role.seed_loader_role.name
  policy_arn = aws_iam_policy.seed_loader_policy.arn
}

# ---------------------------------------------
# Seed Loader Lambda Function Configuration
# ---------------------------------------------
resource "aws_lambda_function" "seed_loader" {
  function_name = local.seed_loader_lambda_name
  description   = local.seed_loader_description
  role          = aws_iam_role.seed_loader_role.arn
  package_type  = "Image"
  image_uri      = "${aws_ecr_repository.seed_loader.repository_url}:${var.seed_loader_lambda_image_tag}"

  timeout = 30

  environment {
    variables = {
      RAW_CONTENT_BUCKET = aws_s3_bucket.raw_content.bucket
    }
  }

  tracing_config {
    mode = "PassThrough"
  }

  lifecycle {
    ignore_changes = [
      image_uri
    ]
  }
}

resource "aws_cloudwatch_log_group" "seed_loader_logs" {
  name              = "/aws/lambda/${aws_lambda_function.seed_loader.function_name}"
  retention_in_days = 30
}

# ---------------------------------------------
# SES Email Identity for Sending Emails
# ---------------------------------------------
resource "aws_ses_email_identity" "sender" {
  email = var.ses_from_email
}
