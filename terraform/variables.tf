variable "name" {
  description = "Name prefix for buildbench resources (bucket, role, instance profile)."
  type        = string
  default     = "buildbench"
}

variable "bucket_name" {
  description = "Override the S3 bucket name. Defaults to '<name>-<account_id>-<region>'."
  type        = string
  default     = ""
}

variable "results_retention_days" {
  description = "Days to retain results in S3 before lifecycle expiry. 0 = retain forever."
  type        = number
  default     = 30
}

variable "tags" {
  description = "Tags applied to all resources."
  type        = map(string)
  default     = {}
}
