# ---------------------------------------------
# S3 Bucket for Raw Content
# ---------------------------------------------
resource "aws_s3_bucket" "raw_content" {
  bucket        = var.raw_bucket_name
  force_destroy = true

  tags = {
    Purpose = "content-ideas-raw"
  }
}

# ---------------------------------------------
# S3 Public Access Protections
# ---------------------------------------------
# ---------------------------------------------
# S3 Public Access Protections
# ---------------------------------------------
resource "aws_s3_bucket_public_access_block" "raw_content" {
  bucket                  = aws_s3_bucket.raw_content.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_object" "weekly_seed" {
  bucket       = aws_s3_bucket.raw_content.id
  key          = var.weekly_seed_key
  source       = "${path.module}/weekly_seed.json"
  content_type = "application/json"

  tags = {
    Purpose = "weekly-seed"
  }
}

