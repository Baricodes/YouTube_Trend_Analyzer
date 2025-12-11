# ---------------------------------------------
# DynamoDB Table for AI Ideas
# ---------------------------------------------
resource "aws_dynamodb_table" "ideas" {
  name         = var.ideas_table_name
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "niche"
  range_key    = "generated_at"

  attribute {
    name = "niche"
    type = "S"
  }

  attribute {
    name = "generated_at"
    type = "S"
  }

  tags = {
    Purpose = "ai-idea-generator"
  }
}

