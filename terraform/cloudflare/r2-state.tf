locals {
  r2_bucket_item_write_permission_id = one([
    for group in data.cloudflare_account_api_token_permission_groups_list.all.result :
    group.id
    if group.name == "Workers R2 Storage Bucket Item Write"
  ])
}

resource "cloudflare_r2_bucket" "primary" {
  account_id = local.nvirellia_account_id
  name       = "nsphere-tofu-state"

  lifecycle {
    prevent_destroy = true
  }
}

resource "cloudflare_account_token" "primary" {
  account_id = local.nvirellia_account_id
  name       = "nsphere-opentofu-state"

  policies = [
    {
      effect            = "allow"
      permission_groups = [{ id = local.r2_bucket_item_write_permission_id }]
      resources = jsonencode({
        "com.cloudflare.edge.r2.bucket.${local.nvirellia_account_id}_default_${cloudflare_r2_bucket.primary.name}" = "*"
      })
    },
  ]

  lifecycle {
    prevent_destroy = true
  }
}
