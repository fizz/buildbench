output "bucket" {
  description = "S3 bucket name for results. Pass to `buildbench run --bucket`."
  value       = aws_s3_bucket.results.id
}

output "bucket_arn" {
  description = "S3 bucket ARN."
  value       = aws_s3_bucket.results.arn
}

output "instance_profile" {
  description = "IAM instance profile name. Matches the buildbench default; usually no need to pass --instance-profile."
  value       = aws_iam_instance_profile.instance.name
}

output "role_arn" {
  description = "IAM role ARN backing the instance profile."
  value       = aws_iam_role.instance.arn
}
