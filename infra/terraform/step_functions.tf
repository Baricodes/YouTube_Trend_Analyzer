# ---------------------------------------------
# Step Functions State Machine Configuration
# ---------------------------------------------

locals {
  step_functions_name = "${local.project}-orchestrator"
  step_functions_event_role_name = "${local.step_functions_name}-eventbridge"
}

# ---------------------------------------------
# IAM Assume Role Policy for Step Functions
# ---------------------------------------------
data "aws_iam_policy_document" "step_functions_assume_role" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["states.amazonaws.com"]
    }
  }
}

# ---------------------------------------------
# IAM Role for Step Functions
# ---------------------------------------------
resource "aws_iam_role" "step_functions" {
  name               = "${local.step_functions_name}-role"
  assume_role_policy = data.aws_iam_policy_document.step_functions_assume_role.json
}

# ---------------------------------------------
# IAM Policy for Step Functions
# ---------------------------------------------
data "aws_iam_policy_document" "step_functions_policy" {
  # Invoke Lambda functions
  statement {
    sid    = "AllowLambdaInvoke"
    effect = "Allow"

    actions = [
      "lambda:InvokeFunction"
    ]

    resources = [
      aws_lambda_function.fetcher.arn,
      aws_lambda_function.idea_generator.arn,
      aws_lambda_function.email_dispatcher.arn,
      aws_lambda_function.seed_loader.arn,
    ]
  }

  # CloudWatch Logs
  statement {
    sid    = "AllowCloudWatchLogs"
    effect = "Allow"

    actions = [
      "logs:CreateLogDelivery",
      "logs:GetLogDelivery",
      "logs:ListLogDeliveries",
      "logs:UpdateLogDelivery",
      "logs:DeleteLogDelivery",
      "logs:PutResourcePolicy",
      "logs:DescribeResourcePolicies",
      "logs:DescribeLogGroups"
    ]

    resources = ["*"]
  }

  # X-Ray tracing (optional)
  statement {
    sid    = "AllowXRay"
    effect = "Allow"

    actions = [
      "xray:PutTraceSegments",
      "xray:PutTelemetryRecords",
      "xray:GetSamplingRules",
      "xray:GetSamplingTargets"
    ]

    resources = ["*"]
  }
}

resource "aws_iam_policy" "step_functions_policy" {
  name   = "${local.step_functions_name}-policy"
  policy = data.aws_iam_policy_document.step_functions_policy.json
}

resource "aws_iam_role_policy_attachment" "step_functions_policy_attachment" {
  role       = aws_iam_role.step_functions.name
  policy_arn = aws_iam_policy.step_functions_policy.arn
}

# ---------------------------------------------
# Step Functions State Machine Definition
# ---------------------------------------------
resource "aws_sfn_state_machine" "orchestrator" {
  name     = local.step_functions_name
  role_arn = aws_iam_role.step_functions.arn
  type     = "STANDARD"

  definition = jsonencode({
    Comment = "Orchestrates YouTube scraping, idea generation, and email dispatch"
    StartAt = "LoadSeed"
    States = {
      LoadSeed = {
        Type     = "Task"
        Resource = "arn:aws:states:::lambda:invoke"
        Parameters = {
          FunctionName = aws_lambda_function.seed_loader.arn
          Payload = {
            bucket  = aws_s3_bucket.raw_content.bucket
            "key.$" = "$.seed_key"
          }
        }
        ResultSelector = {
          "Seed.$": "$.Payload"
        }
        ResultPath      = "$.seed_payload"
        OutputPath      = "$"
        Retry = [
          {
            ErrorEquals = [
              "Lambda.ServiceException",
              "Lambda.AWSLambdaException",
              "Lambda.SdkClientException",
              "Lambda.TooManyRequestsException"
            ]
            IntervalSeconds = 2
            MaxAttempts     = 3
            BackoffRate     = 2
          }
        ]
        Catch = [
          {
            ErrorEquals = ["States.ALL"]
            ResultPath  = "$.error"
            Next        = "SeedLoadFailed"
          }
        ]
        Next = "ScrapeStep"
      }

      ScrapeStep = {
        Type     = "Task"
        Resource = "arn:aws:states:::lambda:invoke"
        Parameters = {
          FunctionName = aws_lambda_function.fetcher.arn
          Payload = {
            "niche.$"       = "$.seed_payload.Seed.niche"
            "max_results.$" = "$.seed_payload.Seed.max_results"
          }
        }
        ResultPath = "$.scrape_result"
        OutputPath = "$"
        Retry = [
          {
            ErrorEquals = [
              "Lambda.ServiceException",
              "Lambda.AWSLambdaException",
              "Lambda.SdkClientException",
              "Lambda.TooManyRequestsException"
            ]
            IntervalSeconds = 2
            MaxAttempts     = 3
            BackoffRate     = 2
          }
        ]
        Catch = [
          {
            ErrorEquals = ["States.ALL"]
            ResultPath  = "$.error"
            Next        = "ScrapeFailed"
          }
        ]
        Next = "GenerationStep"
      }

      GenerationStep = {
        Type     = "Task"
        Resource = "arn:aws:states:::lambda:invoke"
        Parameters = {
          FunctionName = aws_lambda_function.idea_generator.arn
          Payload = {
            "niche.$"       = "$.seed_payload.Seed.niche"
            "summary_key.$" = "$.scrape_result.Payload.s3_object_key"
            "max_ideas.$"   = "$.seed_payload.Seed.max_ideas"
          }
        }
        ResultPath = "$.generation_result"
        OutputPath = "$"
        Retry = [
          {
            ErrorEquals = [
              "Lambda.ServiceException",
              "Lambda.AWSLambdaException",
              "Lambda.SdkClientException",
              "Lambda.TooManyRequestsException"
            ]
            IntervalSeconds = 2
            MaxAttempts     = 3
            BackoffRate     = 2
          }
        ]
        Catch = [
          {
            ErrorEquals = ["States.ALL"]
            ResultPath  = "$.error"
            Next        = "GenerationFailed"
          }
        ]
        Next = "EmailStep"
      }

      EmailStep = {
        Type     = "Task"
        Resource = "arn:aws:states:::lambda:invoke"
        Parameters = {
          FunctionName = aws_lambda_function.email_dispatcher.arn
          Payload = {
            "niche.$"        = "$.seed_payload.Seed.niche"
            "generated_at.$" = "$.generation_result.Payload.item.generated_at"
          }
        }
        ResultPath = "$.email_result"
        OutputPath = "$"
        Retry = [
          {
            ErrorEquals = [
              "Lambda.ServiceException",
              "Lambda.AWSLambdaException",
              "Lambda.SdkClientException",
              "Lambda.TooManyRequestsException"
            ]
            IntervalSeconds = 2
            MaxAttempts     = 3
            BackoffRate     = 2
          }
        ]
        Catch = [
          {
            ErrorEquals = ["States.ALL"]
            ResultPath  = "$.error"
            Next        = "EmailFailed"
          }
        ]
        End = true
      }

      SeedLoadFailed = {
        Type  = "Fail"
        Error = "SeedLoadFailed"
        Cause = "Unable to load weekly seed from S3"
      }

      ScrapeFailed = {
        Type = "Fail"
        Error = "ScrapeStepFailed"
        Cause = "Failed to scrape YouTube data"
      }

      GenerationFailed = {
        Type = "Fail"
        Error = "GenerationStepFailed"
        Cause = "Failed to generate AI ideas"
      }

      EmailFailed = {
        Type = "Fail"
        Error = "EmailStepFailed"
        Cause = "Failed to send email notification"
      }
    }
  })

  logging_configuration {
    log_destination        = "${aws_cloudwatch_log_group.step_functions.arn}:*"
    include_execution_data = true
    level                  = "ALL"
  }

  tracing_configuration {
    enabled = true
  }

  tags = {
    Project = local.project
    Purpose = "orchestration"
  }
}

# ---------------------------------------------
# CloudWatch Log Group for Step Functions
# ---------------------------------------------
resource "aws_cloudwatch_log_group" "step_functions" {
  name              = "/aws/vendedlogs/states/${local.step_functions_name}"
  retention_in_days = 30
}

