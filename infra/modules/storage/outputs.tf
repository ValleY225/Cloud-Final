output "bucket_name" { value = aws_s3_bucket.assets.id }
output "bucket_arn" { value = aws_s3_bucket.assets.arn }
output "ecr_repository_url" { value = aws_ecr_repository.app.repository_url }
output "ecr_repository_name" { value = aws_ecr_repository.app.name }
