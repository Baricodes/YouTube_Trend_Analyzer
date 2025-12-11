# ---------------------------------------------
# ECR Repository Outputs for Lambda Images
# ---------------------------------------------

output "fetcher_ecr_repository_uri" {
  description = "ECR repository URI for the fetcher Lambda container image"
  value       = aws_ecr_repository.fetcher.repository_url
}

output "idea_generator_ecr_repository_uri" {
  description = "ECR repository URI for the idea generator Lambda container image"
  value       = aws_ecr_repository.idea_generator.repository_url
}

output "email_dispatcher_ecr_repository_uri" {
  description = "ECR repository URI for the email dispatcher Lambda container image"
  value       = aws_ecr_repository.email_dispatcher.repository_url
}

output "seed_loader_ecr_repository_uri" {
  description = "ECR repository URI for the seed loader Lambda container image"
  value       = aws_ecr_repository.seed_loader.repository_url
}

output "step_functions_arn" {
  description = "ARN of the Step Functions state machine orchestrator"
  value       = aws_sfn_state_machine.orchestrator.arn
}

output "step_functions_name" {
  description = "Name of the Step Functions state machine orchestrator"
  value       = aws_sfn_state_machine.orchestrator.name
}

