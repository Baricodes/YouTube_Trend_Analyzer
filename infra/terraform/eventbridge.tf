data "aws_iam_policy_document" "step_functions_event_assume_role" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["events.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "step_functions_event_policy" {
  statement {
    actions = ["states:StartExecution"]

    resources = [
      aws_sfn_state_machine.orchestrator.arn,
    ]
  }
}

resource "aws_iam_role" "step_functions_event_role" {
  name               = local.step_functions_event_role_name
  assume_role_policy = data.aws_iam_policy_document.step_functions_event_assume_role.json
}

resource "aws_iam_policy" "step_functions_event_policy" {
  name   = "${local.step_functions_name}-event-policy"
  policy = data.aws_iam_policy_document.step_functions_event_policy.json
}

resource "aws_iam_role_policy_attachment" "step_functions_event_policy_attachment" {
  role       = aws_iam_role.step_functions_event_role.name
  policy_arn = aws_iam_policy.step_functions_event_policy.arn
}

resource "aws_cloudwatch_event_rule" "weekly_seed_scheduler" {
  name                = "${local.step_functions_name}-weekly"
  schedule_expression = var.weekly_seed_schedule_cron
  state               = "ENABLED"
}

resource "aws_cloudwatch_event_target" "weekly_seed_target" {
  rule     = aws_cloudwatch_event_rule.weekly_seed_scheduler.name
  arn      = aws_sfn_state_machine.orchestrator.arn
  role_arn = aws_iam_role.step_functions_event_role.arn

  input = jsonencode({
    seed_key = var.weekly_seed_key
    week_id  = var.weekly_seed_week_id
  })
}

