terraform {
  # SecretSpec supplies S3 credentials and the account-specific endpoint.
  # Keep the bucket-scoped token valid through the final state write.
  backend "s3" {
    bucket = "nsphere-tofu-state"
    key    = "cloudflare/terraform.tfstate"
    region = "auto"

    use_path_style = true
    use_lockfile   = true

    # R2 has no STS, IAM, EC2 metadata or AWS regions, and it rejects
    # some of the SDK's default checksum headers.
    skip_credentials_validation = true
    skip_requesting_account_id  = true
    skip_metadata_api_check     = true
    skip_region_validation      = true
    skip_s3_checksum            = true
  }
}
